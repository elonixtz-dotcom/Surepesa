import { Prisma } from '@prisma/client';
import { businessDayLabel, businessDayRange } from '../../lib/business-day';
import { AppError } from '../../lib/errors';
import { fromMinorUnits } from '../../lib/money';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { minorUnitsOf } from '../../services/receipt.service';
import { isBillTransaction, PaymentSource, paymentSourceForTransaction, paymentSourceTransactionSelect } from '../../services/payment-source.service';

const DAY_MS = 86_400_000;

/** Inclusive civil dates, translated to one half-open UTC interval. */
export function paymentSourcePeriod(input: { from?: string; to?: string }, now = new Date()) {
  const to = input.to ?? businessDayLabel(now);
  const end = businessDayRange(to);
  if (!end) throw new AppError('INVALID_REPORT_RANGE', 'Enter valid report dates in YYYY-MM-DD format', 400);
  const from = input.from ?? businessDayLabel(new Date(end.dayStart.getTime() - 29 * DAY_MS));
  const start = businessDayRange(from);
  if (!start) throw new AppError('INVALID_REPORT_RANGE', 'Enter valid report dates in YYYY-MM-DD format', 400);
  const days = (end.dayEnd.getTime() - start.dayStart.getTime()) / DAY_MS;
  if (days < 1 || days > 366) throw new AppError('INVALID_REPORT_RANGE', 'Choose a report period from 1 to 366 days, with the start before the end', 400);
  return { from, to, dayStart: start.dayStart, dayEnd: end.dayEnd, days };
}

export interface CollectionTotals {
  settledCount: number;
  gross: string;
  refundCount: number;
  refunds: string;
  reversalCount: number;
  reversals: string;
  net: string;
}

interface Totals {
  gross: bigint;
  refunds: bigint;
  reversals: bigint;
  settled: Set<string>;
  refunded: Set<string>;
  reversed: Set<string>;
}
const emptyTotals = (): Totals => ({ gross: 0n, refunds: 0n, reversals: 0n, settled: new Set(), refunded: new Set(), reversed: new Set() });
type Kind = 'receipt' | 'refund' | 'reversal';

function add(totals: Totals, kind: Kind, transactionId: string, signedAmount: bigint) {
  if (kind === 'receipt') {
    totals.gross += signedAmount;
    totals.settled.add(transactionId);
  } else if (kind === 'refund') {
    totals.refunds -= signedAmount;
    totals.refunded.add(transactionId);
  } else {
    // Normally a debit; a reversal of a refund is a credit and restores net collections.
    totals.reversals -= signedAmount;
    totals.reversed.add(transactionId);
  }
}

function presentTotals(totals: Totals, units: number): CollectionTotals {
  return {
    settledCount: totals.settled.size,
    gross: fromMinorUnits(totals.gross, units),
    refundCount: totals.refunded.size,
    refunds: fromMinorUnits(totals.refunds, units),
    reversalCount: totals.reversed.size,
    reversals: fromMinorUnits(totals.reversals, units),
    net: fromMinorUnits(totals.gross - totals.refunds - totals.reversals, units),
  };
}

const saleSelect = {
  ...paymentSourceTransactionSelect,
  destinationWalletId: true,
  destinationWallet: { select: { business: { select: { category: true } } } },
  billPayment: { select: { id: true } },
} satisfies Prisma.TransactionSelect;
const postingTransactionSelect = {
  ...saleSelect,
  createdAt: true, status: true, amount: true, fee: true, currencyCode: true,
  description: true, providerReference: true,
  refunds: { select: saleSelect },
  reverses: { select: { ...saleSelect, refunds: { select: saleSelect } } },
} satisfies Prisma.TransactionSelect;
const postingSelect = {
  transactionId: true, amount: true, entryType: true, createdAt: true,
  transaction: { select: postingTransactionSelect },
} satisfies Prisma.LedgerEntrySelect;
type Posting = Prisma.LedgerEntryGetPayload<{ select: typeof postingSelect }>;

type Sale = Prisma.TransactionGetPayload<{ select: typeof saleSelect }>;
function merchantSale(transaction: Sale | null | undefined, walletId: string): transaction is Sale {
  return Boolean(transaction && transaction.destinationWalletId === walletId
    && ['MERCHANT_PAYMENT', 'MERCHANT_COLLECTION'].includes(transaction.type)
    && !isBillTransaction(transaction));
}

/** Optional onboarding milestone: an actual historical receipt, never an unpaid request. */
export async function hasPostedMerchantReceipt(walletId: string): Promise<boolean> {
  let cursor: string | undefined;
  for (;;) {
    const candidates = await prisma.transaction.findMany({
      where: {
        destinationWalletId: walletId,
        type: { in: ['MERCHANT_PAYMENT', 'MERCHANT_COLLECTION'] },
        ledgerEntries: { some: { walletId, entryType: 'PRINCIPAL', amount: { gt: 0n } } },
      },
      select: { id: true, type: true, metadata: true, billPayment: { select: { id: true } }, destinationWallet: { select: { business: { select: { category: true } } } } },
      orderBy: { id: 'asc' },
      take: 100,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
    });
    if (candidates.some(transaction => !isBillTransaction(transaction))) return true;
    if (candidates.length < 100) return false;
    cursor = candidates[candidates.length - 1]!.id;
  }
}

