import { afterAll, describe, expect, it, vi } from 'vitest';
import { randomUUID } from 'node:crypto';
import { lookupRecipient } from '../src/services/recipient.service';
import { prisma } from '../src/lib/prisma';
import { deposit, payMerchant, refundPayment, reverseTransaction, sendMobileMoney, SYSTEM } from '../src/services/payment.service';
import { businessDayRange, businessDayLabel } from '../src/lib/business-day';
import { setPin } from '../src/services/pin.service';
import { getOrCreateUserWallet } from '../src/services/wallet.service';
import { inquireBill, payBill } from '../src/modules/bills/bills.service';
import { createPushBill, listIncomingPushBills, reviewPushBill, authorisePushBill } from '../src/modules/pushbill/pushbill.service';
import { createCircle } from '../src/modules/circles/circles.service';
import {
  acceptGoalPolicy,
  contributeToGoal,
  createFundedGoal,
  decideWithdrawal,
  executeWithdrawal,
  requestWithdrawal,
} from '../src/modules/circles/circles-funding.service';
import {
  authenticateApiKey,
  createApiKey,
  createIntent,
  createWebhookEndpoint,
  deliverDueWebhooks,
  payIntentWithMobileMoney,
  payIntentWithWallet,
  loadBusinessActivity,
  loadBusinessReconciliation,
} from '../src/modules/gateway/gateway.service';
import { requireBusinessRole } from '../src/modules/gateway/merchant-access';
import { handleUssd } from '../src/modules/ussd/ussd.service';
import { verifyWebhookSignature } from '../src/lib/secrets';

/**
 * MVP V2 journeys against a real PostgreSQL database. Point DATABASE_URL at a Neon branch
 * used only for tests (never production), then:
 *   npx prisma migrate deploy && npx prisma db seed && npx vitest run tests/v2.integration.test.ts
 */
