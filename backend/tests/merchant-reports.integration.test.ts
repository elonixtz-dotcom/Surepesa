import { randomUUID } from 'node:crypto';
import type { Server } from 'node:http';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { createApp } from '../src/app';
import { businessDayLabel, businessDayRange } from '../src/lib/business-day';
import { merchantOverview } from '../src/routes/merchant.routes';
import { loadPaymentSourceReport } from '../src/modules/gateway/payment-source-report.service';
import { createDevice, createIntent, createOutlet, loadBusinessActivity, loadBusinessReconciliation, payIntentWithMobileMoney, payIntentWithWallet, presentIntent } from '../src/modules/gateway/gateway.service';
import { authenticateTerminal, createTerminalPayment, issueTerminalPairing, lookupTerminalBill, pairTerminal, simulateTerminalPayment } from '../src/modules/pos/pos.service';
import { deposit, payMerchant, refundPayment, reverseTransaction, SYSTEM } from '../src/services/payment.service';
import { getOrCreateBusinessWallet, getSystemWallet, systemWalletCode } from '../src/services/wallet.service';
import { postLedgerLines } from '../src/services/ledger.service';
import { loadReceipt } from '../src/services/receipt.service';
import { setPin } from '../src/services/pin.service';

// Only the identity boundary is mocked. Roles, tenant scope, payments, report queries and
// immutable ledger postings are real, on the isolated test database selected by the runner.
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
const minor = (major: number) => BigInt(major) * 100n;
const PIN = '246810';
let server: Server;
let base: string;

async function user() {
  return prisma.user.create({ data: { email: `report-test-${randomUUID()}@example.invalid`, status: 'ACTIVE', kycStatus: 'APPROVED', kycTier: 'TIER_2' } });
}
async function fixture() {
  const owner = await user();
  const business = await prisma.business.create({ data: {
    ownerId: owner.id, merchantCode: `SPR${randomUUID().slice(0, 8)}`,
    legalName: 'Report fixture Ltd', tradingName: 'Report fixture', category: 'RETAIL', region: 'Dar es Salaam',
    phoneNumber: '+255712345678', tin: `test-${randomUUID()}`, kycStatus: 'APPROVED',
  } });
  const outlet = await createOutlet(business.id, { name: 'Counter' });
  const device = await createDevice(business.id, { outletId: outlet.id, kind: 'TERMINAL', label: 'Report terminal' });
  const code = await issueTerminalPairing(business.id, device.id, owner.id);
  const paired = await pairTerminal(code.code, PIN);
  const context = await authenticateTerminal(`Bearer ${paired.sessionToken}`);
  return { owner, business, outlet, device, context };
}
async function payer() {
  const person = await user();
  await setPin(person.id, PIN);
  const method = await prisma.paymentMethod.create({ data: { userId: person.id, type: 'MOBILE_MONEY', provider: 'SIMULATED', accountNumber: '0700000001', maskedNumber: 'Test account', status: 'VERIFIED' } });
  expect((await deposit({ userId: person.id, paymentMethodId: method.id, amount: minor(100_000), idempotencyKey: randomUUID() })).status).toBe('SUCCESS');
  return person;
}
async function json(path: string, userId: string) {
  const response = await fetch(base + path, { headers: { 'x-test-user': userId } });
  return { status: response.status, body: await response.json() as any };
}
async function csv(path: string, userId: string) {
  const response = await fetch(base + path, { headers: { 'x-test-user': userId } });
  return { status: response.status, body: await response.text() };
}
async function datePosting(transactionId: string, date: Date) {
  await prisma.ledgerEntry.updateMany({ where: { transactionId }, data: { createdAt: date } });
}
const reportPath = (businessId: string, query = '') => `/v1/business/${businessId}/reports/payment-sources${query}`;

