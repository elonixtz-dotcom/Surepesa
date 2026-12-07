import { randomUUID } from 'node:crypto';
import type { Server } from 'node:http';
import type { KycStatus } from '@prisma/client';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { createApp } from '../src/app';
import { businessDayLabel, businessDayRange } from '../src/lib/business-day';
import { createDevice, createOutlet, createWebhookEndpoint, loadBusinessActivity, payIntentWithMobileMoney, setDeviceStatus } from '../src/modules/gateway/gateway.service';
import { checkRailNow, handleProviderCallback } from '../src/services/rail-sync.service';
import { getOrCreateBusinessWallet, getSystemWallet, systemWalletCode } from '../src/services/wallet.service';
import { deposit } from '../src/services/payment.service';
import { setPin } from '../src/services/pin.service';
import { inquireBill, payBill } from '../src/modules/bills/bills.service';
import {
  authenticateTerminal, createTerminalPayment, issueTerminalPairing, listTerminalPayments,
  loadTerminalIntent, lockTerminal, lookupTerminalBill, pairTerminal, revokeTerminalPairing,
  simulateTerminalPayment, unlockTerminal,
} from '../src/modules/pos/pos.service';

// Exercise the deployed verified policy even when the test runner's global simulator is
// open. This module-scoped override leaves Personal payment policy/environment unchanged.
vi.mock('../src/config/env', async importOriginal => {
  const actual = await importOriginal<typeof import('../src/config/env.js')>();
  return { ...actual, env: { ...actual.env, POS_SIMULATED_RAILS: 'verified' } };
});

// Only the user identity boundary is mocked. Merchant permissions, terminal authentication,
// route validation, database concurrency, shared transactions and ledger postings are real.
vi.mock('../src/middleware/auth', async () => {
  const { prisma: db } = await import('../src/lib/prisma.js');
  const { AppError } = await import('../src/lib/errors.js');
  return { requireAuth: async (req: any, _res: any, next: any) => {
    const user = typeof req.headers['x-test-user'] === 'string' ? await db.user.findUnique({ where: { id: req.headers['x-test-user'] } }) : null;
    if (!user) return next(new AppError('UNAUTHENTICATED', 'Test identity required', 401));
    req.user = user;
    next();
  } };
});

const hasDb = Boolean(process.env.DATABASE_URL);
const PIN = '246810';
const auth = (token: string) => `Bearer ${token}`;
const minor = (major: number) => BigInt(major) * 100n;
const fixedReference = () => `990${String(Math.floor(Math.random() * 1_000_000)).padStart(6, '0')}123`;
let server: Server;
let base: string;

async function user(kycStatus: KycStatus = 'APPROVED') {
  return prisma.user.create({ data: { email: `pos-test-${randomUUID()}@example.invalid`, status: 'ACTIVE', kycStatus, kycTier: kycStatus === 'APPROVED' ? 'TIER_2' : 'TIER_0' } });
}
async function merchantDevice(ownerKycStatus: KycStatus = 'NOT_STARTED', businessKycStatus: KycStatus = 'APPROVED') {
  const owner = await user(ownerKycStatus);
  const business = await prisma.business.create({ data: { ownerId: owner.id, merchantCode: `SPPOS${randomUUID().slice(0, 8)}`, legalName: 'POS integration test', tradingName: 'Connected test shop', kycStatus: businessKycStatus } });
  const outlet = await createOutlet(business.id, { name: 'Counter A' });
  const device = await createDevice(business.id, { outletId: outlet.id, kind: 'TERMINAL', label: 'Terminal A' });
  return { owner, business, outlet, device };
}
async function fixture() {
  const { owner, business, outlet, device } = await merchantDevice();
  const pairing = await issueTerminalPairing(business.id, device.id, owner.id);
  const enrollment = await pairTerminal(pairing.code, PIN);
  const context = await authenticateTerminal(auth(enrollment.sessionToken));
  return { owner, business, outlet, device, pairing, enrollment, context };
}
const balance = async (businessId: string) => (await prisma.wallet.findUnique({ where: { businessId_currencyCode: { businessId, currencyCode: 'TZS' } } }))?.balance ?? 0n;
async function request(path: string, options: { method?: string; token?: string; owner?: string; body?: unknown; key?: string } = {}) {
  const response = await fetch(base + path, { method: options.method ?? 'GET', headers: {
    ...(options.body === undefined ? {} : { 'content-type': 'application/json' }),
    ...(options.token ? { authorization: auth(options.token) } : {}),
    ...(options.owner ? { 'x-test-user': options.owner } : {}),
    ...(options.key ? { 'idempotency-key': options.key } : {}),
  }, ...(options.body === undefined ? {} : { body: JSON.stringify(options.body) }) });
  return { response, body: response.status === 204 ? null : await response.json() as any };
}

