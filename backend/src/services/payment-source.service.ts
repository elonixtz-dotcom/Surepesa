import { Prisma } from '@prisma/client';

/** Funding source, initiation path and executing processor are separate facts. */
export interface PaymentSource {
  method: 'MOBILE_MONEY' | 'CARD' | 'BANK' | 'WALLET' | 'UNKNOWN';
  brandCode: string | null;
  brandName: string | null;
  channel: 'POS' | 'API' | 'DASHBOARD' | 'PAYMENT_LINK' | 'DINER' | 'DIRECT';
  entryMethod: 'QR' | 'PUSH_BILL' | null;
  execution: 'SIMULATED' | 'INTERNAL_WALLET' | 'RECORDED_PROVIDER' | 'UNKNOWN';
  processor: string | null;
}

export const paymentSourceIntentSelect = {
  id: true, channel: true, posDeviceId: true, metadata: true,
} satisfies Prisma.PaymentIntentSelect;

// Deliberately excludes payer phones, account numbers, personal profiles and device secrets.
export const paymentSourceTransactionSelect = {
  id: true, reference: true, type: true, metadata: true, providerName: true, qrCodeId: true,
  paymentMethod: { select: { type: true, provider: true } },
  sourceWallet: { select: { userId: true, card: { select: { brand: true } } } },
  paymentIntent: { select: paymentSourceIntentSelect },
  paymentAttempt: { select: { method: true, intent: { select: paymentSourceIntentSelect } } },
  pushBillSession: { select: { id: true } },
} satisfies Prisma.TransactionSelect;

/** Include form for receipt/CSV queries, whose scalar transaction fields are already loaded. */
export const paymentSourceTransactionInclude = {
  paymentIntent: { select: paymentSourceIntentSelect },
  paymentAttempt: { select: { method: true, intent: { select: paymentSourceIntentSelect } } },
  pushBillSession: { select: { id: true } },
  refunds: { select: paymentSourceTransactionSelect },
  reverses: { select: { ...paymentSourceTransactionSelect, refunds: { select: paymentSourceTransactionSelect } } },
} satisfies Prisma.TransactionInclude;

export interface SourceIntent {
  id: string;
  channel: PaymentSource['channel'];
  posDeviceId: string | null;
  metadata: unknown;
}

export interface SourceTransaction {
  id?: string;
  type: string;
  metadata?: unknown;
  providerName: string | null;
  qrCodeId?: string | null;
  paymentMethod?: { type: string; provider: string } | null;
  sourceWallet?: { userId: string | null; card?: { brand: string } | null } | null;
  paymentIntent?: SourceIntent | null;
  paymentAttempt?: { method: string; intent?: SourceIntent } | null;
  pushBillSession?: { id: string } | null;
}

export interface SourceAttempt {
  method: string;
  transaction?: SourceTransaction | null;
}

const object = (value: unknown): Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};

/** API metadata is user-supplied; a matching string alone never establishes POS provenance. */
export function terminalSourceMetadata(intent: SourceIntent): Record<string, unknown> | null {
  const metadata = object(intent.metadata);
  return intent.channel === 'POS' && intent.posDeviceId && metadata.kind === 'POS_TERMINAL_SANDBOX' ? metadata : null;
}

const BRANDS: Record<string, { method: PaymentSource['method']; code: string; name: string }> = {
  MPESA_TZ: { method: 'MOBILE_MONEY', code: 'MPESA_TZ', name: 'M-Pesa' },
  'M-Pesa': { method: 'MOBILE_MONEY', code: 'MPESA_TZ', name: 'M-Pesa' },
  AIRTEL_TZ: { method: 'MOBILE_MONEY', code: 'AIRTEL_TZ', name: 'Airtel Money' },
  'Airtel Money': { method: 'MOBILE_MONEY', code: 'AIRTEL_TZ', name: 'Airtel Money' },
  YAS_TZ: { method: 'MOBILE_MONEY', code: 'YAS_TZ', name: 'Mixx by Yas' },
  'Mixx by Yas': { method: 'MOBILE_MONEY', code: 'YAS_TZ', name: 'Mixx by Yas' },
  HALOPESA: { method: 'MOBILE_MONEY', code: 'HALOPESA', name: 'HaloPesa' },
  HaloPesa: { method: 'MOBILE_MONEY', code: 'HALOPESA', name: 'HaloPesa' },
  VISA: { method: 'CARD', code: 'VISA', name: 'Visa' },
  Visa: { method: 'CARD', code: 'VISA', name: 'Visa' },
  MASTERCARD: { method: 'CARD', code: 'MASTERCARD', name: 'Mastercard' },
  Mastercard: { method: 'CARD', code: 'MASTERCARD', name: 'Mastercard' },
  UNIONPAY: { method: 'CARD', code: 'UNIONPAY', name: 'UnionPay' },
  UnionPay: { method: 'CARD', code: 'UNIONPAY', name: 'UnionPay' },
  CRDB: { method: 'BANK', code: 'CRDB', name: 'CRDB Bank' },
  'CRDB Bank': { method: 'BANK', code: 'CRDB', name: 'CRDB Bank' },
  NMB: { method: 'BANK', code: 'NMB', name: 'NMB Bank' },
  NBC: { method: 'BANK', code: 'NBC', name: 'NBC Bank' },
};

