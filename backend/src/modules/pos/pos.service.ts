import { createHash, randomBytes } from 'node:crypto';
import { Business, PaymentIntent, PosTerminalCredential, Prisma } from '@prisma/client';
import { env } from '../../config/env';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError, PaymentRejectedError } from '../../lib/errors';
import { hashPassword, verifyPassword } from '../../lib/password';
import { fromMinorUnits, toMinorUnits } from '../../lib/money';
import { newCheckoutToken, newPaymentIntentReference, newTransactionReference } from '../../lib/reference';
import { businessDayLabel, businessDayRange } from '../../lib/business-day';
import { assertStrongPin } from '../../services/pin.service';
import { minorUnitsOf } from '../../services/receipt.service';
import { getOrCreateBusinessWallet, getSystemWallet, systemWalletCode } from '../../services/wallet.service';
import { applyRailOutcome } from '../../services/payment.service';
import { assertBillStillValid, inquireBill, inquireControlNumber, loadInquiry, resolveBillAmount } from '../bills/bills.service';
import { refreshIntent } from '../gateway/gateway.service';
import { requireBusinessRole, PERMISSIONS } from '../gateway/merchant-access';
import { assertPosPayment, normalizePairingCode, POS_PAIRING_MS, POS_PIN_ATTEMPTS, POS_PIN_LOCK_MS, POS_SESSION_MS, PosPaymentInput } from './pos.policy';

type Db = Prisma.TransactionClient | typeof prisma;
const hash = (value: string) => createHash('sha256').update(value).digest('hex');
const token = (kind: string) => `sp_pos_${kind}_${randomBytes(32).toString('base64url')}`;
const invalidSession = () => new AppError('POS_SESSION_REQUIRED', 'Unlock the terminal with your PIN', 401);
const invalidDevice = () => new AppError('POS_PAIRING_REQUIRED', 'Pair this terminal from Merchant → POS devices', 401);

function assertTerminalSimulatorAllowed(business: Pick<Business, 'kycStatus'>) {
  if (env.PAYMENT_ENV === 'production' || env.PAYMENT_PROVIDER !== 'SIMULATED') throw new AppError('POS_SANDBOX_DISABLED', 'Terminal test payments are unavailable in a live payment environment', 403);
  const mode = env.POS_SIMULATED_RAILS ?? env.SIMULATED_RAILS;
  if (mode === 'off') throw new PaymentRejectedError('SIMULATOR_DISABLED', 'Test payments are switched off on this server');
  // A terminal accepts payments for its approved merchant business. Personal wallet KYC
  // remains a separate policy and must not require the owner/cashier to verify twice.
  if (mode === 'verified' && business.kycStatus !== 'APPROVED') {
    throw new AppError('BUSINESS_VERIFICATION_REQUIRED', 'This business is not approved for POS payments. Check Business verification in Merchant.', 403);
  }
}

async function lockTerminalBusiness(db: Db, businessId: string) {
  // SHARE permits concurrent terminals and foreign-key checks while serializing approval
  // changes with enrollment and new payment decisions.
  await db.$queryRaw`SELECT id FROM businesses WHERE id = ${businessId}::uuid FOR SHARE`;
  const business = await db.business.findUniqueOrThrow({ where: { id: businessId } });
  if (!business.isActive) throw new AppError('MERCHANT_UNAVAILABLE', 'This merchant cannot accept payments', 403);
  assertTerminalSimulatorAllowed(business);
  return business;
}

