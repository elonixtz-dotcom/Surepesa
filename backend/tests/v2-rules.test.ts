import { describe, expect, it } from 'vitest';
import {
  callPolicyFor,
  canTransition,
  pushBillExpiry,
  PUSH_BILL_OPEN_STATES,
} from '../src/modules/pushbill/pushbill.state-machine';
import { approvalsRequired, milestoneReached, periodsElapsed } from '../src/modules/circles/circles-funding.service';
import { SimulatedBiller } from '../src/providers/simulated-biller';
import { billFingerprint, resolveBillAmount } from '../src/modules/bills/bills.service';
import { decryptSecret, encryptSecret, safeEqualHex, sha256Hex, signWebhook, verifyWebhookSignature } from '../src/lib/secrets';
import { assertWebhookUrl } from '../src/modules/gateway/gateway.service';

const TZS = (n: number) => BigInt(n) * 100n;

describe('PushBill V2 rules', () => {
  it('lets a payer review without a call, and either party ask for one', () => {
    expect(canTransition('PAYER_NOTIFIED', 'AWAITING_PAYER_AUTH', 'PAYER')).toBe(true);
    expect(canTransition('PAYER_NOTIFIED', 'AWAITING_PAYER_AUTH', 'REQUESTER')).toBe(false);
    expect(canTransition('AWAITING_PAYER_AUTH', 'CALL_REQUESTED', 'PAYER')).toBe(true);
    expect(canTransition('AWAITING_PAYER_AUTH', 'CALL_REQUESTED', 'REQUESTER')).toBe(true);
    expect(canTransition('PAYER_NOTIFIED', 'MISMATCH', 'SYSTEM')).toBe(true);
    expect(canTransition('AWAITING_PAYER_AUTH', 'MISMATCH', 'SYSTEM')).toBe(true);
    expect(canTransition('AWAITING_PAYER_AUTH', 'MISMATCH', 'PAYER')).toBe(false);
  });

  it('open states are the ones a payer can still act on', () => {
    expect(PUSH_BILL_OPEN_STATES.has('PAYER_NOTIFIED')).toBe(true);
    expect(PUSH_BILL_OPEN_STATES.has('AWAITING_PAYER_AUTH')).toBe(true);
    expect(PUSH_BILL_OPEN_STATES.has('PAID')).toBe(false);
  });

  it('requires a call only for unknown contacts at or above the threshold', () => {
    const thresholdMinor = TZS(100_000);
    expect(callPolicyFor({ knownContact: true, amount: TZS(5_000_000), thresholdMinor })).toBe('OPTIONAL');
    expect(callPolicyFor({ knownContact: false, amount: TZS(99_999), thresholdMinor })).toBe('OPTIONAL');
    expect(callPolicyFor({ knownContact: false, amount: TZS(100_000), thresholdMinor })).toBe('REQUIRED');
  });

  it('expires Live in seconds and Standard in hours, capped at 48h and the bill', () => {
    const now = new Date('2026-12-05T08:00:00Z');
    const base = { now, liveTtlSeconds: 300, standardTtlHours: 24 };
    expect(pushBillExpiry({ ...base, mode: 'LIVE' }).toISOString()).toBe('2026-12-05T08:05:00.000Z');
    expect(pushBillExpiry({ ...base, mode: 'STANDARD' }).toISOString()).toBe('2026-12-06T08:00:00.000Z');
    expect(pushBillExpiry({ ...base, mode: 'STANDARD', requestedHours: 100 }).toISOString()).toBe('2026-12-07T08:00:00.000Z');
    const billValidUntil = new Date('2026-12-05T12:00:00Z');
    expect(pushBillExpiry({ ...base, mode: 'STANDARD', billValidUntil })).toEqual(billValidUntil);
  });
});

describe('funded Circle rules', () => {
  it('counts approvals per release policy', () => {
    expect(approvalsRequired('INDIVIDUAL_ALLOCATION', 5, 0)).toBe(0);
    expect(approvalsRequired('JOINT_APPROVAL', 5, 2)).toBe(2);
    // Strict majority, the requester's own vote included: 3 of 4, 2 of 3, 3 of 5.
    expect(approvalsRequired('MAJORITY_APPROVAL', 4, 0)).toBe(2);
    expect(approvalsRequired('MAJORITY_APPROVAL', 3, 0)).toBe(1);
    expect(approvalsRequired('DIRECT_PAYMENT', 5, 0)).toBe(2);
    expect(approvalsRequired('MAJORITY_APPROVAL', 1, 0)).toBe(0);
  });

  it('reports the highest milestone reached', () => {
    expect(milestoneReached(0n, 1000n)).toBe(0);
    expect(milestoneReached(249n, 1000n)).toBe(0);
    expect(milestoneReached(250n, 1000n)).toBe(25);
    expect(milestoneReached(999n, 1000n)).toBe(75);
    expect(milestoneReached(1500n, 1000n)).toBe(100);
    expect(milestoneReached(10n, 0n)).toBe(0);
  });

  it('counts plan periods including the current one', () => {
    const start = new Date('2026-01-15T00:00:00Z');
    expect(periodsElapsed(null, start, new Date('2026-06-01Z'))).toBe(1);
    expect(periodsElapsed('ONCE', start, new Date('2026-06-01Z'))).toBe(1);
    expect(periodsElapsed('WEEKLY', start, new Date('2026-01-21T00:00:00Z'))).toBe(1);
    expect(periodsElapsed('WEEKLY', start, new Date('2026-01-22T00:00:00Z'))).toBe(2);
    expect(periodsElapsed('MONTHLY', start, new Date('2026-03-01T00:00:00Z'))).toBe(3);
  });
});