function collectionPosting(entry: Posting, walletId: string): { entry: Posting; kind: Kind; original: Sale } | null {
  const transaction = entry.transaction;
  const kind: Kind = transaction.type === 'REFUND' ? 'refund' : transaction.type === 'REVERSAL' ? 'reversal' : 'receipt';
  const original = kind === 'refund' ? transaction.refunds
    : kind === 'reversal' ? transaction.reverses?.type === 'REFUND' ? transaction.reverses.refunds : transaction.reverses
    : transaction;
  if (!merchantSale(original, walletId)) return null;
  if (kind === 'receipt' && (entry.entryType !== 'PRINCIPAL' || entry.amount <= 0n)) return null;
  if (kind === 'refund' && (entry.entryType !== 'PRINCIPAL' || entry.amount >= 0n)) return null;
  if (kind === 'reversal' && entry.entryType !== 'REVERSAL') return null;
  return { entry, kind, original };
}

async function readCollectionPostings(businessId: string, period: ReturnType<typeof paymentSourcePeriod>) {
  const { wallet, entries } = await prisma.$transaction(async tx => {
    const wallet = await tx.wallet.findUnique({ where: { businessId_currencyCode: { businessId, currencyCode: 'TZS' } }, select: { id: true, balance: true } });
    const entries = wallet ? await tx.ledgerEntry.findMany({
      where: {
        walletId: wallet.id,
        currencyCode: 'TZS',
        createdAt: { gte: period.dayStart, lt: period.dayEnd },
        transaction: { type: { in: ['MERCHANT_PAYMENT', 'MERCHANT_COLLECTION', 'REFUND', 'REVERSAL'] } },
      },
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
      select: postingSelect,
    }) : [];
    return { wallet, entries };
  }, { ...TX_OPTIONS, isolationLevel: 'RepeatableRead' });
  const postings = entries.flatMap(entry => {
    const selected = wallet ? collectionPosting(entry, wallet.id) : null;
    return selected ? [selected] : [];
  });
  return { wallet, postings };
}

/**
 * Finance view of immutable collection postings, not a bank settlement report. Unposted
 * requests never appear. Later reversals retain the original day's receipt and affect only
 * their own posting day. There is intentionally no transaction display limit on these totals.
 * The caller must have resolved the user's viewFinance permission for this business.
 */
export async function loadPaymentSourceReport(input: { businessId: string; from?: string; to?: string }) {
  const period = paymentSourcePeriod(input);
  const units = await minorUnitsOf('TZS');
  const { wallet, postings } = await readCollectionPostings(input.businessId, period);

  const summary = emptyTotals();
  const days = new Map(Array.from({ length: period.days }, (_, index) => [
    businessDayLabel(new Date(period.dayStart.getTime() + index * DAY_MS)), emptyTotals(),
  ]));
  const sources = new Map<string, {
    source: Omit<PaymentSource, 'channel' | 'entryMethod'>;
    channels: Set<PaymentSource['channel']>;
    entryMethods: Set<NonNullable<PaymentSource['entryMethod']>>;
    totals: Totals;
  }>();

  for (const { entry, kind, original } of postings) {
    const { channel, entryMethod, ...source } = paymentSourceForTransaction(original);
    const key = JSON.stringify([source.method, source.brandCode, source.execution, source.processor]);
    let group = sources.get(key);
    if (!group) {
      group = { source, channels: new Set(), entryMethods: new Set(), totals: emptyTotals() };
      sources.set(key, group);
    }
    group.channels.add(channel);
    if (entryMethod) group.entryMethods.add(entryMethod);
    add(group.totals, kind, entry.transactionId, entry.amount);
    add(summary, kind, entry.transactionId, entry.amount);
    add(days.get(businessDayLabel(entry.createdAt))!, kind, entry.transactionId, entry.amount);
  }

  return {
    period: { from: period.from, to: period.to, timeZone: 'Africa/Dar_es_Salaam' as const },
    currency: 'TZS' as const,
    mode: 'SIMULATED_LEDGER' as const,
    bankStatementConnected: false as const,
    walletBalance: fromMinorUnits(wallet?.balance ?? 0n, units),
    summary: presentTotals(summary, units),
    sources: [...sources.entries()].sort(([a, x], [b, y]) => x.totals.gross === y.totals.gross ? a.localeCompare(b) : x.totals.gross > y.totals.gross ? -1 : 1).map(([key, group]) => ({
      key,
      source: group.source,
      channels: [...group.channels].sort(),
      entryMethods: [...group.entryMethods].sort(),
      ...presentTotals(group.totals, units),
    })),
    days: [...days.entries()].map(([day, totals]) => ({ day, ...presentTotals(totals, units) })),
  };
}

/** Same qualifying postings as the report, with an explicit signed amount for CSV totals. */
export async function loadPaymentSourcePostingExport(input: { businessId: string; from?: string; to?: string }) {
  const period = paymentSourcePeriod(input);
  const units = await minorUnitsOf('TZS');
  const { postings } = await readCollectionPostings(input.businessId, period);
  return postings.map(({ entry, original }) => ({
    createdAt: entry.transaction.createdAt,
    postedAt: entry.createdAt,
    reference: entry.transaction.reference,
    type: entry.transaction.type,
    status: entry.transaction.status,
    direction: entry.amount > 0n ? 'IN' : 'OUT',
    amount: fromMinorUnits(entry.transaction.amount, units),
    fee: fromMinorUnits(entry.transaction.fee, units),
    currency: entry.transaction.currencyCode,
    description: entry.transaction.description,
    providerReference: entry.transaction.providerReference,
    walletPostingAmount: fromMinorUnits(entry.amount, units),
    paymentSource: paymentSourceForTransaction(original),
  }));
}
