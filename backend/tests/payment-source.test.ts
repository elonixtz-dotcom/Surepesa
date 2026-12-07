import { describe, expect, it } from 'vitest';
import { paymentSourcePeriod } from '../src/modules/gateway/payment-source-report.service';
import { paymentSourceForIntent, paymentSourceForTransaction, SourceIntent, SourceTransaction } from '../src/services/payment-source.service';

const intent = (rail: string, provider: string | null): SourceIntent => ({
  id: 'intent', channel: 'POS', posDeviceId: 'device',
  metadata: { kind: 'POS_TERMINAL_SANDBOX', rail, provider, purpose: 'MERCHANT' },
});
function terminalTransaction(rail: string, provider: string | null): SourceTransaction {
  const original = intent(rail, provider);
  return {
    type: 'MERCHANT_COLLECTION', providerName: 'SIMULATED', paymentIntent: original,
    paymentAttempt: { method: 'POS_SIMULATED', intent: original },
    metadata: { kind: 'POS_TERMINAL_SANDBOX', intentId: original.id, deviceId: original.posDeviceId, rail, provider, sandbox: true },
  };
}

describe('recorded payment sources', () => {
  it.each([
    ['MOBILE_MONEY', 'M-Pesa', 'MPESA_TZ'],
    ['MOBILE_MONEY', 'Airtel Money', 'AIRTEL_TZ'],
    ['MOBILE_MONEY', 'Mixx by Yas', 'YAS_TZ'],
    ['CARD', 'Visa', 'VISA'],
    ['CARD', 'Mastercard', 'MASTERCARD'],
    ['BANK', 'CRDB Bank', 'CRDB'],
  ])('preserves selected %s / %s as a test brand, separate from the processor', (method, provider, brandCode) => {
    const source = paymentSourceForTransaction(terminalTransaction(method, provider));
    expect(source).toMatchObject({ method, brandCode, brandName: provider, channel: 'POS', execution: 'SIMULATED', processor: 'SIMULATED' });
    expect(paymentSourceForIntent(intent(method, provider))).toEqual(source);
  });

  it('does not promote arbitrary API metadata or mismatched device metadata into a terminal source', () => {
    const fake = { ...intent('BANK', 'NBC'), channel: 'API' as const };
    expect(paymentSourceForIntent(fake)).toMatchObject({ method: 'UNKNOWN', brandCode: null, channel: 'API', execution: 'UNKNOWN' });
    const transaction = terminalTransaction('CARD', 'Visa');
    transaction.metadata = { kind: 'POS_TERMINAL_SANDBOX', deviceId: 'another-device', intentId: 'intent', rail: 'CARD', provider: 'Visa' };
    expect(paymentSourceForTransaction(transaction)).toMatchObject({ method: 'UNKNOWN', brandCode: null, execution: 'SIMULATED' });
  });

  it('keeps mobile checkout network, QR funding source and unspecified bank unknown', () => {
    expect(paymentSourceForTransaction({
      type: 'MERCHANT_COLLECTION', providerName: 'SIMULATED', paymentAttempt: { method: 'MOBILE_MONEY' },
      metadata: { payerPhone: '+255712345678', network: 'MPESA_TZ' },
    })).toMatchObject({ method: 'MOBILE_MONEY', brandCode: null, brandName: null, execution: 'SIMULATED' });
    expect(paymentSourceForTransaction(terminalTransaction('QR', null))).toMatchObject({ method: 'UNKNOWN', entryMethod: 'QR', brandCode: null });
    expect(paymentSourceForTransaction(terminalTransaction('PUSH_BILL', null))).toMatchObject({ method: 'UNKNOWN', entryMethod: 'PUSH_BILL', brandCode: null });
    expect(paymentSourceForTransaction(terminalTransaction('BANK', 'Other bank'))).toMatchObject({ method: 'BANK', brandCode: null, brandName: null });
  });

  it('separates QR initiation, wallet funding and a recorded processor from an assumed payer bank', () => {
    expect(paymentSourceForTransaction({ type: 'MERCHANT_PAYMENT', providerName: null, qrCodeId: 'qr', sourceWallet: { userId: 'payer' } })).toMatchObject({
      method: 'WALLET', execution: 'INTERNAL_WALLET', entryMethod: 'QR', brandCode: null, processor: null,
    });
    expect(paymentSourceForTransaction({ type: 'MERCHANT_COLLECTION', providerName: 'NBC' })).toMatchObject({
      method: 'UNKNOWN', brandCode: null, processor: 'NBC', execution: 'RECORDED_PROVIDER',
    });
  });
});

describe('Tanzania report periods', () => {
  it('uses inclusive civil days and defaults to thirty Tanzania dates', () => {
    expect(paymentSourcePeriod({ from: '2026-12-07', to: '2026-12-07' })).toMatchObject({
      dayStart: new Date('2026-12-06T21:00:00.000Z'), dayEnd: new Date('2026-12-07T21:00:00.000Z'), days: 1,
    });
    expect(paymentSourcePeriod({}, new Date('2026-12-06T22:00:00Z'))).toMatchObject({ from: '2026-11-08', to: '2026-12-07', days: 30 });
    expect(paymentSourcePeriod({ from: '2024-01-01', to: '2024-12-31' }).days).toBe(366);
  });

  it.each([
    { from: '2026-02-30', to: '2026-03-01' },
    { from: '2026-12-08', to: '2026-12-07' },
    { from: '2026-01-01', to: '2027-01-02' },
    { from: '2026-12-07T00:00:00Z', to: '2026-12-07' },
  ])('rejects invalid, inverted or excessive ranges: %j', input => {
    expect(() => paymentSourcePeriod(input)).toThrow(expect.objectContaining({ code: 'INVALID_REPORT_RANGE', status: 400 }));
  });
});
