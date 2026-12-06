import { prisma } from '../../lib/prisma';
import { AppError, SUSPENDED_MESSAGE } from '../../lib/errors';
import { formatMoney, toMinorUnits } from '../../lib/money';
import { payMerchant, sendMoney } from '../../services/payment.service';
import { verifyPin } from '../../services/pin.service';
import { minorUnitsOf } from '../../services/receipt.service';
import { getOrCreateUserWallet } from '../../services/wallet.service';
import { inquireBill, listBillers, loadInquiry, payBill } from '../bills/bills.service';
import { authorisePushBill, declinePushBill, listIncomingPushBills, reviewPushBill } from '../pushbill/pushbill.service';

/**
 * Simulated USSD channel (brief §5): an alternative access channel using the SAME services,
 * authorisation rules and PIN checks as the app. Gateway style: every request carries the
 * whole input path (`text`, items joined by '*'); we answer "CON …" (continue) or "END …".
 *
 * PINs are verified and discarded — never stored or logged. One money movement per USSD
 * session (the idempotency key is the session id).
 */

export interface UssdRequest {
  sessionId: string;
  phoneNumber: string;
  text: string;
}

const con = (s: string) => `CON ${s}`;
const end = (s: string) => `END ${s}`;
const TZS_UNITS = 2;
const fmt = (minor: bigint) => formatMoney(minor, 'TZS', TZS_UNITS);

function normalisePhone(p: string): string {
  const digits = p.replace(/[^\d+]/g, '');
  if (/^0[67]\d{8}$/.test(digits)) return `+255${digits.slice(1)}`;
  if (/^255[67]\d{8}$/.test(digits)) return `+${digits}`;
  return digits;
}

const ROOT = 'SurePesa\n1. Balance\n2. Send money\n3. Pay merchant\n4. Pay bill\n5. PushBill requests\n6. Circles\n7. Mini statement\n0. Exit';

export async function handleUssd(req: UssdRequest): Promise<string> {
  const phone = normalisePhone(req.phoneNumber);
  const user = await prisma.user.findUnique({ where: { phoneNumber: phone } });
  await prisma.ussdSession.upsert({
    where: { sessionId: req.sessionId },
    update: {},
    create: { sessionId: req.sessionId, phoneNumber: phone, userId: user?.id },
  });
  if (user?.status === 'SUSPENDED') return end(SUSPENDED_MESSAGE);
  if (!user || user.status !== 'ACTIVE') return end('This number is not registered on SurePesa. Download the app to sign up.');

  const parts = req.text === '' ? [] : req.text.split('*');
  try {
    return await route(user.id, req.sessionId, parts);
  } catch (err) {
    if (err instanceof AppError) return end(err.message);
    console.error('USSD error', err instanceof Error ? err.message : err);
    return end('Something went wrong. Please try again.');
  } finally {
    await prisma.ussdSession.update({ where: { sessionId: req.sessionId }, data: { lastInput: parts[0] ?? null } }).catch(() => undefined);
  }
}

async function amountOf(raw: string): Promise<bigint> {
  const minor = toMinorUnits(raw, await minorUnitsOf('TZS'));
  if (minor <= 0n) throw new AppError('INVALID_AMOUNT', 'Invalid amount.');
  return minor;
}