describe.skipIf(!hasDb)('paired terminal → shared merchant ledger (database)', () => {
  beforeAll(async () => {
    await new Promise<void>(resolve => { server = createApp().listen(0, '127.0.0.1', () => resolve()); });
    const address = server.address();
    if (!address || typeof address === 'string') throw new Error('No test server port');
    base = `http://127.0.0.1:${address.port}`;
  });
  afterAll(async () => {
    if (server) await new Promise<void>((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
    await prisma.$disconnect();
  });

  it('recognizes approved business verification without requiring or changing the owner’s Personal KYC', async () => {
    const f = await fixture();
    expect(f.owner.kycStatus).toBe('NOT_STARTED');
    const payment = await createTerminalPayment(f.context, { amount: '3500', rail: 'QR' }, randomUUID());
    expect((await simulateTerminalPayment(f.context, payment.id, 'APPROVE')).status).toBe('SUCCEEDED');
    expect(await balance(f.business.id)).toBe(minor(3500));
    expect(await prisma.user.findUniqueOrThrow({ where: { id: f.owner.id } })).toMatchObject({ kycStatus: 'NOT_STARTED', kycTier: 'TIER_0' });
    expect(await prisma.kycSubmission.count({ where: { userId: f.owner.id } })).toBe(0);
  });

  it('does not substitute an approved person for an unapproved merchant business', async () => {
    for (const status of ['NOT_STARTED', 'PENDING', 'REJECTED'] as const) {
      const f = await merchantDevice('APPROVED', status);
      await expect(issueTerminalPairing(f.business.id, f.device.id, f.owner.id)).rejects.toMatchObject({ code: 'BUSINESS_VERIFICATION_REQUIRED', status: 403 });
      expect(await prisma.posTerminalCredential.findUnique({ where: { deviceId: f.device.id } })).toBeNull();
    }
  });

  it('rechecks revoked business approval at enrollment, unlock and use, including a pending payment decision', async () => {
    const f = await fixture();
    const payment = await createTerminalPayment(f.context, { amount: '6000', rail: 'QR' }, randomUUID());
    const outstandingCode = await issueTerminalPairing(f.business.id, f.device.id, f.owner.id);
    await prisma.business.update({ where: { id: f.business.id }, data: { kycStatus: 'REJECTED' } });
    const blocked = { code: 'BUSINESS_VERIFICATION_REQUIRED', status: 403 };
    await expect(issueTerminalPairing(f.business.id, f.device.id, f.owner.id)).rejects.toMatchObject(blocked);
    await expect(pairTerminal(outstandingCode.code, PIN)).rejects.toMatchObject(blocked);
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), PIN)).rejects.toMatchObject(blocked);
    await expect(authenticateTerminal(auth(f.enrollment.sessionToken))).rejects.toMatchObject(blocked);
    await expect(createTerminalPayment(f.context, { amount: '1000', rail: 'QR' }, randomUUID())).rejects.toMatchObject(blocked);
    await expect(simulateTerminalPayment(f.context, payment.id, 'APPROVE')).rejects.toMatchObject(blocked);
    expect((await request('/v1/pos/payments', { token: f.enrollment.sessionToken })).response.status).toBe(403);
    expect((await prisma.paymentIntent.findUniqueOrThrow({ where: { id: payment.id } })).status).toBe('CREATED');
    expect(await prisma.paymentAttempt.count({ where: { intentId: payment.id } })).toBe(0);
    expect(await balance(f.business.id)).toBe(0n);
  });

  it('consumes pairing once, replaces enrollment, stores only hashes and omits secrets from merchant responses', async () => {
    const f = await fixture();
    await expect(pairTerminal(f.pairing.code, PIN)).rejects.toMatchObject({ code: 'INVALID_PAIRING_CODE' });
    const credential = await prisma.posTerminalCredential.findUniqueOrThrow({ where: { deviceId: f.device.id } });
    expect(credential.deviceTokenHash).not.toBe(f.enrollment.deviceToken);
    expect(credential.pinHash).not.toContain(PIN);
    expect(credential.pairingCodeHash).toBeNull();
    const visible = await request(`/v1/business/${f.business.id}/outlets`, { owner: f.owner.id });
    expect(visible.response.status).toBe(200);
    expect(visible.body.items[0].devices[0]).toMatchObject({ id: f.device.id, pairedAt: expect.any(String), cashierName: expect.any(String) });
    expect(JSON.stringify(visible.body)).not.toMatch(/TokenHash|pinHash|pairingCodeHash|terminalCredential/);

    const code = await issueTerminalPairing(f.business.id, f.device.id, f.owner.id);
    const races = await Promise.allSettled([pairTerminal(code.code, PIN), pairTerminal(code.code, PIN)]);
    expect(races.filter(result => result.status === 'fulfilled')).toHaveLength(1);
    await expect(authenticateTerminal(auth(f.enrollment.sessionToken))).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), PIN)).rejects.toMatchObject({ code: 'POS_PAIRING_REQUIRED' });

    const expired = await issueTerminalPairing(f.business.id, f.device.id, f.owner.id);
    await prisma.posTerminalCredential.update({ where: { deviceId: f.device.id }, data: { pairingExpiresAt: new Date(0) } });
    await expect(pairTerminal(expired.code, PIN)).rejects.toMatchObject({ code: 'INVALID_PAIRING_CODE' });
  });

  it('recovers a locked terminal with a different PIN only after consuming a fresh owner-issued code', async () => {
    const f = await fixture();
    const newPin = '864209';
    const enrollmentState = () => prisma.posTerminalCredential.findUniqueOrThrow({
      where: { deviceId: f.device.id },
      select: {
        deviceTokenHash: true, pinHash: true, pinAttempts: true, pinLockedUntil: true,
        sessionTokenHash: true, sessionExpiresAt: true, cashierUserId: true, pairedAt: true,
      },
    });
    const original = await enrollmentState();

    // Issuing or unsuccessfully consuming a recovery code must not disconnect the
    // current terminal or change its PIN. The owner can safely cancel the flow.
    const expiringCode = await issueTerminalPairing(f.business.id, f.device.id, f.owner.id);
    expect(await enrollmentState()).toEqual(original);
    await expect(pairTerminal(f.pairing.code, newPin)).rejects.toMatchObject({ code: 'INVALID_PAIRING_CODE' });
    expect(await enrollmentState()).toEqual(original);
    await prisma.posTerminalCredential.update({ where: { deviceId: f.device.id }, data: { pairingExpiresAt: new Date(0) } });
    await expect(pairTerminal(expiringCode.code, newPin)).rejects.toMatchObject({ code: 'INVALID_PAIRING_CODE' });
    expect(await enrollmentState()).toEqual(original);
    expect((await authenticateTerminal(auth(f.enrollment.sessionToken))).device.id).toBe(f.device.id);

    for (let attempt = 0; attempt < 4; attempt++) {
      await expect(unlockTerminal(auth(f.enrollment.deviceToken), '135791')).rejects.toMatchObject({ code: 'WRONG_PIN' });
    }
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), '135791')).rejects.toMatchObject({ code: 'PIN_LOCKED' });
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), PIN)).rejects.toMatchObject({ code: 'PIN_LOCKED' });
    const locked = await enrollmentState();
    expect(locked.pinLockedUntil!.getTime()).toBeGreaterThan(Date.now());

    const issued = await request(`/v1/business/${f.business.id}/devices/${f.device.id}/pairing`, {
      method: 'POST', owner: f.owner.id, body: {},
    });
    expect(issued.response.status).toBe(201);
    expect(await enrollmentState()).toEqual(locked);

    // The recovery route accepts the fresh owner-issued code and new PIN without
    // the forgotten PIN or an existing terminal session.
    const recovered = await request('/v1/pos/pair', {
      method: 'POST', body: { code: issued.body.code, pin: newPin },
    });
    expect(recovered.response.status).toBe(201);
    expect(recovered.body.terminal).toMatchObject({ id: f.device.id, businessId: f.business.id });
    expect(recovered.body.deviceToken).not.toBe(f.enrollment.deviceToken);
    expect(recovered.body.sessionToken).not.toBe(f.enrollment.sessionToken);
    expect(await enrollmentState()).toMatchObject({ pinAttempts: 0, pinLockedUntil: null });
    expect((await authenticateTerminal(auth(recovered.body.sessionToken))).device.id).toBe(f.device.id);
    await expect(authenticateTerminal(auth(f.enrollment.sessionToken))).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), PIN)).rejects.toMatchObject({ code: 'POS_PAIRING_REQUIRED' });
    await expect(unlockTerminal(auth(recovered.body.deviceToken), PIN)).rejects.toMatchObject({ code: 'WRONG_PIN' });
    const unlocked = await unlockTerminal(auth(recovered.body.deviceToken), newPin);
    expect((await authenticateTerminal(auth(unlocked.sessionToken))).device.id).toBe(f.device.id);
    expect(await enrollmentState()).toMatchObject({ pinAttempts: 0, pinLockedUntil: null });
  });

  it('locks PIN guesses, expires sessions, and invalidates old sessions on lock and unlock', async () => {
    const f = await fixture();
    await lockTerminal(f.context);
    await expect(authenticateTerminal(auth(f.enrollment.sessionToken))).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    for (let attempt = 0; attempt < 4; attempt++) await expect(unlockTerminal(auth(f.enrollment.deviceToken), '135791')).rejects.toMatchObject({ code: 'WRONG_PIN' });
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), '135791')).rejects.toMatchObject({ code: 'PIN_LOCKED' });
    await expect(unlockTerminal(auth(f.enrollment.deviceToken), PIN)).rejects.toMatchObject({ code: 'PIN_LOCKED' });
    await prisma.posTerminalCredential.update({ where: { deviceId: f.device.id }, data: { pinLockedUntil: new Date(0) } });
    const unlocked = await unlockTerminal(auth(f.enrollment.deviceToken), PIN);
    expect((await authenticateTerminal(auth(unlocked.sessionToken))).device.id).toBe(f.device.id);
    await prisma.posTerminalCredential.update({ where: { deviceId: f.device.id }, data: { sessionExpiresAt: new Date(0) } });
    await expect(authenticateTerminal(auth(unlocked.sessionToken))).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
  });

  it('creates once across concurrent retries and posts one balanced ledger payment only after test approval', async () => {
    const f = await fixture();
    const key = randomUUID();
    const input = { amount: '12500', rail: 'MOBILE_MONEY' as const, provider: 'M-Pesa', payerPhone: '0700000001' };
    const created = await Promise.all([createTerminalPayment(f.context, input, key), createTerminalPayment(f.context, input, key)]);
    expect(created[0]!.id).toBe(created[1]!.id);
    expect(created[0]).toMatchObject({ status: 'CREATED', purpose: 'MERCHANT', amount: '12500.00', sandbox: true, idempotencyKey: key });
    expect(await balance(f.business.id)).toBe(0n);
    expect((await listTerminalPayments(f.context)).summary).toMatchObject({ pendingCount: 1, merchantTotal: '0.00', paidCount: 0 });
    await expect(createTerminalPayment(f.context, { ...input, payerPhone: '0700000002' }, key)).rejects.toMatchObject({ code: 'IDEMPOTENCY_KEY_REUSED' });
    const approved = await Promise.all([simulateTerminalPayment(f.context, created[0]!.id, 'APPROVE'), simulateTerminalPayment(f.context, created[0]!.id, 'APPROVE')]);
    expect(approved.every(payment => payment.status === 'SUCCEEDED')).toBe(true);
    expect(approved[0]!.transactionId).toBe(approved[1]!.transactionId);
    expect(await balance(f.business.id)).toBe(minor(12500));
    const entries = await prisma.ledgerEntry.findMany({ where: { transactionId: approved[0]!.transactionId! } });
    expect(entries).toHaveLength(2);
    expect(entries.reduce((sum, line) => sum + line.amount, 0n)).toBe(0n);
    expect(await prisma.paymentAttempt.count({ where: { intentId: created[0]!.id } })).toBe(1);
    await expect(simulateTerminalPayment(f.context, created[0]!.id, 'DECLINE')).rejects.toMatchObject({ code: 'POS_DECISION_FINAL' });
    const declined = await createTerminalPayment(f.context, { amount: '7000', rail: 'QR' }, randomUUID());
    expect((await simulateTerminalPayment(f.context, declined.id, 'DECLINE')).status).toBe('FAILED');
    expect(await balance(f.business.id)).toBe(minor(12500));
    expect((await listTerminalPayments(f.context)).summary).toMatchObject({ merchantTotal: '12500.00', billTotal: '0.00', paidCount: 1, pendingCount: 0, declinedCount: 1 });
    const raw = await prisma.paymentIntent.findUniqueOrThrow({ where: { id: created[0]!.id } });
    await expect(payIntentWithMobileMoney(raw.checkoutToken, '+255712345678')).rejects.toMatchObject({ code: 'TERMINAL_SIMULATION_ONLY' });
  });

  it('enforces device/tenant/outlet/cashier boundaries and blocks pending approvals immediately after suspension', async () => {
    const a = await fixture(), b = await fixture();
    const payment = await createTerminalPayment(a.context, { amount: '4000', rail: 'CARD', provider: 'Visa' }, randomUUID());
    await expect(loadTerminalIntent(b.context, payment.id)).rejects.toMatchObject({ code: 'POS_PAYMENT_NOT_FOUND' });
    await expect(simulateTerminalPayment(b.context, payment.id, 'APPROVE')).rejects.toMatchObject({ code: 'POS_PAYMENT_NOT_FOUND' });
    await expect(issueTerminalPairing(a.business.id, a.device.id, b.owner.id)).rejects.toMatchObject({ code: 'BUSINESS_NOT_FOUND' });
    const cashier = await user();
    const otherOutlet = await createOutlet(a.business.id, { name: 'Counter B' });
    await prisma.merchantMember.create({ data: { businessId: a.business.id, userId: cashier.id, role: 'CASHIER', outletId: otherOutlet.id } });
    await expect(issueTerminalPairing(a.business.id, a.device.id, a.owner.id, cashier.id)).rejects.toMatchObject({ code: 'CASHIER_OUTLET_MISMATCH' });
    await setDeviceStatus(a.business.id, a.device.id, 'SUSPENDED');
    await expect(authenticateTerminal(auth(a.enrollment.sessionToken))).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    await expect(simulateTerminalPayment(a.context, payment.id, 'APPROVE')).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    await expect(createTerminalPayment(a.context, { amount: '5000', rail: 'QR' }, randomUUID())).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    expect(await balance(a.business.id)).toBe(0n);
    await setDeviceStatus(a.business.id, a.device.id, 'ACTIVE');
    await expect(authenticateTerminal(auth(a.enrollment.sessionToken))).rejects.toMatchObject({ code: 'POS_SESSION_REQUIRED' });
    const unlocked = await unlockTerminal(auth(a.enrollment.deviceToken), PIN);
    const current = await authenticateTerminal(auth(unlocked.sessionToken));
    expect((await simulateTerminalPayment(current, payment.id, 'APPROVE')).status).toBe('SUCCEEDED');
    await revokeTerminalPairing(a.business.id, a.device.id, a.owner.id);
    await expect(unlockTerminal(auth(a.enrollment.deviceToken), PIN)).rejects.toMatchObject({ code: 'POS_PAIRING_REQUIRED' });
  });

  it('uses verified bill amounts, sends bill collection to the biller, and keeps it out of merchant revenue', async () => {
    const f = await fixture();
    const webhook = await createWebhookEndpoint(f.business.id, 'https://merchant.example.com/pos-test', ['payment_intent.succeeded']);
    const inquiry = await lookupTerminalBill(f.context, fixedReference(), 'GEPG');
    expect(inquiry.status).toBe('VERIFIED');
    const amount = Number(inquiry.amount! / 100n);
    await expect(createTerminalPayment(f.context, { amount: String(amount + 1), rail: 'QR', billInquiryId: inquiry.id }, randomUUID())).rejects.toMatchObject({ code: 'BILL_AMOUNT_FIXED' });
    const before = await balance(inquiry.biller.businessId);
    const payment = await createTerminalPayment(f.context, { amount: String(amount), rail: 'QR', billInquiryId: inquiry.id }, randomUUID());
    const approved = await simulateTerminalPayment(f.context, payment.id, 'APPROVE');
    expect(approved).toMatchObject({ status: 'SUCCEEDED', purpose: 'BILL', destination: inquiry.biller.name, billReference: inquiry.reference });
    expect(await balance(f.business.id)).toBe(0n);
    expect(await balance(inquiry.biller.businessId) - before).toBe(inquiry.amount);
    expect(await prisma.billPayment.count({ where: { inquiryId: inquiry.id } })).toBe(1);
    const replay = await simulateTerminalPayment(f.context, payment.id, 'APPROVE');
    expect(replay.transactionId).toBe(approved.transactionId);
    const duplicatedInquiry = await createTerminalPayment(f.context, { amount: String(amount), rail: 'QR', billInquiryId: inquiry.id }, randomUUID());
    await expect(simulateTerminalPayment(f.context, duplicatedInquiry.id, 'APPROVE')).rejects.toMatchObject({ code: 'BILL_ALREADY_PAID' });
    const summary = (await listTerminalPayments(f.context)).summary;
    expect(summary.merchantTotal).toBe('0.00');
    expect(summary.billTotal).toBe(`${amount}.00`);
    const activity = await loadBusinessActivity({ businessId: f.business.id, role: 'OWNER', outletId: null, ...businessDayRange(businessDayLabel(new Date()))!, limit: 50 });
    expect(activity.items.find(item => item.id === payment.id)).toMatchObject({ purpose: 'BILL', outletName: f.outlet.name, deviceLabel: f.device.label, transaction: { reference: approved.transactionReference, status: 'SUCCESS' } });
    const event = await prisma.webhookDelivery.findFirstOrThrow({ where: { endpointId: webhook.endpoint.id } });
    expect(event.payload).toMatchObject({ livemode: false, data: { purpose: 'BILL', channel: 'POS', deviceId: f.device.id, destination: inquiry.biller.name, billReference: inquiry.reference } });
  });

  it('recovers a durable declined decision after interruption and refuses a conflicting generic callback', async () => {
    const f = await fixture();
    const payment = await createTerminalPayment(f.context, { amount: '3000', rail: 'QR' }, randomUUID());
    const intent = await prisma.paymentIntent.findUniqueOrThrow({ where: { id: payment.id } });
    const destination = await getOrCreateBusinessWallet(prisma, f.business.id, 'TZS');
    const float = await getSystemWallet(prisma, systemWalletCode.float('TZS'));
    // Persist the same state a process interruption can leave after accepting a decision,
    // before applyRailOutcome finishes. The rail poller must honor DECLINE, not query a provider.
    const txn = await prisma.transaction.create({ data: {
      reference: `POSRECOVERY-${randomUUID()}`, type: 'MERCHANT_COLLECTION', status: 'PROCESSING',
      sourceWalletId: float.id, destinationWalletId: destination.id, amount: minor(3000), currencyCode: 'TZS', fee: 0n, providerName: 'SIMULATED',
      metadata: { kind: 'POS_TERMINAL_SANDBOX', decision: 'DECLINE', intentId: intent.id },
    } });
    await prisma.paymentAttempt.create({ data: { intentId: intent.id, method: 'POS_SIMULATED', transactionId: txn.id } });
    await prisma.paymentIntent.update({ where: { id: intent.id }, data: { status: 'PENDING', metadata: { ...(intent.metadata as Record<string, string>), decision: 'DECLINE' } } });
    expect(await handleProviderCallback('SIMULATED', { eventId: randomUUID(), reference: txn.reference, status: 'SUCCESS' })).toBe('UNKNOWN_TRANSACTION');
    expect((await prisma.transaction.findUniqueOrThrow({ where: { id: txn.id } })).status).toBe('PROCESSING');
    expect(await checkRailNow({ ...txn, paymentMethod: null })).toBe('APPLIED');
    expect((await loadTerminalIntent(f.context, payment.id)).status).toBe('FAILED');
    expect(await balance(f.business.id)).toBe(0n);
    expect(await prisma.ledgerEntry.count({ where: { transactionId: txn.id } })).toBe(0);
  });

  it('revokes terminal access when the assigned cashier loses the merchant role', async () => {
    const f = await fixture();
    const cashier = await user();
    await prisma.merchantMember.create({ data: { businessId: f.business.id, userId: cashier.id, role: 'CASHIER', outletId: f.outlet.id } });
    const code = await issueTerminalPairing(f.business.id, f.device.id, f.owner.id, cashier.id);
    const enrollment = await pairTerminal(code.code, PIN);
    expect((await authenticateTerminal(auth(enrollment.sessionToken))).cashier.id).toBe(cashier.id);
    await prisma.merchantMember.update({ where: { businessId_userId: { businessId: f.business.id, userId: cashier.id } }, data: { isActive: false } });
    await expect(authenticateTerminal(auth(enrollment.sessionToken))).rejects.toMatchObject({ code: 'CASHIER_UNAVAILABLE' });
    await expect(unlockTerminal(auth(enrollment.deviceToken), PIN)).rejects.toMatchObject({ code: 'CASHIER_UNAVAILABLE' });
  });

  it('claims a fixed reference once across terminal inquiries while allowing repeated variable meter top-ups', async () => {
    const a = await fixture(), b = await fixture();
    const reference = fixedReference();
    const [ia, ib] = await Promise.all([lookupTerminalBill(a.context, reference, 'GEPG'), lookupTerminalBill(b.context, reference, 'GEPG')]);
    const amount = String(ia.amount! / 100n);
    const [pa, pb] = await Promise.all([
      createTerminalPayment(a.context, { amount, rail: 'QR', billInquiryId: ia.id }, randomUUID()),
      createTerminalPayment(b.context, { amount, rail: 'QR', billInquiryId: ib.id }, randomUUID()),
    ]);
    const outcomes = await Promise.allSettled([simulateTerminalPayment(a.context, pa.id, 'APPROVE'), simulateTerminalPayment(b.context, pb.id, 'APPROVE')]);
    expect(outcomes.filter(result => result.status === 'fulfilled')).toHaveLength(1);
    expect(outcomes.find(result => result.status === 'rejected')).toMatchObject({ status: 'rejected', reason: { code: 'BILL_ALREADY_PAID' } });
    expect((await lookupTerminalBill(a.context, reference, 'GEPG')).status).toBe('REJECTED');
    expect(await prisma.billPayment.count({ where: { billerId: ia.billerId, reference } })).toBe(1);
    for (let topup = 0; topup < 2; topup++) {
      const meter = await lookupTerminalBill(a.context, '12345678123', 'LUKU');
      expect(meter.amountType).toBe('VARIABLE');
      const payment = await createTerminalPayment(a.context, { amount: '5000', rail: 'QR', billInquiryId: meter.id }, randomUUID());
      expect((await simulateTerminalPayment(a.context, payment.id, 'APPROVE')).status).toBe('SUCCEEDED');
    }
  });

  it('shares the fixed-bill settlement lock with Personal, PushBill and USSD wallet payments', async () => {
    const f = await fixture();
    const payer = await user();
    await setPin(payer.id, PIN);
    const method = await prisma.paymentMethod.create({ data: { userId: payer.id, type: 'MOBILE_MONEY', provider: 'SIMULATED', accountNumber: '0700000001', maskedNumber: 'Test payer', status: 'VERIFIED' } });
    expect((await deposit({ userId: payer.id, paymentMethodId: method.id, amount: minor(1_000_000), idempotencyKey: randomUUID() })).status).toBe('SUCCESS');
    const reference = fixedReference();
    const [terminalInquiry, walletInquiry] = await Promise.all([lookupTerminalBill(f.context, reference, 'GEPG'), inquireBill(payer.id, 'GEPG', reference)]);
    const before = await balance(terminalInquiry.biller.businessId);
    const payment = await createTerminalPayment(f.context, { amount: String(terminalInquiry.amount! / 100n), rail: 'QR', billInquiryId: terminalInquiry.id }, randomUUID());
    const outcomes = await Promise.allSettled([
      simulateTerminalPayment(f.context, payment.id, 'APPROVE'),
      payBill({ payerId: payer.id, inquiryId: walletInquiry.id, pin: PIN, idempotencyKey: randomUUID() }),
    ]);
    const successes = outcomes.filter(result => result.status === 'fulfilled' && ('transaction' in result.value ? result.value.transaction.status === 'SUCCESS' : result.value.status === 'SUCCEEDED'));
    expect(successes).toHaveLength(1);
    expect(await balance(terminalInquiry.biller.businessId) - before).toBe(terminalInquiry.amount);
    expect(await prisma.billPayment.count({ where: { billerId: terminalInquiry.billerId, reference } })).toBe(1);
    expect(await balance(f.business.id)).toBe(0n);
    // A later wallet retry with a fresh inquiry also cannot double-pay the fixed obligation.
    const later = await inquireBill(payer.id, 'GEPG', reference);
    const denied = await payBill({ payerId: payer.id, inquiryId: later.id, pin: PIN, idempotencyKey: randomUUID() });
    expect(denied.transaction).toMatchObject({ status: 'FAILED', failureCode: 'BILL_ALREADY_PAID' });
  });

  it('honors the HTTP contract, rejects live phone numbers and unknown scope fields, and returns plain amount strings', async () => {
    const f = await fixture();
    const token = f.enrollment.sessionToken;
    expect((await request('/v1/pos/payments')).response.status).toBe(401);
    expect((await request('/v1/pos/me', { token })).body).toMatchObject({ terminal: { businessId: f.business.id, outletId: f.outlet.id }, sandbox: true });
    const billers = await request('/v1/pos/billers', { token });
    expect(billers.body.items.some((b: any) => b.code === 'GEPG')).toBe(true);
    const inquiry = await request('/v1/pos/bill-inquiries', { token, method: 'POST', body: { billerCode: 'GEPG', reference: '990987654321' } });
    expect(inquiry.response.status).toBe(201);
    expect(inquiry.body.amount).toMatch(/^\d+\.00$/);
    const invalidBill = await request('/v1/pos/bill-inquiries', { token, method: 'POST', body: { billerCode: 'GEPG', reference: '990987654000' } });
    expect(invalidBill.body.status).toBe('REJECTED');
    const expiredBill = await request('/v1/pos/bill-inquiries', { token, method: 'POST', body: { billerCode: 'GEPG', reference: '990987654999' } });
    expect(expiredBill.body.status).toBe('EXPIRED');
    for (const extra of [{ payerPhone: '0712345678' }, { businessId: randomUUID() }, { amount: '1.50' }]) {
      const rejected = await request('/v1/pos/payments', { token, method: 'POST', key: randomUUID(), body: { amount: '1000', rail: 'MOBILE_MONEY', provider: 'M-Pesa', payerPhone: '0700000001', ...extra } });
      expect(rejected.response.status).toBe(400);
    }
    const payment = await request('/v1/pos/payments', { token, method: 'POST', key: randomUUID(), body: { amount: '2500', rail: 'BANK', provider: 'CRDB Bank' } });
    expect(payment.response.status).toBe(201);
    expect(payment.response.headers.get('cache-control')).toBe('no-store');
    expect(payment.body).toMatchObject({ amount: '2500.00', rail: 'BANK', provider: 'CRDB Bank', status: 'CREATED' });
    const paid = await request(`/v1/pos/payments/${payment.body.id}/simulate`, { token, method: 'POST', body: { outcome: 'APPROVE' } });
    expect(paid.body).toMatchObject({ status: 'SUCCEEDED', transactionReference: expect.any(String), completedAt: expect.any(String) });
    expect((await request(`/v1/pos/payments/${payment.body.id}`, { token })).body.transactionId).toBe(paid.body.transactionId);
    expect((await request('/v1/pos/payments', { token })).body.summary).toMatchObject({ merchantTotal: '2500.00', pendingCount: 0 });
    expect((await request('/v1/pos/lock', { token, method: 'POST' })).response.status).toBe(204);
    expect((await request('/v1/pos/me', { token })).response.status).toBe(401);
  });
});