async function terminalContext(db: Db, credential: Pick<PosTerminalCredential, 'deviceId' | 'cashierUserId'>, lockBusiness = false) {
  const device = await db.posDevice.findUnique({ where: { id: credential.deviceId }, include: { business: true, outlet: true } });
  if (!device || device.status !== 'ACTIVE') throw new AppError('DEVICE_NOT_ACTIVE', 'This terminal is suspended or retired. Contact the merchant owner.', 403);
  if (lockBusiness) {
    // Keep approval stable through enrollment or a payment decision. A concurrent KYB
    // revocation either commits first and is rejected here, or waits for this decision.
    device.business = await lockTerminalBusiness(db, device.businessId);
  }
  if (!device.business.isActive || !device.outlet.isActive) throw new AppError('MERCHANT_UNAVAILABLE', 'This merchant or outlet cannot accept payments', 403);
  if (!credential.cashierUserId) throw invalidDevice();
  const cashier = await db.user.findUnique({ where: { id: credential.cashierUserId }, include: { profile: true } });
  if (!cashier || cashier.status !== 'ACTIVE') throw new AppError('CASHIER_UNAVAILABLE', 'The assigned cashier is not active', 403);
  const member = device.business.ownerId === cashier.id ? null : await db.merchantMember.findUnique({ where: { businessId_userId: { businessId: device.businessId, userId: cashier.id } } });
  if (device.business.ownerId !== cashier.id && (!member?.isActive || !['FINANCE', 'CASHIER'].includes(member.role) || (member.role === 'CASHIER' && member.outletId !== device.outletId))) {
    throw new AppError('CASHIER_UNAVAILABLE', 'The assigned cashier no longer has access to this outlet', 403);
  }
  assertTerminalSimulatorAllowed(device.business);
  return { device, cashier, terminal: {
    id: device.id, label: device.label, serial: device.serial, status: device.status,
    businessId: device.businessId, businessName: device.business.tradingName,
    outletId: device.outletId, outletName: device.outlet.name,
    cashierName: cashier.profile ? `${cashier.profile.firstName} ${cashier.profile.lastName}` : (device.business.ownerId === cashier.id ? 'Merchant owner' : 'Assigned cashier'),
  } };
}

export type TerminalContext = Awaited<ReturnType<typeof terminalContext>> & { credential: PosTerminalCredential; sessionHash: string };

function bearer(header: string | undefined, kind: 'device' | 'session'): string {
  const raw = header?.startsWith('Bearer ') ? header.slice(7) : '';
  if (!new RegExp(`^sp_pos_${kind}_[A-Za-z0-9_-]{43}$`).test(raw)) throw (kind === 'device' ? invalidDevice() : invalidSession());
  return hash(raw);
}

export async function authenticateTerminal(header: string | undefined): Promise<TerminalContext> {
  const sessionHash = bearer(header, 'session');
  const credential = await prisma.posTerminalCredential.findUnique({ where: { sessionTokenHash: sessionHash } });
  if (!credential?.sessionExpiresAt || credential.sessionExpiresAt <= new Date()) throw invalidSession();
  const context = await terminalContext(prisma, credential);
  if (!context.device.lastSeenAt || Date.now() - context.device.lastSeenAt.getTime() > 30_000) {
    await prisma.posDevice.update({ where: { id: context.device.id }, data: { lastSeenAt: new Date() } });
  }
  return { ...context, credential, sessionHash };
}

/** Serialize terminal mutations with suspend/re-pair, then recheck the session and server scopes. */
async function lockedContext(tx: Prisma.TransactionClient, context: TerminalContext, lockBusiness = true) {
  await tx.$queryRaw`SELECT id FROM pos_devices WHERE id = ${context.device.id}::uuid FOR UPDATE`;
  await tx.$queryRaw`SELECT device_id FROM pos_terminal_credentials WHERE device_id = ${context.device.id}::uuid FOR UPDATE`;
  const credential = await tx.posTerminalCredential.findUnique({ where: { deviceId: context.device.id } });
  if (!credential || credential.sessionTokenHash !== context.sessionHash || !credential.sessionExpiresAt || credential.sessionExpiresAt <= new Date()) throw invalidSession();
  return terminalContext(tx, credential, lockBusiness);
}