describe('simulated biller and bill rules', () => {
  const biller = new SimulatedBiller();

  it('rejects and expires by reference suffix', async () => {
    expect((await biller.inquire('GEPG', '991234567000')).status).toBe('REJECTED');
    expect((await biller.inquire('GEPG', '991234567999')).status).toBe('EXPIRED');
  });

  it('returns a stable fixed amount, and a variable range for LUKU', async () => {
    const a = await biller.inquire('DSTV', '1234567812');
    const b = await biller.inquire('DSTV', '1234567812');
    expect(a.status).toBe('VERIFIED');
    expect(a.amountType).toBe('FIXED');
    expect(a.amount).toBe(b.amount);
    expect(billFingerprint({ reference: '1234567812', ...a })).toBe(billFingerprint({ reference: '1234567812', ...b }));

    const luku = await biller.inquire('LUKU', '12345678901');
    expect(luku.amountType).toBe('VARIABLE');
    expect(luku.minAmount).toBe(TZS(1_000));
    expect(luku.maxAmount).toBe(TZS(1_000_000));
  });

  it('changes the amount (and fingerprint) of a 777 bill on every inquiry', async () => {
    const a = await biller.inquire('GEPG', '991234567777');
    const b = await biller.inquire('GEPG', '991234567777');
    expect(a.amount).not.toBe(b.amount);
    expect(billFingerprint({ reference: 'r', ...a })).not.toBe(billFingerprint({ reference: 'r', ...b }));
  });

  it('enforces fixed amounts and variable ranges', () => {
    const fixed = { amountType: 'FIXED' as const, amount: TZS(20_000), minAmount: null, maxAmount: null };
    expect(resolveBillAmount(fixed)).toBe(TZS(20_000));
    expect(resolveBillAmount(fixed, TZS(20_000))).toBe(TZS(20_000));
    expect(() => resolveBillAmount(fixed, TZS(10_000))).toThrow(/fixed amount/);

    const variable = { amountType: 'VARIABLE' as const, amount: null, minAmount: TZS(1_000), maxAmount: TZS(1_000_000) };
    expect(() => resolveBillAmount(variable)).toThrow(/Enter the amount/);
    expect(() => resolveBillAmount(variable, TZS(500))).toThrow(/outside/);
    expect(() => resolveBillAmount(variable, TZS(2_000_000))).toThrow(/outside/);
    expect(resolveBillAmount(variable, TZS(5_000))).toBe(TZS(5_000));
  });
});

describe('secrets and webhook signatures', () => {
  it('round-trips encrypted secrets and detects tampering', () => {
    const sealed = encryptSecret('whsec_example');
    expect(sealed).not.toContain('whsec_example');
    expect(decryptSecret(sealed)).toBe('whsec_example');
    const [iv, tag, body] = sealed.split('.');
    const flipped = body!.startsWith('A') ? `B${body!.slice(1)}` : `A${body!.slice(1)}`;
    expect(() => decryptSecret([iv, tag, flipped].join('.'))).toThrow();
  });

  it('compares hex digests safely', () => {
    expect(safeEqualHex(sha256Hex('a'), sha256Hex('a'))).toBe(true);
    expect(safeEqualHex(sha256Hex('a'), sha256Hex('b'))).toBe(false);
    expect(safeEqualHex(sha256Hex('a'), 'abcd')).toBe(false);
  });

  it('verifies signatures, and rejects wrong secrets, edited bodies and stale timestamps', () => {
    const body = '{"id":"evt_1","type":"payment_intent.succeeded"}';
    const t = 1_800_000_000;
    const header = signWebhook('whsec_one', t, body);
    expect(header).toMatch(/^t=1800000000,v1=[0-9a-f]{64}$/);
    expect(verifyWebhookSignature('whsec_one', header, body, 300, t + 10)).toBe(true);
    expect(verifyWebhookSignature('whsec_two', header, body, 300, t + 10)).toBe(false);
    expect(verifyWebhookSignature('whsec_one', header, body.replace('1', '2'), 300, t + 10)).toBe(false);
    expect(verifyWebhookSignature('whsec_one', header, body, 300, t + 301)).toBe(false);
    expect(verifyWebhookSignature('whsec_one', 'garbage', body, 300, t)).toBe(false);
  });
});

describe('webhook URL rules', () => {
  it('accepts public HTTPS and rejects HTTP and private hosts', () => {
    expect(assertWebhookUrl('https://merchant.example.com/hooks').hostname).toBe('merchant.example.com');
    expect(() => assertWebhookUrl('http://merchant.example.com/hooks')).toThrow(/HTTPS/);
    expect(() => assertWebhookUrl('https://10.0.0.5/hooks')).toThrow(/publicly/);
    expect(() => assertWebhookUrl('https://192.168.1.10/hooks')).toThrow(/publicly/);
    expect(() => assertWebhookUrl('https://172.20.0.1/hooks')).toThrow(/publicly/);
    expect(() => assertWebhookUrl('https://169.254.169.254/latest')).toThrow(/publicly/);
    expect(() => assertWebhookUrl('not a url')).toThrow(/valid URL/);
  });

  it('allows localhost for local development only', () => {
    // NODE_ENV is not production under vitest.
    expect(assertWebhookUrl('http://localhost:3000/hooks').port).toBe('3000');
  });
});