function brand(value: unknown, method: PaymentSource['method']) {
  const known = typeof value === 'string' ? BRANDS[value] : undefined;
  return known?.method === method
    ? { brandCode: known.code, brandName: known.name }
    : { brandCode: null, brandName: null };
}

const empty = (channel: PaymentSource['channel'] = 'DIRECT'): PaymentSource => ({
  method: 'UNKNOWN', brandCode: null, brandName: null, channel, entryMethod: null, execution: 'UNKNOWN', processor: null,
});

function terminalSource(intent: SourceIntent, metadata: Record<string, unknown>): PaymentSource {
  const rail = metadata.rail;
  const method = rail === 'MOBILE_MONEY' || rail === 'CARD' || rail === 'BANK' ? rail : 'UNKNOWN';
  return {
    method,
    ...brand(metadata.provider, method),
    channel: intent.channel,
    entryMethod: rail === 'QR' || rail === 'PUSH_BILL' ? rail : null,
    execution: 'SIMULATED',
    processor: 'SIMULATED',
  };
}

/** Pure projection from server records; never guesses a network from a phone, name or QR. */
export function paymentSourceForTransaction(transaction: SourceTransaction): PaymentSource {
  const intent = transaction.paymentIntent ?? transaction.paymentAttempt?.intent;
  const source = empty(intent?.channel);
  const metadata = object(transaction.metadata);
  const terminalMetadata = intent ? terminalSourceMetadata(intent) : null;
  if (intent && terminalMetadata && transaction.providerName === 'SIMULATED'
      && transaction.paymentAttempt?.method === 'POS_SIMULATED'
      && metadata.kind === 'POS_TERMINAL_SANDBOX'
      && metadata.intentId === intent.id && metadata.deviceId === intent.posDeviceId) {
    // The transaction records the accepted choice. Do not replace it with arbitrary API metadata.
    return terminalSource(intent, metadata);
  }

  source.entryMethod = transaction.qrCodeId ? 'QR' : transaction.pushBillSession ? 'PUSH_BILL' : null;
  source.processor = transaction.providerName;
  source.execution = transaction.providerName === 'SIMULATED' ? 'SIMULATED'
    : transaction.providerName ? 'RECORDED_PROVIDER' : 'UNKNOWN';

  if (transaction.paymentAttempt?.method === 'WALLET'
      || (transaction.type === 'MERCHANT_PAYMENT' && transaction.sourceWallet?.userId)) {
    source.method = 'WALLET';
    source.execution = 'INTERNAL_WALLET';
    source.processor = null;
  } else if (transaction.paymentAttempt?.method === 'MOBILE_MONEY') {
    source.method = 'MOBILE_MONEY';
    Object.assign(source, brand(transaction.providerName, source.method));
  } else if (transaction.paymentMethod) {
    const method = transaction.paymentMethod.type;
    source.method = method === 'MOBILE_MONEY' ? 'MOBILE_MONEY' : method === 'BANK_ACCOUNT' ? 'BANK' : method === 'CARD' ? 'CARD' : 'UNKNOWN';
    Object.assign(source, brand(transaction.paymentMethod.provider, source.method));
  } else if (transaction.type === 'CARD_PURCHASE') {
    source.method = 'CARD';
    Object.assign(source, brand(transaction.sourceWallet?.card?.brand, source.method));
  }
  // A processor's name alone does not establish the payer's bank, card issuer or network.
  return source;
}

export function paymentSourceForIntent(intent: SourceIntent, attempt?: SourceAttempt | null): PaymentSource {
  if (attempt?.transaction) return paymentSourceForTransaction({
    ...attempt.transaction,
    paymentIntent: intent,
    paymentAttempt: { method: attempt.method, intent },
  });
  const terminal = terminalSourceMetadata(intent);
  if (terminal) return terminalSource(intent, terminal);
  const source = empty(intent.channel);
  if (attempt?.method === 'WALLET') {
    source.method = 'WALLET';
    source.execution = 'INTERNAL_WALLET';
  } else if (attempt?.method === 'MOBILE_MONEY') {
    source.method = 'MOBILE_MONEY';
    // The current hosted checkout is explicitly simulated. No selected network was recorded.
    source.execution = 'SIMULATED';
    source.processor = 'SIMULATED';
  }
  return source;
}

/** Refund/reversal receipts keep the original funding source, including a reversed refund. */
export function paymentSourceForRecord(transaction: SourceTransaction & {
  refunds?: SourceTransaction | null;
  reverses?: (SourceTransaction & { refunds?: SourceTransaction | null }) | null;
}): PaymentSource {
  const original = transaction.refunds
    ?? (transaction.reverses?.type === 'REFUND' ? transaction.reverses.refunds ?? transaction.reverses : transaction.reverses)
    ?? transaction;
  return paymentSourceForTransaction(original);
}

/** The transaction metadata here is written by payment services, never copied from API input. */
export function isBillTransaction(transaction: {
  type?: string;
  metadata?: unknown;
  billPayment?: { id: string } | null;
  destinationWallet?: { business: { category: string | null } | null } | null;
}): boolean {
  const metadata = object(transaction.metadata);
  return Boolean(transaction.billPayment) || metadata.kind === 'BILL_PAYMENT'
    || (metadata.kind === 'POS_TERMINAL_SANDBOX' && metadata.purpose === 'BILL')
    || (transaction.type === 'MERCHANT_PAYMENT' && transaction.destinationWallet?.business?.category === 'BILLER');
}