export async function issueTerminalPairing(businessId: string, deviceId: string, actorUserId: string, cashierUserId = actorUserId) {
  await requireBusinessRole(actorUserId, businessId, PERMISSIONS.manageBusiness);
  const access = await requireBusinessRole(cashierUserId, businessId, PERMISSIONS.acceptPayments);
  const device = await prisma.posDevice.findUnique({ where: { id: deviceId }, include: { outlet: true } });
  if (!device || device.businessId !== businessId) throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
  if (device.kind === 'PRINTED_QR') throw new AppError('DEVICE_NOT_PAIRABLE', 'Printed QR codes cannot pair as terminals', 400);
  if (device.status !== 'ACTIVE' || !device.outlet.isActive) throw new AppError('DEVICE_NOT_ACTIVE', 'Activate this device and outlet before pairing', 409);
  if (access.role === 'CASHIER' && access.outletId !== device.outletId) throw new AppError('CASHIER_OUTLET_MISMATCH', 'Choose a cashier assigned to this outlet', 403);
  const cashier = await prisma.user.findUniqueOrThrow({ where: { id: cashierUserId }, include: { profile: true } });
  if (cashier.status !== 'ACTIVE') throw new AppError('CASHIER_UNAVAILABLE', 'The cashier account is not active', 403);
  if (!access.business.isActive) throw new AppError('MERCHANT_UNAVAILABLE', 'This merchant cannot accept payments', 403);
  assertTerminalSimulatorAllowed(access.business);
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const code = [...randomBytes(12)].map(n => alphabet[n % alphabet.length]).join('');
  const expiresAt = new Date(Date.now() + POS_PAIRING_MS);
  await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM pos_devices WHERE id = ${device.id}::uuid FOR UPDATE`;
    await terminalContext(tx, { deviceId, cashierUserId }, true);
    await tx.posTerminalCredential.upsert({
      where: { deviceId },
      create: { deviceId, pairingCodeHash: hash(code), pairingExpiresAt: expiresAt, pairingCashierId: cashierUserId },
      update: { pairingCodeHash: hash(code), pairingExpiresAt: expiresAt, pairingCashierId: cashierUserId },
    });
    await tx.auditLog.create({ data: { actorType: 'USER', actorId: actorUserId, action: 'POS_PAIRING_ISSUED', entityType: 'PosDevice', entityId: deviceId, after: { cashierUserId, expiresAt: expiresAt.toISOString() } } });
  }, TX_OPTIONS);
  return { code, expiresAt, deviceId, deviceLabel: device.label, outletName: device.outlet.name, cashierName: cashier.profile ? `${cashier.profile.firstName} ${cashier.profile.lastName}` : access.role === 'OWNER' ? 'Merchant owner' : 'Assigned cashier', sandbox: true as const };
}

export async function revokeTerminalPairing(businessId: string, deviceId: string, actorUserId: string) {
  await requireBusinessRole(actorUserId, businessId, PERMISSIONS.manageBusiness);
  const device = await prisma.posDevice.findFirst({ where: { id: deviceId, businessId } });
  if (!device) throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
  await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM pos_devices WHERE id = ${deviceId}::uuid FOR UPDATE`;
    await tx.posTerminalCredential.deleteMany({ where: { deviceId } });
    await tx.auditLog.create({ data: { actorType: 'USER', actorId: actorUserId, action: 'POS_PAIRING_REVOKED', entityType: 'PosDevice', entityId: deviceId } });
  }, TX_OPTIONS);
}