async function route(userId: string, sessionId: string, p: string[]): Promise<string> {
  const key = `ussd:${sessionId}`;
  switch (p[0]) {
    case undefined:
      return con(ROOT);
    case '0':
      return end('Thank you for using SurePesa.');

    case '1': {
      if (p.length === 1) return con('Enter PIN');
      await verifyPin(userId, p[1]!);
      const wallet = await getOrCreateUserWallet(prisma, userId);
      return end(`Balance: ${fmt(wallet.balance)} (sandbox)`);
    }

    case '2': {
      if (p.length === 1) return con('Enter recipient number (07XXXXXXXX)');
      const recipient = await prisma.user.findUnique({ where: { phoneNumber: normalisePhone(p[1]!) }, include: { profile: true } });
      if (!recipient || recipient.status !== 'ACTIVE') return end('No active SurePesa account uses this number.');
      if (p.length === 2) return con('Enter amount (TZS)');
      const amount = await amountOf(p[2]!);
      const name = recipient.profile ? `${recipient.profile.firstName} ${recipient.profile.lastName}` : 'recipient';
      if (p.length === 3) return con(`Send ${fmt(amount)} to ${name}?\nEnter PIN to confirm`);
      await verifyPin(userId, p[3]!);
      const txn = await sendMoney({ senderUserId: userId, recipientUserId: recipient.id, amount, idempotencyKey: key, description: 'USSD transfer' });
      return end(txn.status === 'SUCCESS' ? `Sent ${fmt(amount)} to ${name}. Ref ${txn.reference}` : `Failed: ${txn.failureReason ?? 'not completed'}`);
    }

    case '3': {
      if (p.length === 1) return con('Enter Lipa Namba');
      const business = await prisma.business.findUnique({ where: { merchantCode: p[1]!.toUpperCase() } });
      if (!business || !business.isActive) return end('No active merchant uses this Lipa Namba.');
      if (p.length === 2) return con(`Pay ${business.tradingName}\nEnter amount (TZS)`);
      const amount = await amountOf(p[2]!);
      if (p.length === 3) return con(`Pay ${fmt(amount)} to ${business.tradingName}?\nEnter PIN to confirm`);
      await verifyPin(userId, p[3]!);
      const txn = await payMerchant({ payerUserId: userId, businessId: business.id, amount, idempotencyKey: key, description: `${business.tradingName} (USSD)` });
      return end(txn.status === 'SUCCESS' ? `Paid ${fmt(amount)} to ${business.tradingName}. Ref ${txn.reference}` : `Failed: ${txn.failureReason ?? 'not completed'}`);
    }

    case '4': {
      const billers = await listBillers();
      if (p.length === 1) return con(`Choose biller\n${billers.map((b, i) => `${i + 1}. ${b.name}`).join('\n')}`);
      const biller = billers[Number(p[1]) - 1];
      if (!biller) return end('Invalid choice.');
      if (p.length === 2) return con(`Enter ${biller.referenceLabel.toLowerCase()}`);
      // Re-running the inquiry on every step keeps no bill state in the session.
      const inquiry = await loadInquiry((await inquireBill(userId, biller.code, p[2]!)).id);
      if (inquiry.status !== 'VERIFIED') return end(inquiry.failureReason ?? 'This bill cannot be paid.');
      const variable = inquiry.amountType === 'VARIABLE';
      const head = `${biller.name}\n${inquiry.beneficiaryName ?? ''}\n${inquiry.description ?? ''}`;
      if (variable && p.length === 3) return con(`${head}\nEnter amount (${fmt(inquiry.minAmount!)} – ${fmt(inquiry.maxAmount!)})`);
      const amount = variable ? await amountOf(p[3]!) : inquiry.amount!;
      const pinAt = variable ? 4 : 3;
      if (p.length === pinAt) return con(`${head}\nPay ${fmt(amount)}?\nEnter PIN to confirm`);
      const { transaction } = await payBill({ payerId: userId, inquiryId: inquiry.id, amount, pin: p[pinAt]!, idempotencyKey: key });
      return end(transaction.status === 'SUCCESS' ? `Paid ${fmt(amount)} to ${biller.name}. Ref ${transaction.reference}` : `Failed: ${transaction.failureReason ?? 'not completed'}`);
    }

    case '5': {
      const incoming = (await listIncomingPushBills(userId)).slice(0, 5);
      if (!incoming.length) return end('You have no payment requests.');
      if (p.length === 1) {
        return con(`Payment requests\n${incoming.map((s, i) => `${i + 1}. ${s.mode === 'LIVE' ? '[LIVE] ' : ''}${fmt(s.amount)} ${s.destinationLabel ?? ''}`.slice(0, 60)).join('\n')}`);
      }
      const session = incoming[Number(p[1]) - 1];
      if (!session) return end('Invalid choice.');
      if (p.length === 2) {
        return con(`${session.reference}\nPay ${session.destinationLabel}\n${fmt(session.amount)}${session.note ? `\n${session.note}` : ''}\n1. Approve\n2. Decline`);
      }
      if (p[2] === '2') {
        await declinePushBill(userId, session.id);
        return end('Request declined. The requester has been told.');
      }
      if (p[2] !== '1') return end('Invalid choice.');
      if (session.callPolicy === 'REQUIRED' && session.state !== 'AWAITING_PAYER_AUTH') {
        // USSD rule: the session ends before any voice call; authorise afterwards.
        return end('This request needs a quick call with the requester first. Open the SurePesa app.');
      }
      if (p.length === 3) return con(`Pay ${fmt(session.amount)} to ${session.destinationLabel}?\nEnter PIN to confirm`);
      const ready = session.state === 'PAYER_NOTIFIED' ? await reviewPushBill(userId, session.id) : session;
      const paid = await authorisePushBill(userId, ready.id, p[3]!, key);
      return end(paid.state === 'PAID' ? `Paid ${fmt(paid.amount)} to ${paid.destinationLabel}.` : `Request is ${paid.state.toLowerCase()}.`);
    }

    case '6': {
      const memberships = await prisma.circleMember.findMany({
        where: { userId, status: 'ACTIVE', circle: { status: 'ACTIVE' } },
        include: { circle: { include: { goals: { where: { status: 'ACTIVE' }, include: { wallet: true } } } } },
        take: 5,
      });
      if (!memberships.length) return end('You are not in any Circle yet. Create one in the app.');
      const lines = memberships.flatMap((m) => [
        m.circle.name,
        ...m.circle.goals.slice(0, 2).map((g) => ` ${g.title}: ${g.wallet ? fmt(g.wallet.balance) : 'tracking'} / ${fmt(g.targetAmount)}`),
      ]);
      return end(lines.join('\n').slice(0, 170));
    }

    case '7': {
      if (p.length === 1) return con('Enter PIN');
      await verifyPin(userId, p[1]!);
      const wallet = await getOrCreateUserWallet(prisma, userId);
      const txns = await prisma.transaction.findMany({
        where: { OR: [{ sourceWalletId: wallet.id }, { destinationWalletId: wallet.id }], status: 'SUCCESS' },
        orderBy: { createdAt: 'desc' },
        take: 5,
      });
      if (!txns.length) return end('No transactions yet.');
      return end(
        txns
          .map((t) => `${t.createdAt.toISOString().slice(5, 10)} ${t.destinationWalletId === wallet.id ? '+' : '-'}${fmt(t.amount)} ${t.type.replace(/_/g, ' ').toLowerCase()}`)
          .join('\n'),
      );
    }

    default:
      return end('Invalid choice.');
  }
}