describe.skipIf(!hasDb)('merchant source reports from actual ledger postings (database)', () => {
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

  it('completes required setup without a first payment and never inherits personal payout accounts', async () => {
    const f = await fixture();
    await prisma.paymentMethod.createMany({ data: [
      { userId: f.owner.id, type: 'MOBILE_MONEY', provider: 'MPESA_TZ', accountNumber: '+255712345678', maskedNumber: 'Masked', status: 'VERIFIED' },
      { userId: f.owner.id, type: 'BANK_ACCOUNT', provider: 'NBC', accountNumber: 'test-account', maskedNumber: 'Masked', status: 'PENDING_VERIFICATION' },
    ] });
    await createIntent({ businessId: f.business.id, amount: minor(50_000), channel: 'DASHBOARD' });
    const result = await json(`/v1/merchant/overview?businessId=${f.business.id}`, f.owner.id);
    expect(result.status).toBe(200);
    expect(result.body.onboarding).toMatchObject({ done: 2, total: 2 });
    expect(result.body.onboarding.steps.find((step: any) => step.key === 'payout')).toMatchObject({ done: false, required: false, available: false });
    expect(result.body.onboarding.steps.find((step: any) => step.key === 'first_payment')).toMatchObject({ done: false, required: false, available: true });
    expect(result.body.stats).toMatchObject({ payments30d: 0, volume30d: { value: '0.00' } });
    expect(await prisma.paymentMethod.count({ where: { userId: f.owner.id } })).toBe(2);
  });

  it('shows recorded test brands consistently while excluding unpaid/declined requests and unknown networks', async () => {
    const f = await fixture();
    const settled: { id: string; transactionId: string }[] = [];
    for (const input of [
      { amount: '5000', rail: 'MOBILE_MONEY' as const, provider: 'M-Pesa', payerPhone: '0700000001' },
      { amount: '7000', rail: 'CARD' as const, provider: 'Visa' },
      { amount: '3000', rail: 'BANK' as const, provider: 'CRDB Bank' },
      { amount: '4000', rail: 'QR' as const },
    ]) {
      const payment = await createTerminalPayment(f.context, input, randomUUID());
      const approved = await simulateTerminalPayment(f.context, payment.id, 'APPROVE');
      settled.push({ id: approved.id, transactionId: approved.transactionId! });
    }
    await createTerminalPayment(f.context, { amount: '80000', rail: 'MOBILE_MONEY', provider: 'Airtel Money', payerPhone: '0700000002' }, randomUUID());
    const declined = await createTerminalPayment(f.context, { amount: '90000', rail: 'CARD', provider: 'Mastercard' }, randomUUID());
    await simulateTerminalPayment(f.context, declined.id, 'DECLINE');
    const spoofed = await createIntent({ businessId: f.business.id, amount: minor(2000), channel: 'API', metadata: { kind: 'POS_TERMINAL_SANDBOX', rail: 'BANK', provider: 'NBC' } });
    const presented = await presentIntent(spoofed);
    expect(presented.checkoutUrl).toBeTruthy();
    expect(presented.paymentSource).toMatchObject({ method: 'UNKNOWN', brandCode: null, channel: 'API', execution: 'UNKNOWN' });
    await expect(payIntentWithMobileMoney(spoofed.checkoutToken, '0700000001')).rejects.toMatchObject({ code: 'TERMINAL_SIMULATION_ONLY', status: 409 });
    expect(await prisma.paymentAttempt.count({ where: { intentId: spoofed.id } })).toBe(0);
    const hosted = await createIntent({ businessId: f.business.id, amount: minor(2000), channel: 'API' });
    await payIntentWithMobileMoney(hosted.checkoutToken, '0700000001');

    const result = await json(reportPath(f.business.id), f.owner.id);
    expect(result.status).toBe(200);
    expect(result.body).toMatchObject({ mode: 'SIMULATED_LEDGER', bankStatementConnected: false, walletBalance: '21000.00', summary: { settledCount: 5, gross: '21000.00', refunds: '0.00', reversals: '0.00', net: '21000.00' } });
    expect(result.body.sources.map((group: any) => group.source.brandCode).filter(Boolean).sort()).toEqual(['CRDB', 'MPESA_TZ', 'VISA']);
    expect(result.body.sources.find((group: any) => group.source.method === 'MOBILE_MONEY' && !group.source.brandCode)).toMatchObject({ source: { execution: 'SIMULATED', processor: 'SIMULATED' }, gross: '2000.00', settledCount: 1 });
    const card = await loadReceipt(settled[1]!.transactionId, f.owner.id);
    expect(card.paymentSource).toMatchObject({ method: 'CARD', brandCode: 'VISA', execution: 'SIMULATED', processor: 'SIMULATED' });
    expect((await json(`/v1/business/${f.business.id}/payment-intents/${settled[1]!.id}`, f.owner.id)).body.paymentSource).toEqual(card.paymentSource);
    const day = businessDayLabel(new Date());
    const activity = await loadBusinessActivity({ businessId: f.business.id, role: 'OWNER', outletId: null, ...businessDayRange(day)!, limit: 100 });
    expect(activity.items.find(item => item.id === settled[1]!.id)?.paymentSource).toEqual(card.paymentSource);
    const reconciliation = await loadBusinessReconciliation({ businessId: f.business.id, ...businessDayRange(day)! });
    expect(reconciliation.items.find(item => item.id === settled[1]!.transactionId)?.paymentSource).toEqual(card.paymentSource);
    const overview = await merchantOverview(f.owner.id, f.business.id);
    expect(overview.stats).toMatchObject({ payments30d: 5, volume30d: { value: '21000.00' } });
    expect(overview.onboarding.steps.find(step => step.key === 'first_payment')?.done).toBe(true);
  });

  it('uses each posting day, groups wallet entry paths together and preserves refund/reversal arithmetic in CSV', async () => {
    const f = await fixture(), customer = await payer();
    const qr = await prisma.qrCode.create({ data: { businessId: f.business.id, type: 'STATIC', token: randomUUID() } });
    const first = await payMerchant({ payerUserId: customer.id, businessId: f.business.id, amount: minor(10_000), qrCodeId: qr.id, idempotencyKey: randomUUID() });
    const link = await createIntent({ businessId: f.business.id, amount: minor(6000), channel: 'PAYMENT_LINK' });
    const second = await payIntentWithWallet(customer.id, link.checkoutToken, PIN);
    const refund = await refundPayment({ transactionId: first.id, amount: minor(2500), reason: 'Report fixture refund', actor: SYSTEM });
    const reversal = await reverseTransaction(second.transactionId!, { actor: SYSTEM, reason: 'Report fixture reversal' });
    const refundReversal = await reverseTransaction(refund.id, { actor: SYSTEM, reason: 'Report fixture refund reversal' });
    const a = businessDayRange('2026-06-01')!, b = businessDayRange('2026-06-02')!, c = businessDayRange('2026-06-03')!;
    await prisma.transaction.update({ where: { id: first.id }, data: { createdAt: new Date('2026-05-01T00:00:00Z') } });
    await datePosting(first.id, a.dayStart);
    await datePosting(second.transactionId!, new Date(a.dayEnd.getTime() - 1));
    await datePosting(refund.id, b.dayStart);
    await datePosting(reversal.id, new Date(b.dayEnd.getTime() - 1));
    await datePosting(refundReversal.id, c.dayStart);

    const report = await loadPaymentSourceReport({ businessId: f.business.id, from: '2026-06-01', to: '2026-06-03' });
    expect(report.summary).toEqual({ settledCount: 2, gross: '16000.00', refundCount: 1, refunds: '2500.00', reversalCount: 2, reversals: '3500.00', net: '10000.00' });
    expect(report.walletBalance).toBe('10000.00');
    expect(report.sources).toHaveLength(1);
    expect(report.sources[0]).toMatchObject({ source: { method: 'WALLET', execution: 'INTERNAL_WALLET' }, channels: ['DIRECT', 'PAYMENT_LINK'], entryMethods: ['QR'], settledCount: 2, gross: '16000.00', net: '10000.00' });
    expect(report.days).toEqual([
      { day: '2026-06-01', settledCount: 2, gross: '16000.00', refundCount: 0, refunds: '0.00', reversalCount: 0, reversals: '0.00', net: '16000.00' },
      { day: '2026-06-02', settledCount: 0, gross: '0.00', refundCount: 1, refunds: '2500.00', reversalCount: 1, reversals: '6000.00', net: '-8500.00' },
      { day: '2026-06-03', settledCount: 0, gross: '0.00', refundCount: 0, refunds: '0.00', reversalCount: 1, reversals: '-2500.00', net: '2500.00' },
    ]);
    expect((await loadPaymentSourceReport({ businessId: f.business.id, from: '2026-06-02', to: '2026-06-02' })).summary).toMatchObject({ settledCount: 0, gross: '0.00', net: '-8500.00' });

    const exported = await csv(`/v1/business/${f.business.id}/reports/transactions.csv?basis=posted&from=2026-06-01&to=2026-06-03`, f.owner.id);
    expect(exported.status).toBe(200);
    const lines = exported.body.trim().split('\r\n');
    expect(lines).toHaveLength(6);
    expect(lines[0]).toContain('posted_at_utc,wallet_posting_amount,payment_method');
    const cells = lines.slice(1).map(line => line.slice(1, -1).split('\",\"'));
    expect(cells.reduce((sum, row) => sum + Number(row[11]), 0)).toBe(10_000);
    expect(cells.find(row => row[1] === refund.reference)?.[11]).toBe('-2500.00');
    expect(cells.find(row => row[1] === refundReversal.reference)?.[11]).toBe('2500.00');
    expect(exported.body).not.toContain("'-2500.00");
    expect(exported.body).toContain(first.reference);
    const legacy = await csv(`/v1/business/${f.business.id}/reports/transactions.csv?from=2026-06-01&to=2026-06-04`, f.owner.id);
    expect(legacy.body).not.toContain(first.reference); // Default creation-date behavior is preserved.
  });

  it('keeps Dashboard collection periods consistent when an older request settles today', async () => {
    const f = await fixture();
    const payment = await createTerminalPayment(f.context, { amount: '8000', rail: 'CARD', provider: 'Visa' }, randomUUID());
    const paid = await simulateTerminalPayment(f.context, payment.id, 'APPROVE');
    await prisma.transaction.update({ where: { id: paid.transactionId! }, data: { createdAt: new Date(Date.now() - 90 * 86_400_000) } });
    const overview = await merchantOverview(f.owner.id, f.business.id);
    const report = await loadPaymentSourceReport({ businessId: f.business.id });
    expect(overview.stats.volume30d.value).toBe(report.summary.gross);
    expect(overview.stats.payments30d).toBe(report.summary.settledCount);
    expect(overview.stats.volumePrev30d.value).toBe('0.00');
    expect(overview.daily.find(day => day.day === businessDayLabel(new Date()))).toMatchObject({ count: 1, volume: { value: '8000.00' } });
    expect(overview.stats.successRate30d).toBeNull(); // Creation-date attempt cohort remains separate.
  });

  it('excludes both POS bill collections and legacy direct biller payments from merchant sales', async () => {
    const f = await fixture();
    const inquiry = await lookupTerminalBill(f.context, '12345678123', 'LUKU');
    const payment = await createTerminalPayment(f.context, { amount: '5000', rail: 'QR', billInquiryId: inquiry.id }, randomUUID());
    const paid = await simulateTerminalPayment(f.context, payment.id, 'APPROVE');
    const customer = await payer();
    const directBill = await payMerchant({ payerUserId: customer.id, businessId: inquiry.biller.businessId, amount: minor(8000), idempotencyKey: randomUUID() });
    expect((await loadReceipt(directBill.id, customer.id)).billPayment).toBe(true);
    await datePosting(paid.transactionId!, businessDayRange('2026-07-01')!.dayStart);
    await datePosting(directBill.id, businessDayRange('2026-07-01')!.dayStart);
    for (const businessId of [f.business.id, inquiry.biller.businessId]) {
      const report = await loadPaymentSourceReport({ businessId, from: '2026-07-01', to: '2026-07-01' });
      expect(report.summary).toMatchObject({ settledCount: 0, gross: '0.00', net: '0.00' });
      expect(report.sources).toHaveLength(0);
    }
    expect((await merchantOverview(f.owner.id, f.business.id)).onboarding.steps.find(step => step.key === 'first_payment')?.done).toBe(false);
  });

  it('enforces finance roles, business scope and valid bounded report periods on HTTP routes', async () => {
    const f = await fixture(), other = await fixture();
    for (const role of ['FINANCE', 'CASHIER', 'DEVELOPER'] as const) {
      const member = await user();
      await prisma.merchantMember.create({ data: { businessId: f.business.id, userId: member.id, role, outletId: role === 'CASHIER' ? f.outlet.id : null } });
      expect((await json(reportPath(f.business.id), member.id)).status).toBe(role === 'FINANCE' ? 200 : 403);
      expect((await csv(`/v1/business/${f.business.id}/reports/transactions.csv?basis=posted`, member.id)).status).toBe(role === 'FINANCE' ? 200 : 403);
    }
    expect((await json(reportPath(f.business.id), other.owner.id)).status).toBe(404);
    expect((await csv(`/v1/business/${f.business.id}/reports/transactions.csv?basis=posted`, other.owner.id)).status).toBe(404);
    const invalid = await json(reportPath(f.business.id, '?from=2026-02-30&to=2026-03-01'), f.owner.id);
    expect(invalid).toMatchObject({ status: 400, body: { error: { code: 'INVALID_REPORT_RANGE' } } });
    expect((await json(reportPath(f.business.id, '?from=2026-01-01&to=2027-01-02'), f.owner.id)).status).toBe(400);
  });

  it('does not truncate financial totals at activity or reconciliation display limits', async () => {
    const f = await fixture();
    const destination = await getOrCreateBusinessWallet(prisma, f.business.id);
    const float = await getSystemWallet(prisma, systemWalletCode.float('TZS'));
    // One atomic fixture of 501 genuinely balanced, posted receipts; never a cached-total stub.
    await prisma.$transaction(async tx => {
      const transactions = await tx.transaction.createManyAndReturn({ data: Array.from({ length: 501 }, () => ({
        reference: `SPX-${randomUUID()}`, type: 'MERCHANT_COLLECTION', status: 'SUCCESS',
        sourceWalletId: float.id, destinationWalletId: destination.id, currencyCode: 'TZS', amount: minor(1), fee: 0n, providerName: 'SIMULATED',
      })), select: { id: true } });
      for (const transaction of transactions) await postLedgerLines(tx, transaction.id, [
        { walletId: float.id, amount: -minor(1), entryType: 'PRINCIPAL' },
        { walletId: destination.id, amount: minor(1), entryType: 'PRINCIPAL' },
      ]);
    }, { maxWait: 10_000, timeout: 60_000 });
    const report = await loadPaymentSourceReport({ businessId: f.business.id });
    expect(report.summary).toMatchObject({ settledCount: 501, gross: '501.00', net: '501.00' });
    expect(report.sources.reduce((count, group) => count + group.settledCount, 0)).toBe(501);
    expect(report.walletBalance).toBe('501.00');
  }, 60_000);
});