export async function pairTerminal(rawCode: string, pin: string) {
  if (!/^\d{6}$/.test(pin)) throw new AppError('INVALID_PIN_FORMAT', 'Choose a six-digit terminal PIN', 400);
  assertStrongPin(pin);
  const codeHash = hash(normalizePairingCode(rawCode));
  const candidate = await prisma.posTerminalCredential.findUnique({ where: { pairingCodeHash: codeHash } });
  const pairingError = () => new AppError('INVALID_PAIRING_CODE', 'This pairing code is invalid, expired or already used. Generate a new code in Merchant.', 400);
  if (!candidate) throw pairingError();
  const pinHash = await hashPassword(pin);
  const deviceToken = token('device');
  const sessionToken = token('session');
  const sessionExpiresAt = new Date(Date.now() + POS_SESSION_MS);
  const terminal = await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM pos_devices WHERE id = ${candidate.deviceId}::uuid FOR UPDATE`;
    await tx.$queryRaw`SELECT device_id FROM pos_terminal_credentials WHERE device_id = ${candidate.deviceId}::uuid FOR UPDATE`;
    const current = await tx.posTerminalCredential.findUnique({ where: { deviceId: candidate.deviceId } });
    if (!current || current.pairingCodeHash !== codeHash || !current.pairingExpiresAt || current.pairingExpiresAt <= new Date() || !current.pairingCashierId) throw pairingError();
    const credential = await tx.posTerminalCredential.update({ where: { deviceId: current.deviceId }, data: {
      deviceTokenHash: hash(deviceToken), pinHash, pinAttempts: 0, pinLockedUntil: null,
      sessionTokenHash: hash(sessionToken), sessionExpiresAt, cashierUserId: current.pairingCashierId,
      pairedAt: new Date(), pairingCodeHash: null, pairingExpiresAt: null, pairingCashierId: null,
    } });
    const context = await terminalContext(tx, credential, true);
    await tx.posDevice.update({ where: { id: current.deviceId }, data: { lastSeenAt: new Date() } });
    await tx.auditLog.create({ data: { actorType: 'USER', actorId: credential.cashierUserId!, action: 'POS_TERMINAL_PAIRED', entityType: 'PosDevice', entityId: current.deviceId } });
    return context.terminal;
  }, TX_OPTIONS);
  return { deviceToken, sessionToken, sessionExpiresAt, terminal, sandbox: true as const };
}

export async function unlockTerminal(header: string | undefined, pin: string) {
  const deviceTokenHash = bearer(header, 'device');
  const candidate = await prisma.posTerminalCredential.findUnique({ where: { deviceTokenHash } });
  if (!candidate) throw invalidDevice();
  const sessionToken = token('session');
  const sessionExpiresAt = new Date(Date.now() + POS_SESSION_MS);
  const result = await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM pos_devices WHERE id = ${candidate.deviceId}::uuid FOR UPDATE`;
    await tx.$queryRaw`SELECT device_id FROM pos_terminal_credentials WHERE device_id = ${candidate.deviceId}::uuid FOR UPDATE`;
    const credential = await tx.posTerminalCredential.findUnique({ where: { deviceId: candidate.deviceId } });
    if (!credential || credential.deviceTokenHash !== deviceTokenHash || !credential.pinHash) throw invalidDevice();
    const context = await terminalContext(tx, credential, true);
    if (credential.pinLockedUntil && credential.pinLockedUntil > new Date()) return { error: new AppError('PIN_LOCKED', 'Too many incorrect PINs. Try again in 30 minutes or ask the merchant owner to pair again.', 423) };
    if (!await verifyPassword(pin, credential.pinHash)) {
      const attempts = credential.pinLockedUntil ? 1 : credential.pinAttempts + 1;
      const locked = attempts >= POS_PIN_ATTEMPTS;
      await tx.posTerminalCredential.update({ where: { deviceId: credential.deviceId }, data: { pinAttempts: locked ? 0 : attempts, pinLockedUntil: locked ? new Date(Date.now() + POS_PIN_LOCK_MS) : null } });
      return { error: new AppError(locked ? 'PIN_LOCKED' : 'WRONG_PIN', locked ? 'Too many incorrect PINs. The terminal is locked for 30 minutes.' : `Incorrect PIN. ${POS_PIN_ATTEMPTS - attempts} attempts remaining.`, locked ? 423 : 403) };
    }
    await tx.posTerminalCredential.update({ where: { deviceId: credential.deviceId }, data: { sessionTokenHash: hash(sessionToken), sessionExpiresAt, pinAttempts: 0, pinLockedUntil: null } });
    await tx.posDevice.update({ where: { id: credential.deviceId }, data: { lastSeenAt: new Date() } });
    return { terminal: context.terminal };
  }, TX_OPTIONS);
  if (result.error) throw result.error;
  return { sessionToken, sessionExpiresAt, terminal: result.terminal!, sandbox: true as const };
}

export async function lockTerminal(context: TerminalContext) {
  await prisma.posTerminalCredential.updateMany({ where: { deviceId: context.device.id, sessionTokenHash: context.sessionHash }, data: { sessionTokenHash: null, sessionExpiresAt: null } });
}

export async function lookupTerminalBill(context: TerminalContext, reference: string, billerCode?: string) {
  // Reuse the existing biller directory and verified inquiry rules, then bind the result to this terminal.
  const inquiry = billerCode ? await inquireBill(context.cashier.id, billerCode, reference) : await inquireControlNumber(context.cashier.id, reference);
  const paid = inquiry.amountType === 'FIXED' ? await prisma.billPayment.findFirst({ where: { billerId: inquiry.billerId, reference: inquiry.reference } }) : null;
  await prisma.billInquiry.update({ where: { id: inquiry.id }, data: {
    posDeviceId: context.device.id,
    ...(paid ? { status: 'REJECTED', failureReason: 'This fixed bill reference has already been paid in the test environment.' } : {}),
  } });
  return loadInquiry(inquiry.id);
}

type PosMetadata = {
  kind: 'POS_TERMINAL_SANDBOX'; purpose: 'MERCHANT' | 'BILL'; rail: string; provider: string | null;
  payerPhone: string | null; destination: string; destinationBusinessId: string;
  billInquiryId: string | null; billReference: string | null; fingerprint: string; requestKey: string;
  decision?: 'APPROVE' | 'DECLINE';
};
export function terminalMetadata(intent: Pick<PaymentIntent, 'metadata'>): PosMetadata | null {
  const value = intent.metadata;
  return value && typeof value === 'object' && !Array.isArray(value) && value.kind === 'POS_TERMINAL_SANDBOX' ? value as unknown as PosMetadata : null;
}