const hasDb = Boolean(process.env.DATABASE_URL);
const TZS = (major: number) => BigInt(major) * 100n;
const phone = () => `+2557${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;
const PIN = '4839';

async function createUser(withPin = true) {
  const user = await prisma.user.create({
    data: {
      phoneNumber: phone(),
      passwordHash: 'test',
      status: 'ACTIVE',
      kycStatus: 'APPROVED',
      kycTier: 'TIER_2',
      paymentMethods: {
        create: {
          type: 'MOBILE_MONEY',
          provider: 'SIMULATED',
          accountNumber: `07${randomUUID().slice(0, 8)}`,
          maskedNumber: '07** *** ***',
          status: 'VERIFIED',
        },
      },
    },
    include: { paymentMethods: true },
  });
  if (withPin) await setPin(user.id, PIN);
  return { user, methodId: user.paymentMethods[0]!.id };
}

async function fundedUser(majorTzs: number) {
  const u = await createUser();
  const txn = await deposit({ userId: u.user.id, paymentMethodId: u.methodId, amount: TZS(majorTzs), idempotencyKey: randomUUID() });
  expect(txn.status).toBe('SUCCESS');
  return u.user;
}

async function createMerchant() {
  const owner = await createUser();
  const business = await prisma.business.create({
    data: {
      ownerId: owner.user.id,
      merchantCode: `SPM${randomUUID().slice(0, 6).toUpperCase()}`,
      legalName: 'Test Merchant Ltd',
      tradingName: 'Test Shop',
      phoneNumber: phone(),
    },
  });
  return { owner: owner.user, business };
}

const balanceOf = async (userId: string) => (await getOrCreateUserWallet(prisma, userId, 'TZS')).balance;
const businessBalance = async (businessId: string) =>
  (await prisma.wallet.findFirst({ where: { businessId, currencyCode: 'TZS' } }))?.balance ?? 0n;

describe.skipIf(!hasDb)('MVP V2 journeys (database)', () => {
  afterAll(async () => {
    await prisma.$disconnect();
  });

  describe('send to a mobile network', () => {
    it('keeps the network the sender picked on the transfer', async () => {
      const sender = await fundedUser(50_000);
      const to = phone();
      const txn = await sendMobileMoney({ userId: sender.id, phone: to, amount: TZS(10_000), idempotencyKey: randomUUID(), network: 'AIRTEL_TZ' });
      expect(txn.status).toBe('SUCCESS');
      const stored = await prisma.transaction.findUniqueOrThrow({ where: { id: txn.id } });
      expect(stored.description).toBe(`Airtel Money to ${to}`);
      expect(stored.metadata).toMatchObject({ recipientPhone: to, network: 'AIRTEL_TZ' });
    });
  });

  describe('recipient name before the amount', () => {
    it('names SurePesa accounts, mobile money numbers and merchants, and refuses the rest', async () => {
      const sender = (await createUser()).user;
      const other = (await createUser()).user;
      const p2p = await lookupRecipient(sender.id, { type: 'P2P_TRANSFER', recipientPhone: other.phoneNumber! });
      expect(p2p.account).not.toBe(other.phoneNumber); // masked
      await expect(lookupRecipient(sender.id, { type: 'P2P_TRANSFER', recipientPhone: sender.phoneNumber! })).rejects.toMatchObject({ code: 'SELF_TRANSFER' });
      await expect(lookupRecipient(sender.id, { type: 'P2P_TRANSFER', recipientPhone: '+255699999990' })).rejects.toMatchObject({ code: 'RECIPIENT_NOT_FOUND' });

      const mobile = await lookupRecipient(sender.id, { type: 'MOBILE_PAYOUT', recipientPhone: '+255681234567', network: 'AIRTEL_TZ' });
      expect(mobile.name).toBeTruthy();
      await expect(lookupRecipient(sender.id, { type: 'MOBILE_PAYOUT', recipientPhone: '+255681239999', network: 'AIRTEL_TZ' }))
        .rejects.toMatchObject({ code: 'ACCOUNT_INVALID' });

      await expect(lookupRecipient(sender.id, { type: 'MERCHANT_PAYMENT', merchantCode: 'NOPE0000' })).rejects.toMatchObject({ code: 'MERCHANT_NOT_FOUND' });
    });
  });

  describe('bills with automatic inquiry', () => {
    it('pays a verified fixed bill to the biller and is idempotent', async () => {
      const payer = await fundedUser(500_000);
      const inquiry = await inquireBill(payer.id, 'DSTV', '12345 67812');
      expect(inquiry.status).toBe('VERIFIED');
      expect(inquiry.reference).toBe('1234567812');
      expect(inquiry.amountType).toBe('FIXED');

      const biller = await prisma.biller.findUniqueOrThrow({ where: { code: 'DSTV' } });
      const before = await businessBalance(biller.businessId);
      const key = randomUUID();
      const { transaction } = await payBill({ payerId: payer.id, inquiryId: inquiry.id, pin: PIN, idempotencyKey: key });
      expect(transaction.status).toBe('SUCCESS');
      expect(transaction.amount).toBe(inquiry.amount);
      expect((await businessBalance(biller.businessId)) - before).toBe(inquiry.amount);

      const replay = await payBill({ payerId: payer.id, inquiryId: inquiry.id, pin: PIN, idempotencyKey: key });
      expect(replay.transaction.id).toBe(transaction.id);
      expect(await prisma.billPayment.count({ where: { inquiryId: inquiry.id } })).toBe(1);
    });

    it('rejects bad references, unknown bills, other people\'s inquiries and wrong amounts', async () => {
      const payer = await fundedUser(100_000);
      await expect(inquireBill(payer.id, 'LUKU', '123')).rejects.toMatchObject({ code: 'INVALID_BILL_REFERENCE' });
      const rejected = await inquireBill(payer.id, 'GEPG', '991234567000');
      expect(rejected.status).toBe('REJECTED');
      await expect(payBill({ payerId: payer.id, inquiryId: rejected.id, amount: TZS(1), pin: PIN, idempotencyKey: randomUUID() }))
        .rejects.toMatchObject({ code: 'BILL_AMOUNT_FIXED' });

      const luku = await inquireBill(payer.id, 'LUKU', '12345678901');
      await expect(payBill({ payerId: payer.id, inquiryId: luku.id, amount: TZS(500), pin: PIN, idempotencyKey: randomUUID() }))
        .rejects.toMatchObject({ code: 'BILL_AMOUNT_OUT_OF_RANGE' });

      const stranger = await fundedUser(100_000);
      await expect(payBill({ payerId: stranger.id, inquiryId: luku.id, amount: TZS(5_000), pin: PIN, idempotencyKey: randomUUID() }))
        .rejects.toMatchObject({ code: 'BILL_INQUIRY_NOT_FOUND' });

      const ok = await payBill({ payerId: payer.id, inquiryId: luku.id, amount: TZS(5_000), pin: PIN, idempotencyKey: randomUUID() });
      expect(ok.transaction.status).toBe('SUCCESS');
    });

    it('re-checks a stale inquiry and stops when the bill changed', async () => {
      const payer = await fundedUser(1_000_000);
      const inquiry = await inquireBill(payer.id, 'GEPG', '991234567777');
      await prisma.billInquiry.update({ where: { id: inquiry.id }, data: { createdAt: new Date(Date.now() - 20 * 60_000) } });
      const before = await balanceOf(payer.id);
      await expect(payBill({ payerId: payer.id, inquiryId: inquiry.id, pin: PIN, idempotencyKey: randomUUID() }))
        .rejects.toMatchObject({ code: 'BILL_CHANGED' });
      expect(await balanceOf(payer.id)).toBe(before);
    });
  });

  describe('PushBill V2', () => {
    it('lets a Circle contact review and pay a bill without a call', async () => {
      const requester = await createUser();
      const payer = await fundedUser(500_000);
      const circle = await createCircle({ ownerId: requester.user.id, name: 'Family', type: 'FAMILY' });
      await prisma.circleMember.create({ data: { circleId: circle.id, userId: payer.id, role: 'MEMBER', status: 'ACTIVE' } });

      const inquiry = await inquireBill(requester.user.id, 'DSTV', '5550001234');
      const session = await createPushBill({
        requesterId: requester.user.id,
        destinationKind: 'CONTROL_NUMBER',
        destination: inquiry.id,
        payerUserId: payer.id,
        mode: 'STANDARD',
        idempotencyKey: randomUUID(),
      });
      expect(session.state).toBe('PAYER_NOTIFIED');
      expect(session.callPolicy).toBe('OPTIONAL');
      expect(session.amount).toBe(inquiry.amount);
      expect((await listIncomingPushBills(payer.id)).map((s) => s.id)).toContain(session.id);

      const reviewed = await reviewPushBill(payer.id, session.id);
      expect(reviewed.state).toBe('AWAITING_PAYER_AUTH');
      const paid = await authorisePushBill(payer.id, session.id, PIN, randomUUID());
      expect(paid.state).toBe('PAID');
      const payment = await prisma.billPayment.findFirstOrThrow({ where: { pushBillSessionId: session.id } });
      expect(payment.payerId).toBe(payer.id);
    });

    it('requires a call for a large request from an unknown contact', async () => {
      const requester = await createUser();
      const payer = await fundedUser(1_000_000);
      const { business } = await createMerchant();
      const session = await createPushBill({
        requesterId: requester.user.id,
        destinationKind: 'MERCHANT_CODE',
        destination: business.merchantCode,
        payerPhone: payer.phoneNumber!,
        amount: TZS(250_000),
        mode: 'LIVE',
        idempotencyKey: randomUUID(),
      });
      expect(session.callPolicy).toBe('REQUIRED');
      expect(session.expiresAt.getTime() - Date.now()).toBeLessThanOrEqual(300_000);
      await expect(reviewPushBill(payer.id, session.id)).rejects.toMatchObject({ code: 'PUSHBILL_CALL_REQUIRED' });
    });
  });

  describe('funded Circle goals', () => {
    it('collects contributions and releases funds after a majority approves', { timeout: 300_000 }, async () => {
      const owner = await fundedUser(500_000);
      const a = await fundedUser(500_000);
      const b = await fundedUser(500_000);
      const circle = await createCircle({ ownerId: owner.id, name: 'Harusi', type: 'FRIENDS' });
      for (const m of [a, b]) {
        await prisma.circleMember.create({ data: { circleId: circle.id, userId: m.id, role: 'MEMBER', status: 'ACTIVE' } });
      }
      const goal = await createFundedGoal(owner.id, circle.id, {
        title: 'Wedding fund',
        targetAmount: TZS(200_000),
        releasePolicy: 'MAJORITY_APPROVAL',
      });
      expect(goal.funding).toBe('FUNDED');

      await expect(contributeToGoal(a.id, goal.id, TZS(50_000), PIN, randomUUID()))
        .rejects.toMatchObject({ code: 'GOAL_POLICY_NOT_ACCEPTED' });
      await acceptGoalPolicy(a.id, goal.id);
      await acceptGoalPolicy(b.id, goal.id);

      const key = randomUUID();
      const t1 = await contributeToGoal(a.id, goal.id, TZS(50_000), PIN, key);
      expect(t1.status).toBe('SUCCESS');
      expect((await contributeToGoal(a.id, goal.id, TZS(50_000), PIN, key)).id).toBe(t1.id);
      await contributeToGoal(b.id, goal.id, TZS(50_000), PIN, randomUUID());
      await contributeToGoal(owner.id, goal.id, TZS(100_000), PIN, randomUUID());

      const funded = await prisma.circleGoal.findUniqueOrThrow({ where: { id: goal.id }, include: { wallet: true } });
      expect(funded.wallet!.balance).toBe(TZS(200_000));
      expect(funded.status).toBe('ACHIEVED');

      await expect(requestWithdrawal(owner.id, goal.id, { amount: TZS(300_000), destination: 'MEMBER_WALLET' }))
        .rejects.toMatchObject({ code: 'GOAL_FUNDS_INSUFFICIENT' });
      const w = await requestWithdrawal(owner.id, goal.id, { amount: TZS(120_000), destination: 'MEMBER_WALLET', reason: 'Venue deposit' });
      expect(w.status).toBe('PENDING_APPROVAL');
      expect(w.approvalsRequired).toBe(1);

      await expect(decideWithdrawal(owner.id, w.id, 'APPROVE')).rejects.toBeTruthy();
      await expect(executeWithdrawal(owner.id, w.id, PIN)).rejects.toMatchObject({ code: 'WITHDRAWAL_NOT_APPROVED' });
      expect((await decideWithdrawal(a.id, w.id, 'APPROVE')).status).toBe('APPROVED');

      const before = await balanceOf(owner.id);
      const done = await executeWithdrawal(owner.id, w.id, PIN);
      expect(done.status).toBe('EXECUTED');
      expect((await balanceOf(owner.id)) - before).toBe(TZS(120_000));
      expect((await executeWithdrawal(owner.id, w.id, PIN)).transactionId).toBe(done.transactionId);
    });
  });

  describe('online gateway', () => {
    it('takes a wallet payment and a mobile money payment, then delivers signed webhooks', { timeout: 300_000 }, async () => {
      const { owner, business } = await createMerchant();
      const { secret } = await createWebhookEndpoint(business.id, 'https://merchant.example.com/hooks', ['payment_intent.succeeded']);

      const walletIntent = await createIntent({ businessId: business.id, amount: TZS(15_000), channel: 'DASHBOARD', createdByUserId: owner.id });
      expect(walletIntent.status).toBe('CREATED');
      const payer = await fundedUser(100_000);
      const paid = await payIntentWithWallet(payer.id, walletIntent.checkoutToken, PIN);
      expect(paid.status).toBe('SUCCEEDED');

      const mmIntent = await createIntent({ businessId: business.id, amount: TZS(8_000), channel: 'DASHBOARD', createdByUserId: owner.id });
      const mm = await payIntentWithMobileMoney(mmIntent.checkoutToken, '+255712345678');
      expect(mm.status).toBe('SUCCEEDED');
      expect(await businessBalance(business.id)).toBeGreaterThanOrEqual(TZS(8_000));

      const failIntent = await createIntent({ businessId: business.id, amount: TZS(8_000), channel: 'DASHBOARD' });
      expect((await payIntentWithMobileMoney(failIntent.checkoutToken, '+255712340000')).status).toBe('FAILED');

      const seen: Array<{ body: string; header: string }> = [];
      const fetchMock = vi.fn(async (_url: string | URL | Request, init?: RequestInit) => {
        seen.push({ body: String(init!.body), header: (init!.headers as Record<string, string>)['surepesa-signature']! });
        return new Response('ok', { status: 200 });
      });
      await deliverDueWebhooks(200, fetchMock as unknown as typeof fetch);
      const mine = seen.filter((s) => s.body.includes(walletIntent.id) || s.body.includes(mmIntent.id));
      expect(mine.length).toBe(2);
      for (const s of mine) {
        expect(verifyWebhookSignature(secret, s.header, s.body)).toBe(true);
        expect(JSON.parse(s.body).type).toBe('payment_intent.succeeded');
      }
      const deliveries = await prisma.webhookDelivery.findMany({ where: { endpoint: { businessId: business.id } } });
      expect(deliveries.every((d) => d.status === 'SUCCEEDED')).toBe(true);
    });

    it('limits cashier daily activity to the assigned outlet and includes confirmed transaction references', async () => {
      const { owner, business } = await createMerchant();
      const cashier = await createUser();
      const outlet = await prisma.outlet.create({ data: { businessId: business.id, name: 'Counter 1' } });
      await prisma.merchantMember.create({
        data: { businessId: business.id, userId: cashier.user.id, role: 'CASHIER', outletId: outlet.id },
      });

      const posIntent = await createIntent({
        businessId: business.id,
        amount: TZS(12_000),
        channel: 'POS',
        outletId: outlet.id,
        createdByUserId: cashier.user.id,
      });
      const otherOutletIntent = await createIntent({
        businessId: business.id,
        amount: TZS(45_000),
        channel: 'DASHBOARD',
        createdByUserId: owner.id,
      });
      const payer = await fundedUser(100_000);
      const paid = await payIntentWithWallet(payer.id, posIntent.checkoutToken, PIN);
      expect(paid.status).toBe('SUCCEEDED');
      const confirmedTransaction = await prisma.transaction.findUniqueOrThrow({ where: { id: paid.transactionId! } });

      const now = new Date();
      const dayStart = new Date(now.toLocaleDateString('en-CA', { timeZone: 'Africa/Dar_es_Salaam' }) + 'T00:00:00+03:00');
      const activity = await loadBusinessActivity({
        businessId: business.id,
        role: 'CASHIER',
        outletId: outlet.id,
        dayStart,
        dayEnd: new Date(dayStart.getTime() + 86_400_000),
        limit: 50,
      });

      expect(activity.summary.total).toBe(1);
      expect(activity.summary.succeeded).toBe(1);
      expect(activity.items).toHaveLength(1);
      expect(activity.items[0]).toMatchObject({
        id: posIntent.id,
        outletName: 'Counter 1',
        channel: 'POS',
        transaction: { reference: confirmedTransaction.reference, status: 'SUCCESS' },
      });
      expect(activity.items.some(item => item.id === otherOutletIntent.id)).toBe(false);

      const unassigned = await loadBusinessActivity({
        businessId: business.id,
        role: 'CASHIER',
        outletId: null,
        dayStart,
        dayEnd: new Date(dayStart.getTime() + 86_400_000),
        limit: 50,
      });
      expect(unassigned.summary.total).toBe(0);
    });

    it('reconciles merchant wallet postings with refunds and reversals', async () => {
      const { business } = await createMerchant();
      const payer = await fundedUser(100_000);
      const payment = await payMerchant({ payerUserId: payer.id, businessId: business.id, amount: TZS(10_000), idempotencyKey: randomUUID() });
      const reversible = await payMerchant({ payerUserId: payer.id, businessId: business.id, amount: TZS(5_000), idempotencyKey: randomUUID() });
      await refundPayment({ transactionId: payment.id, amount: TZS(2_000), reason: 'test refund', actor: SYSTEM });
      const reversal = await reverseTransaction(reversible.id, { reason: 'test reversal', actor: SYSTEM });
      const day = businessDayLabel(new Date());
      const range = businessDayRange(day)!;
      const report = await loadBusinessReconciliation({ businessId: business.id, ...range });
      expect(report.day).toBe(day);
      expect(report.summary).toMatchObject({ total: 4, gross: '15000.00', refunds: '2000.00', net: '8000.00', walletBalance: '8000.00' });
      expect(report.items.find(item => item.id === reversible.id)?.reversedBy).toMatchObject({ id: reversal.id });
      expect(report.items.find(item => item.id === reversal.id)?.reverses).toMatchObject({ id: reversible.id });
      expect(report.items.find(item => item.id === payment.id)?.reversedBy).toBeNull();
    });

    it('scopes API keys and enforces merchant roles', async () => {
      const { owner, business } = await createMerchant();
      const { fullKey: key } = await createApiKey(business.id, 'server', ['payment_intents:read'], owner.id);
      const authed = await authenticateApiKey(`Bearer ${key}`, 'payment_intents:read');
      expect(authed.businessId).toBe(business.id);
      await expect(authenticateApiKey(`Bearer ${key}`, 'payment_intents:write')).rejects.toBeTruthy();
      await expect(authenticateApiKey(`Bearer ${key}x`, 'payment_intents:read')).rejects.toBeTruthy();

      const cashier = await createUser();
      await prisma.merchantMember.create({ data: { businessId: business.id, userId: cashier.user.id, role: 'CASHIER' } });
      await expect(requireBusinessRole(cashier.user.id, business.id, ['OWNER', 'CASHIER'])).resolves.toMatchObject({ role: 'CASHIER' });
      await expect(requireBusinessRole(cashier.user.id, business.id, ['OWNER', 'FINANCE'])).rejects.toMatchObject({ code: 'BUSINESS_FORBIDDEN' });
      const outsider = await createUser();
      await expect(requireBusinessRole(outsider.user.id, business.id, ['OWNER'])).rejects.toMatchObject({ code: 'BUSINESS_NOT_FOUND' });
    });
  });

  describe('USSD simulator', () => {
    it('shows the menu, checks the balance and sends money once per session', async () => {
      const sender = await fundedUser(100_000);
      const recipient = await createUser();
      const local = (p: string) => `0${p.slice(4)}`;
      const sid = `ussd-${randomUUID()}`;

      expect(await handleUssd({ sessionId: sid, phoneNumber: sender.phoneNumber!, text: '' })).toMatch(/^CON SurePesa/);
      expect(await handleUssd({ sessionId: sid, phoneNumber: sender.phoneNumber!, text: `1*${PIN}` })).toMatch(/^END Balance: /);
      expect(await handleUssd({ sessionId: `ussd-${randomUUID()}`, phoneNumber: '+255799999999', text: '' })).toMatch(/not registered/);

      const sendSid = `ussd-${randomUUID()}`;
      const text = `2*${local(recipient.user.phoneNumber!)}*5000*${PIN}`;
      const before = await balanceOf(recipient.user.id);
      expect(await handleUssd({ sessionId: sendSid, phoneNumber: sender.phoneNumber!, text })).toMatch(/^END Sent/);
      await handleUssd({ sessionId: sendSid, phoneNumber: sender.phoneNumber!, text }); // gateway retry
      expect((await balanceOf(recipient.user.id)) - before).toBe(TZS(5_000));
    });
  });
});
