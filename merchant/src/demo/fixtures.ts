import type { CollectionTotals, MerchantOverview, MerchantPaymentSources, Money, PaymentRequest, PaymentSource, Receipt } from '../lib/types';
import real from './overview.json';

/**
 * Demo data for `npm run demo` (no sign-in, no API). `overview.json` is the real API payload
 * for the demo merchant (backend: `npx tsx scripts/merchant-overview.ts SPM100001 <file>`);
 * the variants below are synthetic and exist only to show every state of the dashboard.
 *
 *   ?demo=busy   a few weeks of trading
 *   ?demo=new    a merchant who has just signed up (empty states, onboarding first)
 *   (default)    the real seeded demo merchant
 */
const tzs = (major: number): Money => ({
  value: major.toFixed(2),
  formatted: `TZS ${major.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`,
});

const daysBack = (n: number) => new Date(Date.now() - n * 86_400_000);

function variant(): string | null {
  return new URLSearchParams(window.location.search).get('demo');
}

function busy(base: MerchantOverview): MerchantOverview {
  const pattern = [3, 5, 4, 7, 6, 9, 2, 4, 8, 6, 10, 7, 11, 9];
  const daily = pattern.map((count, i) => ({
    day: daysBack(13 - i).toISOString().slice(0, 10),
    count,
    volume: tzs(count * 14_250 + (i % 3) * 4_000),
  }));
  const names: [string, string, number, Receipt['status']][] = [
    ['NEEMA SHIRIMA', '+255 69* *** 007', 24_000, 'SUCCESS'],
    ['BARAKA NDEGE', '+255 69* *** 006', 8_500, 'SUCCESS'],
    ['LUNA MASSAWE', '+255 69* *** 005', 15_000, 'FAILED'],
    ['JOHN MUSHI', '+255 69* *** 002', 42_000, 'SUCCESS'],
    ['HALCA ALANE', '+255 69* *** 001', 18_000, 'SUCCESS'],
  ];
  const recent: Receipt[] = names.map(([name, account, amount, status], i) => ({
    ...base.recent[0]!,
    reference: `SPX-DEMO${String(i).padStart(6, '0')}`,
    status,
    statusText: status === 'FAILED' ? 'Failed: Insufficient funds' : 'Completed',
    amount: tzs(amount),
    total: tzs(amount),
    counterparty: { name, account },
    refunded: i === 3 ? tzs(7_000) : null,
    createdAt: new Date(Date.now() - (i * 47 + 6) * 60_000).toISOString(),
  }));
  return {
    ...base,
    business: { ...base.business, kycStatus: 'APPROVED', balance: tzs(1_284_350) },
    onboarding: {
      steps: base.onboarding.steps.map((s) => s.key === 'payout'
        ? { ...s, required: false, available: false, done: false, detail: 'Business payout linking is not available yet' }
        : { ...s, required: s.key !== 'first_payment', available: true, done: true, detail: s.key === 'first_payment' ? 'Received' : 'Complete', ...(s.key === 'verification' ? { state: 'APPROVED' as const } : {}) }),
      done: 2,
      total: 2,
    },
    stats: { volume30d: tzs(2_118_400), volumePrev30d: tzs(1_742_900), payments30d: 186, customers: 94, successRate30d: 0.968 },
    daily,
    recent,
    openPaymentRequests: 2,
  };
}

function fresh(base: MerchantOverview): MerchantOverview {
  return {
    ...base,
    business: { ...base.business, kycStatus: 'NOT_STARTED', balance: tzs(0) },
    onboarding: {
      steps: base.onboarding.steps.map((s) => ({ ...s, done: false,
        required: s.key === 'details' || s.key === 'verification', available: s.key !== 'payout',
        detail: s.key === 'payout' ? 'Business payout linking is not available yet'
          : s.key === 'first_payment' ? 'Optional: try a test payment request' : s.detail,
        ...(s.key === 'verification' ? { state: 'NOT_STARTED' as const } : {}),
      })),
      done: 0,
      total: 2,
    },
    stats: { volume30d: tzs(0), volumePrev30d: tzs(0), payments30d: 0, customers: 0, successRate30d: null },
    daily: base.daily.map((d) => ({ ...d, count: 0, volume: tzs(0) })),
    recent: [],
    openPaymentRequests: 0,
  };
}