export async function createTerminalPayment(context: TerminalContext, input: PosPaymentInput, requestKey: string) {
  assertPosPayment(input);
  const units = await minorUnitsOf('TZS');
  const amount = toMinorUnits(input.amount, units);
  const fingerprint = hash(JSON.stringify([amount.toString(), input.rail, input.provider ?? null, input.payerPhone ?? null, input.billInquiryId ?? null]));
  const idempotencyKey = `pos:${context.device.id}:${requestKey}`;
  const replay = await prisma.paymentIntent.findUnique({ where: { businessId_idempotencyKey: { businessId: context.device.businessId, idempotencyKey } } });
  if (replay) {
    if (terminalMetadata(replay)?.fingerprint !== fingerprint) throw new AppError('IDEMPOTENCY_KEY_REUSED', 'This request key belongs to a different payment', 409);
    return presentTerminalPayment(await refreshIntent(replay));
  }
  const inquiry = input.billInquiryId ? await loadInquiry(input.billInquiryId) : null;
  if (inquiry) {
    if (inquiry.userId !== context.cashier.id || inquiry.posDeviceId !== context.device.id) throw new AppError('BILL_INQUIRY_NOT_FOUND', 'Look up this bill on this terminal', 404);
    await assertBillStillValid(inquiry);
    resolveBillAmount(inquiry, amount);
  }
  const metadata: PosMetadata = {
    kind: 'POS_TERMINAL_SANDBOX', purpose: inquiry ? 'BILL' : 'MERCHANT', rail: input.rail,
    provider: input.provider ?? null, payerPhone: input.payerPhone ?? null,
    destination: inquiry?.biller.name ?? context.device.business.tradingName,
    destinationBusinessId: inquiry?.biller.businessId ?? context.device.businessId,
    billInquiryId: inquiry?.id ?? null, billReference: inquiry?.reference ?? null,
    fingerprint, requestKey,
  };
  const intent = await prisma.$transaction(async tx => {
    await lockedContext(tx, context);
    const existing = await tx.paymentIntent.findUnique({ where: { businessId_idempotencyKey: { businessId: context.device.businessId, idempotencyKey } } });
    if (existing) {
      if (terminalMetadata(existing)?.fingerprint !== metadata.fingerprint) throw new AppError('IDEMPOTENCY_KEY_REUSED', 'This request key belongs to a different payment', 409);
      return existing;
    }
    return tx.paymentIntent.create({ data: {
      reference: newPaymentIntentReference(), businessId: context.device.businessId,
      outletId: context.device.outletId, posDeviceId: context.device.id, createdByUserId: context.cashier.id,
      amount, channel: 'POS', checkoutToken: newCheckoutToken(), idempotencyKey,
      description: inquiry ? `${inquiry.biller.name} ${inquiry.reference} (test bill payment)` : `${context.device.outlet.name} — ${context.device.label} (test payment)`,
      expiresAt: new Date(Date.now() + 10 * 60_000), metadata,
    } });
  }, TX_OPTIONS);
  return presentTerminalPayment(await refreshIntent(intent));
}

export async function loadTerminalIntent(context: TerminalContext, id: string) {
  const intent = await prisma.paymentIntent.findFirst({ where: { id, posDeviceId: context.device.id, businessId: context.device.businessId } });
  if (!intent || !terminalMetadata(intent)) throw new AppError('POS_PAYMENT_NOT_FOUND', 'Payment not found on this terminal', 404);
  return refreshIntent(intent);
}

async function linkBillPayment(intent: PaymentIntent) {
  const metadata = terminalMetadata(intent);
  if (intent.status !== 'SUCCEEDED' || !intent.transactionId || !metadata?.billInquiryId) return;
  const inquiry = await loadInquiry(metadata.billInquiryId);
  await prisma.billPayment.upsert({ where: { transactionId: intent.transactionId }, update: {}, create: {
    inquiryId: inquiry.id, billerId: inquiry.billerId, payerId: intent.createdByUserId!,
    reference: inquiry.reference, amount: intent.amount, transactionId: intent.transactionId,
  } });
}

export async function presentTerminalPayment(intent: PaymentIntent) {
  const metadata = terminalMetadata(intent)!;
  const attempt = intent.transactionId ? null : await prisma.paymentAttempt.findFirst({ where: { intentId: intent.id }, orderBy: { createdAt: 'desc' }, include: { transaction: true } });
  const txn = intent.transactionId ? await prisma.transaction.findUnique({ where: { id: intent.transactionId }, select: { id: true, reference: true, completedAt: true } }) : attempt?.transaction;
  await linkBillPayment(intent);
  return {
    id: intent.id, reference: intent.reference, amount: fromMinorUnits(intent.amount, await minorUnitsOf('TZS')),
    status: intent.status, rail: metadata.rail, provider: metadata.provider, purpose: metadata.purpose,
    destination: metadata.destination, createdAt: intent.createdAt, completedAt: txn?.completedAt ?? null,
    transactionId: txn?.id ?? null, transactionReference: txn?.reference ?? null,
    billReference: metadata.billReference, idempotencyKey: metadata.requestKey, sandbox: true as const,
  };
}

/** The first test decision is durable. Retries finish that same transaction; they never create a second posting. */
export async function simulateTerminalPayment(context: TerminalContext, id: string, outcome: 'APPROVE' | 'DECLINE') {
  const selected = await loadTerminalIntent(context, id);
  const meta = terminalMetadata(selected)!;
  if (meta.billInquiryId && !meta.decision && outcome === 'APPROVE') await assertBillStillValid(await loadInquiry(meta.billInquiryId));
  const prepared = await prisma.$transaction(async tx => {
    await lockedContext(tx, context, false);
    await tx.$queryRaw`SELECT id FROM payment_intents WHERE id = ${id}::uuid FOR UPDATE`;
    const intent = await tx.paymentIntent.findUniqueOrThrow({ where: { id } });
    const metadata = terminalMetadata(intent)!;
    if (metadata.decision && metadata.decision !== outcome) throw new AppError('POS_DECISION_FINAL', 'This test payment already has a different outcome', 409);
    const existing = await tx.paymentAttempt.findFirst({ where: { intentId: id }, include: { transaction: true } });
    if (existing?.transaction) return { txnId: existing.transaction.id, outcome: metadata.decision ?? outcome };
    if (intent.status !== 'CREATED' || intent.expiresAt <= new Date()) throw new AppError('INTENT_NOT_PAYABLE', 'This payment is no longer awaiting approval', 409);
    const destinationBusiness = await tx.business.findUnique({ where: { id: metadata.destinationBusinessId } });
    if (!destinationBusiness?.isActive) throw new AppError('MERCHANT_UNAVAILABLE', 'The payment destination is unavailable', 409);
    if (metadata.billInquiryId && outcome === 'APPROVE') {
      await tx.$queryRaw`SELECT id FROM bill_inquiries WHERE id = ${metadata.billInquiryId}::uuid FOR UPDATE`;
      const inquiry = await tx.billInquiry.findUniqueOrThrow({ where: { id: metadata.billInquiryId } });
      // Fixed bills are one obligation even when re-inquired on another terminal. The biller
      // lock serializes those claims; variable meter top-ups may use a fresh inquiry again.
      if (inquiry.amountType === 'FIXED') await tx.$queryRaw`SELECT id FROM billers WHERE id = ${inquiry.billerId}::uuid FOR UPDATE`;
      const paid = await tx.billPayment.findFirst({ where: inquiry.amountType === 'FIXED'
        ? { billerId: inquiry.billerId, reference: inquiry.reference }
        : { inquiryId: metadata.billInquiryId } });
      const claimFilters: Prisma.PaymentIntentWhereInput[] = inquiry.amountType === 'FIXED'
        ? [{ metadata: { path: ['billReference'], equals: inquiry.reference } }, { metadata: { path: ['destinationBusinessId'], equals: metadata.destinationBusinessId } }]
        : [{ metadata: { path: ['billInquiryId'], equals: metadata.billInquiryId } }];
      const alreadyClaimed = await tx.paymentIntent.findFirst({ where: {
        id: { not: id }, status: { in: ['PENDING', 'SUCCEEDED'] },
        AND: [...claimFilters, { metadata: { path: ['decision'], equals: 'APPROVE' } }],
      } });
      const walletPayment = inquiry.amountType === 'FIXED' ? await tx.transaction.findFirst({ where: {
        status: { in: ['PROCESSING', 'SUCCESS'] },
        AND: [
          { metadata: { path: ['kind'], equals: 'BILL_PAYMENT' } },
          { metadata: { path: ['billerId'], equals: inquiry.billerId } },
          { metadata: { path: ['billReference'], equals: inquiry.reference } },
        ],
      } }) : null;
      if (paid || alreadyClaimed || walletPayment) throw new AppError('BILL_ALREADY_PAID', 'This bill has already been paid or is being paid. Check the existing payment.', 409);
    }
    // Take the business lock after any biller lock, matching shared wallet bill settlement.
    // The fresh read prevents revocation between authentication and this durable decision.
    await lockTerminalBusiness(tx, context.device.businessId);
    const destination = await getOrCreateBusinessWallet(tx, metadata.destinationBusinessId, 'TZS');
    const float = await getSystemWallet(tx, systemWalletCode.float('TZS'));
    // Use the shared transaction shape and applyRailOutcome ledger engine. No provider or bank is contacted.
    const txn = await tx.transaction.create({ data: {
      reference: newTransactionReference(), type: 'MERCHANT_COLLECTION', status: 'PROCESSING',
      sourceWalletId: float.id, destinationWalletId: destination.id, amount: intent.amount,
      currencyCode: 'TZS', fee: 0n, providerName: 'SIMULATED', description: intent.description,
      metadata: { kind: 'POS_TERMINAL_SANDBOX', decision: outcome, intentId: id, deviceId: context.device.id, rail: metadata.rail, provider: metadata.provider, purpose: metadata.purpose, sandbox: true },
      events: { create: { fromStatus: null, toStatus: 'PROCESSING', actorType: 'USER', actorId: context.cashier.id, note: `POS test ${outcome.toLowerCase()}` } },
    } });
    await tx.paymentAttempt.create({ data: { intentId: id, method: 'POS_SIMULATED', payerPhone: metadata.payerPhone, transactionId: txn.id } });
    await tx.paymentIntent.update({ where: { id }, data: { status: 'PENDING', metadata: { ...metadata, decision: outcome } } });
    return { txnId: txn.id, outcome };
  }, TX_OPTIONS);
  await applyRailOutcome(prepared.txnId, prepared.outcome === 'APPROVE'
    ? { status: 'SUCCESS', providerReference: `SIM-POS-${id}` }
    : { status: 'FAILED', failureCode: 'SIMULATED_DECLINE', failureReason: 'Test payment declined on terminal' }, 'terminal sandbox decision');
  return presentTerminalPayment(await refreshIntent(await prisma.paymentIntent.findUniqueOrThrow({ where: { id } })));
}