export async function demoOverview(registration?: {
  business: MerchantOverview['businesses'][number] & { legalName: string };
  owner: MerchantOverview['owner'];
  verification: 'NOT_STARTED' | 'PENDING';
}): Promise<MerchantOverview> {
  await new Promise((r) => setTimeout(r, 350)); // feel a real round trip
  const base = real as MerchantOverview;
  if (registration) {
    const overview = fresh(base);
    const { business, owner, verification } = registration;
    return {
      ...overview,
      owner,
      business: { ...overview.business, ...business, kycStatus: verification },
      businesses: [business],
      onboarding: {
        ...overview.onboarding,
        done: 1,
        steps: overview.onboarding.steps.map((step) => step.key === 'details'
          ? { ...step, done: true, detail: 'Complete' }
          : step.key === 'verification'
          ? { ...step, state: verification, detail: verification === 'PENDING' ? 'Awaiting sample review' : 'Submit for sample review' }
          : step),
      },
    };
  }
  const v = variant();
  return v === 'busy' ? busy(base) : v === 'new' ? fresh(base) : base;
}

export async function demoPaymentRequest(merchantCode: string, amount: string): Promise<PaymentRequest> {
  await new Promise((r) => setTimeout(r, 500));
  return {
    type: 'DYNAMIC',
    merchantCode,
    qrCodeId: '00000000-0000-4000-8000-000000000000',
    amount,
    currency: 'TZS',
    expiresAt: new Date(Date.now() + 15 * 60_000).toISOString(),
    payload: `00020101021226330014TZ.CO.SUREPESA0109${merchantCode}5204599953038345405${amount}5802TZ5922Mama Ntilie Restaurant6013Dar es Salaam62240520DEMO0000000000000000063041A2B`,
  };
}

const emptyCollections = (): CollectionTotals => ({
  settledCount: 0, gross: '0.00', refundCount: 0, refunds: '0.00',
  reversalCount: 0, reversals: '0.00', net: '0.00',
});

/** Explicit demo-mode illustration. Connected reports always use the ledger API. */
export async function demoPaymentSources(businessId: string, input: { from?: string; to?: string } = {}): Promise<MerchantPaymentSources> {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Dar_es_Salaam' }).format(new Date());
  const shift = (day: string, days: number) => new Date(Date.parse(day + 'T00:00:00Z') + days * 86_400_000).toISOString().slice(0, 10);
  const to = input.to || today;
  const from = input.from || shift(to, -29);
  const validDay = (day: string) => /^\d{4}-\d{2}-\d{2}$/.test(day) && !Number.isNaN(Date.parse(day + 'T00:00:00Z')) && shift(day, 0) === day;
  if (!validDay(from) || !validDay(to) || from > to || (Date.parse(to) - Date.parse(from)) / 86_400_000 >= 366) {
    throw new Error('Choose a valid date range of up to 366 days.');
  }
  const days: MerchantPaymentSources['days'] = [];
  for (let day = from; day <= to; day = shift(day, 1)) days.push({ day, ...emptyCollections() });
  const report: MerchantPaymentSources = {
    period: { from, to, timeZone: 'Africa/Dar_es_Salaam' }, currency: 'TZS',
    mode: 'SIMULATED_LEDGER', bankStatementConnected: false, walletBalance: '0.00',
    summary: emptyCollections(), sources: [], days,
  };
  if (businessId !== 'demo' || variant() !== 'busy') return report;
  const sample: [PaymentSource['method'], string, string, number, number, number][] = [
    ['MOBILE_MONEY', 'MPESA_TZ', 'M-Pesa', 70, 900000, 14000],
    ['MOBILE_MONEY', 'YAS_TZ', 'Mixx by Yas', 45, 510000, 0],
    ['MOBILE_MONEY', 'AIRTEL_TZ', 'Airtel Money', 25, 220000, 0],
    ['CARD', 'VISA', 'Visa', 26, 300000, 0],
    ['CARD', 'MASTERCARD', 'Mastercard', 10, 110000, 0],
    ['BANK', 'CRDB', 'CRDB Bank', 10, 78400, 0],
  ];
  report.walletBalance = '1284350.00';
  sample.forEach(([method, brandCode, brandName, settledCount, gross, refunds], index) => {
    const day = days.find(row => row.day === shift(today, -index));
    if (!day) return;
    const totals: CollectionTotals = { settledCount, gross: gross.toFixed(2), refundCount: refunds ? 2 : 0,
      refunds: refunds.toFixed(2), reversalCount: 0, reversals: '0.00', net: (gross - refunds).toFixed(2) };
    report.sources.push({ key: brandCode + ':SIMULATED', source: { method, brandCode, brandName, execution: 'SIMULATED', processor: 'SIMULATED' }, channels: ['POS'], entryMethods: [], ...totals });
    Object.assign(day, totals);
    report.summary.settledCount += settledCount;
    report.summary.refundCount += totals.refundCount;
    for (const field of ['gross', 'refunds', 'net'] as const) report.summary[field] = (Number(report.summary[field]) + Number(totals[field])).toFixed(2);
  });
  return report;
}