export async function listTerminalPayments(context: TerminalContext) {
  const where = { businessId: context.device.businessId, posDeviceId: context.device.id, metadata: { path: ['kind'], equals: 'POS_TERMINAL_SANDBOX' } } satisfies Prisma.PaymentIntentWhereInput;
  const pending = await prisma.paymentIntent.findMany({ where: { ...where, status: { in: ['CREATED', 'PENDING'] } }, take: 200, orderBy: { createdAt: 'desc' } });
  await Promise.all(pending.map(refreshIntent));
  const day = businessDayLabel(new Date());
  const range = businessDayRange(day)!;
  const [items, daily] = await Promise.all([
    prisma.paymentIntent.findMany({ where, orderBy: { createdAt: 'desc' }, take: 100 }),
    prisma.paymentIntent.findMany({ where: { ...where, createdAt: { gte: range.dayStart, lt: range.dayEnd } }, select: { status: true, amount: true, metadata: true } }),
  ]);
  let merchantTotal = 0n, billTotal = 0n, paidCount = 0, pendingCount = 0, declinedCount = 0;
  for (const payment of daily) {
    if (payment.status === 'SUCCEEDED') { paidCount++; if (terminalMetadata(payment)?.purpose === 'BILL') billTotal += payment.amount; else merchantTotal += payment.amount; }
    else if (payment.status === 'CREATED' || payment.status === 'PENDING') pendingCount++;
    else declinedCount++;
  }
  const units = await minorUnitsOf('TZS');
  return { items: await Promise.all(items.map(presentTerminalPayment)), summary: { day, merchantTotal: fromMinorUnits(merchantTotal, units), billTotal: fromMinorUnits(billTotal, units), paidCount, pendingCount, declinedCount }, sandbox: true as const };
}
