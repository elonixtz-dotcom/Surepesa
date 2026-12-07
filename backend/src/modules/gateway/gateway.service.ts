import { isIP } from 'node:net';
import {
  Business,
  MerchantApiKey,
  MerchantRole,
  PaymentIntent,
  PaymentIntentChannel,
  PaymentLink,
  PosDeviceKind,
  Prisma,
} from '@prisma/client';
import { env } from '../../config/env';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError, PaymentRejectedError } from '../../lib/errors';
import { businessDayLabel } from '../../lib/business-day';
import { fromMinorUnits } from '../../lib/money';
import {
  newApiKeyPrefix,
  newApiKeySecret,
  newCheckoutToken,
  newPaymentIntentReference,
  newPosSerial,
} from '../../lib/reference';
import { decryptSecret, encryptSecret, safeEqualHex, sha256Hex, signWebhook, WEBHOOK_SIGNATURE_HEADER } from '../../lib/secrets';
import { DEFAULT_MCC, encodeTanqr } from '../../lib/tanqr';
import { simulatedProvider } from '../../providers';
import { PaymentProvider, ProviderResult } from '../../providers/payment-provider';
import { applyRailOutcome, openTransaction, payMerchant, SYSTEM } from '../../services/payment.service';
import { verifyPin } from '../../services/pin.service';
import { minorUnitsOf } from '../../services/receipt.service';
import { paymentSourceForIntent, paymentSourceForRecord, paymentSourceTransactionSelect, terminalSourceMetadata } from '../../services/payment-source.service';
import { getOrCreateBusinessWallet, getSystemWallet, systemWalletCode } from '../../services/wallet.service';

/**
 * Online Payment Gateway and Physical POS (MVP V2.0 §1, §7). Sandbox only.
 *
 * A PaymentIntent is what the merchant wants paid. Payers settle it on the hosted checkout:
 * signed-in SurePesa users from their wallet (PIN), external payers with mobile money and no
 * account (simulated collection rail). Intent states:
 *
 *   CREATED -> PENDING -> SUCCEEDED | FAILED        CREATED -> EXPIRED | CANCELLED
 *
 * Success comes only from a confirmed ledger posting; an unknown rail outcome keeps the intent
 * PENDING (never expired, never retried blindly). Every state change writes the merchant's
 * webhook events to an outbox in the same DB transaction.
 */

type Db = Prisma.TransactionClient | typeof prisma;

export const INTENT_TTL_MINUTES = 30;
export const POS_INTENT_TTL_MINUTES = 10;
export const API_SCOPES = ['payment_intents:read', 'payment_intents:write'] as const;
export const WEBHOOK_EVENTS = ['payment_intent.succeeded', 'payment_intent.failed', 'payment_intent.expired', 'payment_intent.cancelled'] as const;
/** Retry schedule after a failed delivery; DEAD after the last one. */
export const WEBHOOK_BACKOFF_SECONDS = [60, 300, 1800, 7200, 21600, 86400] as const;

export const checkoutUrl = (token: string) => `${env.CHECKOUT_BASE_URL.replace(/\/$/, '')}/${token}`;

// ─────────────────────── intents ───────────────────────

export interface CreateIntentInput {
  businessId: string;
  amount: bigint;
  description?: string;
  merchantReference?: string;
  channel: PaymentIntentChannel;
  outletId?: string;
  posDeviceId?: string;
  paymentLinkId?: string;
  apiKeyId?: string;
  createdByUserId?: string;
  idempotencyKey?: string;
  expiresInMinutes?: number;
  metadata?: Prisma.InputJsonValue;
}

async function activeBusiness(businessId: string): Promise<Business> {
  const business = await prisma.business.findUnique({ where: { id: businessId } });
  if (!business || !business.isActive) throw new AppError('MERCHANT_UNAVAILABLE', 'This merchant cannot accept payments', 422);
  return business;
}

export async function createIntent(input: CreateIntentInput): Promise<PaymentIntent> {
  if (input.amount <= 0n) throw new AppError('INVALID_AMOUNT', 'Amount must be greater than zero', 400);
  await activeBusiness(input.businessId);

  if (input.idempotencyKey) {
    const existing = await prisma.paymentIntent.findUnique({
      where: { businessId_idempotencyKey: { businessId: input.businessId, idempotencyKey: input.idempotencyKey } },
    });
    if (existing) {
      if (existing.amount !== input.amount) {
        throw new AppError('IDEMPOTENCY_KEY_REUSED', 'This idempotency key was already used for a different payment', 409);
      }
      return existing;
    }
  }
  if (input.outletId) {
    const outlet = await prisma.outlet.findUnique({ where: { id: input.outletId } });
    if (!outlet || outlet.businessId !== input.businessId || !outlet.isActive) throw new AppError('OUTLET_NOT_FOUND', 'Outlet not found', 404);
  }

  const ttl = input.expiresInMinutes ?? (input.channel === 'POS' ? POS_INTENT_TTL_MINUTES : INTENT_TTL_MINUTES);
  try {
    return await prisma.paymentIntent.create({
      data: {
        reference: newPaymentIntentReference(),
        businessId: input.businessId,
        outletId: input.outletId,
        posDeviceId: input.posDeviceId,
        paymentLinkId: input.paymentLinkId,
        apiKeyId: input.apiKeyId,
        createdByUserId: input.createdByUserId,
        channel: input.channel,
        amount: input.amount,
        description: input.description,
        merchantReference: input.merchantReference,
        checkoutToken: newCheckoutToken(),
        idempotencyKey: input.idempotencyKey,
        expiresAt: new Date(Date.now() + Math.min(Math.max(ttl, 1), 7 * 24 * 60) * 60_000),
        metadata: input.metadata,
      },
    });
  } catch (err) {
    if (input.idempotencyKey && err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002') {
      return prisma.paymentIntent.findUniqueOrThrow({
        where: { businessId_idempotencyKey: { businessId: input.businessId, idempotencyKey: input.idempotencyKey } },
      });
    }
    throw err;
  }
}

/** Outbox: one delivery per subscribed endpoint, written in the caller's DB transaction. */
async function enqueueEvent(db: Db, intent: PaymentIntent, type: (typeof WEBHOOK_EVENTS)[number]): Promise<void> {
  const endpoints = await db.webhookEndpoint.findMany({ where: { businessId: intent.businessId, isActive: true, events: { has: type } } });
  if (!endpoints.length) return;
  const eventId = `evt_${intent.id.replace(/-/g, '')}_${type.split('.')[1]}`;
  const metadata = intent.metadata && typeof intent.metadata === 'object' && !Array.isArray(intent.metadata) ? intent.metadata : {};
  const terminal = metadata.kind === 'POS_TERMINAL_SANDBOX';
  const payload = {
    id: eventId,
    type,
    created: Math.floor(Date.now() / 1000),
    livemode: false,
    data: {
      id: intent.id,
      reference: intent.reference,
      status: intent.status,
      amountMinor: intent.amount.toString(),
      currency: intent.currencyCode,
      merchantReference: intent.merchantReference,
      transactionId: intent.transactionId,
      channel: intent.channel,
      deviceId: intent.posDeviceId,
      purpose: terminal && metadata.purpose === 'BILL' ? 'BILL' : 'MERCHANT',
      destination: terminal ? metadata.destination : null,
      billReference: terminal ? metadata.billReference : null,
    },
  };
  await db.webhookDelivery.createMany({
    data: endpoints.map((e) => ({ endpointId: e.id, eventId, eventType: type, payload })),
    skipDuplicates: true,
  });
}

/** Guarded state change + outbox write, atomically. Returns null if someone else moved it. */
async function moveIntent(
  intentId: string,
  from: PaymentIntent['status'][],
  to: PaymentIntent['status'],
  data: Prisma.PaymentIntentUpdateManyMutationInput & { transactionId?: string } = {},
  event?: (typeof WEBHOOK_EVENTS)[number],
): Promise<PaymentIntent | null> {
  return prisma.$transaction(async (tx) => {
    const { count } = await tx.paymentIntent.updateMany({ where: { id: intentId, status: { in: from } }, data: { ...data, status: to } });
    if (count !== 1) return null;
    const intent = await tx.paymentIntent.findUniqueOrThrow({ where: { id: intentId } });
    const metadata = intent.metadata && typeof intent.metadata === 'object' && !Array.isArray(intent.metadata) ? intent.metadata : {};
    if (to === 'SUCCEEDED' && intent.transactionId && metadata.kind === 'POS_TERMINAL_SANDBOX' && typeof metadata.billInquiryId === 'string') {
      const inquiry = await tx.billInquiry.findUniqueOrThrow({ where: { id: metadata.billInquiryId } });
      await tx.billPayment.upsert({ where: { transactionId: intent.transactionId }, update: {}, create: { inquiryId: inquiry.id, billerId: inquiry.billerId, payerId: intent.createdByUserId!, reference: inquiry.reference, amount: intent.amount, transactionId: intent.transactionId } });
    }
    if (event) await enqueueEvent(tx, intent, event);
    if (to === 'SUCCEEDED' && intent.paymentLinkId) {
      await tx.paymentLink.updateMany({ where: { id: intent.paymentLinkId, singleUse: true }, data: { isActive: false } });
    }
    return intent;
  }, TX_OPTIONS);
}

/**
 * Brings an intent up to date: expires stale CREATED intents and settles PENDING ones from
 * their attempt's transaction (callbacks and the rail poller finish collections later).
 */
export async function refreshIntent(intent: PaymentIntent): Promise<PaymentIntent> {
  if (intent.status === 'CREATED' && intent.expiresAt <= new Date()) {
    return (await moveIntent(intent.id, ['CREATED'], 'EXPIRED', {}, 'payment_intent.expired')) ?? reload(intent.id);
  }
  if (intent.status !== 'PENDING') return intent;
  const attempt = await prisma.paymentAttempt.findFirst({
    where: { intentId: intent.id },
    orderBy: { createdAt: 'desc' },
    include: { transaction: true },
  });
  let txn = attempt?.transaction;
  if (!attempt || !txn) return intent;
  const metadata = intent.metadata && typeof intent.metadata === 'object' && !Array.isArray(intent.metadata) ? intent.metadata : {};
  // A durable terminal decision is safe to resume after a timeout/process restart. It never calls a live rail.
  if (txn.status === 'PROCESSING' && metadata.kind === 'POS_TERMINAL_SANDBOX' && (metadata.decision === 'APPROVE' || metadata.decision === 'DECLINE')) {
    txn = (await applyRailOutcome(txn.id, metadata.decision === 'APPROVE'
      ? { status: 'SUCCESS', providerReference: `SIM-POS-${intent.id}` }
      : { status: 'FAILED', failureCode: 'SIMULATED_DECLINE', failureReason: 'Test payment declined on terminal' }, 'terminal decision recovery')).txn;
  }
  if (txn.status === 'SUCCESS') {
    await prisma.paymentAttempt.update({ where: { id: attempt.id }, data: { status: 'SUCCEEDED' } });
    return (
      (await moveIntent(intent.id, ['PENDING'], 'SUCCEEDED', { transactionId: txn.id, succeededAt: new Date() }, 'payment_intent.succeeded')) ??
      reload(intent.id)
    );
  }
  if (txn.status === 'FAILED' || txn.status === 'CANCELLED') {
    await prisma.paymentAttempt.update({
      where: { id: attempt.id },
      data: { status: 'FAILED', failureCode: txn.failureCode, failureReason: txn.failureReason },
    });
    return (await moveIntent(intent.id, ['PENDING'], 'FAILED', {}, 'payment_intent.failed')) ?? reload(intent.id);
  }
  return intent; // still PROCESSING at the rail: stay PENDING, never guess
}

const reload = (id: string) => prisma.paymentIntent.findUniqueOrThrow({ where: { id } });

export async function loadIntentByToken(token: string) {
  const intent = await prisma.paymentIntent.findUnique({ where: { checkoutToken: token }, include: { business: true } });
  if (!intent) throw new AppError('CHECKOUT_NOT_FOUND', 'This payment page does not exist', 404);
  const fresh = await refreshIntent(intent);
  return { ...fresh, business: intent.business };
}

export async function cancelIntent(intentId: string): Promise<PaymentIntent> {
  const moved = await moveIntent(intentId, ['CREATED'], 'CANCELLED', {}, 'payment_intent.cancelled');
  if (!moved) throw new AppError('INTENT_NOT_CANCELLABLE', 'Only an unpaid payment request can be cancelled', 409);
  return moved;
}

/** Claims an intent for one payment attempt (CREATED -> PENDING); a second payer is refused. */
async function claimForPayment(intent: PaymentIntent): Promise<void> {
  if (intent.metadata && typeof intent.metadata === 'object' && !Array.isArray(intent.metadata) && intent.metadata.kind === 'POS_TERMINAL_SANDBOX') {
    throw new AppError('TERMINAL_SIMULATION_ONLY', 'This test payment must be confirmed on its paired terminal', 409);
  }
  await activeBusiness(intent.businessId);
  if (intent.status !== 'CREATED') {
    throw new PaymentRejectedError('INTENT_NOT_PAYABLE', intent.status === 'SUCCEEDED' ? 'This has already been paid' : `This payment request is ${intent.status.toLowerCase()}`);
  }
  if (intent.expiresAt <= new Date()) {
    await refreshIntent(intent);
    throw new PaymentRejectedError('INTENT_EXPIRED', 'This payment request has expired');
  }
  const { count } = await prisma.paymentIntent.updateMany({ where: { id: intent.id, status: 'CREATED' }, data: { status: 'PENDING' } });
  if (count !== 1) throw new PaymentRejectedError('INTENT_NOT_PAYABLE', 'This payment request is already being paid');
}

/** A signed-in SurePesa user pays from their wallet (PIN required). */
export async function payIntentWithWallet(userId: string, token: string, pin: string): Promise<PaymentIntent> {
  const intent = await loadIntentByToken(token);
  await verifyPin(userId, pin);
  await claimForPayment(intent);
  const attempt = await prisma.paymentAttempt.create({ data: { intentId: intent.id, method: 'WALLET', payerUserId: userId } });
  try {
    const txn = await payMerchant({
      payerUserId: userId,
      businessId: intent.businessId,
      amount: intent.amount,
      idempotencyKey: `intent:${intent.id}:${attempt.id}`,
      description: intent.description ?? `${intent.business.tradingName} ${intent.reference}`,
    });
    await prisma.paymentAttempt.update({ where: { id: attempt.id }, data: { transactionId: txn.id } });
  } catch (err) {
    // Rejected before any transaction existed (KYC, self-payment ...): close the attempt.
    const message = err instanceof Error ? err.message : 'Payment failed';
    await prisma.paymentAttempt.update({
      where: { id: attempt.id },
      data: { status: 'FAILED', failureCode: err instanceof AppError ? err.code : 'PAYMENT_FAILED', failureReason: message },
    });
    await moveIntent(intent.id, ['PENDING'], 'FAILED', {}, 'payment_intent.failed');
    throw err;
  }
  return refreshIntent(await reload(intent.id));
}

/**
 * An external payer without a SurePesa account pays with mobile money (simulated collection
 * rail). Nothing reaches the merchant until the rail confirms; PENDING / ambiguous answers
 * are finished later by callbacks or the rail poller.
 */
export async function payIntentWithMobileMoney(token: string, payerPhone: string): Promise<PaymentIntent> {
  const intent = await loadIntentByToken(token);
  if (env.SIMULATED_RAILS === 'off') {
    throw new PaymentRejectedError('SIMULATOR_DISABLED', 'Test payments are switched off on this server');
  }
  await claimForPayment(intent);
  const provider: PaymentProvider = simulatedProvider;
  const [destination, float] = await Promise.all([
    getOrCreateBusinessWallet(prisma, intent.businessId, intent.currencyCode),
    getSystemWallet(prisma, systemWalletCode.float(intent.currencyCode, provider.name)),
  ]);
  const attempt = await prisma.paymentAttempt.create({ data: { intentId: intent.id, method: 'MOBILE_MONEY', payerPhone } });
  const { txn } = await openTransaction(
    {
      type: 'MERCHANT_COLLECTION',
      sourceWalletId: float.id,
      destinationWalletId: destination.id,
      amount: intent.amount,
      currencyCode: intent.currencyCode,
      fee: 0n, // merchant pricing is deferred (brief §8): sandbox collections are fee-free
      providerName: provider.name,
      description: intent.description ?? `${intent.business.tradingName} ${intent.reference}`,
      metadata: { payerPhone, intentId: intent.id, attemptId: attempt.id },
    },
    SYSTEM,
  );
  await prisma.paymentAttempt.update({ where: { id: attempt.id }, data: { transactionId: txn.id } });

  let result: ProviderResult;
  try {
    result = await provider.collect({ reference: txn.reference, amount: txn.amount, currency: txn.currencyCode, accountNumber: payerPhone });
  } catch (err) {
    result = { status: 'AMBIGUOUS', failureReason: err instanceof Error ? err.message : 'Rail call failed' };
  }
  await applyRailOutcome(txn.id, result, 'initial response');
  return refreshIntent(await reload(intent.id));
}

/** Scheduled sweep: expire unpaid intents and settle pending ones whose rail has answered. */
export async function sweepIntents(now = new Date()): Promise<{ expired: number; settled: number }> {
  const [stale, pending] = await Promise.all([
    prisma.paymentIntent.findMany({ where: { status: 'CREATED', expiresAt: { lte: now } }, take: 200 }),
    prisma.paymentIntent.findMany({ where: { status: 'PENDING' }, take: 200 }),
  ]);
  let expired = 0;
  let settled = 0;
  for (const i of stale) if ((await refreshIntent(i)).status === 'EXPIRED') expired++;
  for (const i of pending) if ((await refreshIntent(i)).status !== 'PENDING') settled++;
  return { expired, settled };
}

export interface BusinessActivityInput {
  businessId: string;
  role: MerchantRole;
  outletId: string | null;
  dayStart: Date;
  dayEnd: Date;
  status?: PaymentIntent['status'];
  channel?: PaymentIntentChannel;
  limit: number;
}

/**
 * Daily merchant activity, including the actual ledger transaction reference when an intent
 * has settled. Cashiers are always constrained to their assigned outlet; a missing assignment
 * fails closed rather than widening their visibility to the whole business.
 */
export async function loadBusinessActivity(input: BusinessActivityInput) {
  if (input.role === 'CASHIER' && !input.outletId) {
    return { summary: { total: 0, created: 0, pending: 0, succeeded: 0, failed: 0, expired: 0, cancelled: 0 }, items: [] };
  }
  const scopeWhere: Prisma.PaymentIntentWhereInput = {
    businessId: input.businessId,
    createdAt: { gte: input.dayStart, lt: input.dayEnd },
    ...(input.role === 'CASHIER' ? { outletId: input.outletId! } : {}),
  };

  // Bring the newest activity records up to date before reporting their states.
  const stale = await prisma.paymentIntent.findMany({
    where: { ...scopeWhere, status: { in: ['CREATED', 'PENDING'] } },
    orderBy: { createdAt: 'desc' },
    take: 100,
  });
  await Promise.all(stale.map((intent) => refreshIntent(intent)));

  const [grouped, total] = await Promise.all([
    prisma.paymentIntent.groupBy({ by: ['status'], where: scopeWhere, _count: { _all: true } }),
    prisma.paymentIntent.count({ where: scopeWhere }),
  ]);
  const counts = new Map(grouped.map((row) => [row.status, row._count._all]));

  const listWhere: Prisma.PaymentIntentWhereInput = {
    ...scopeWhere,
    ...(input.status ? { status: input.status } : {}),
    ...(input.channel ? { channel: input.channel } : {}),
  };
  const selected = await prisma.paymentIntent.findMany({
    where: listWhere,
    orderBy: { createdAt: 'desc' },
    take: input.limit,
    select: { id: true },
  });
  const ids = selected.map((item) => item.id);
  if (ids.length) {
    const toRefresh = await prisma.paymentIntent.findMany({ where: { id: { in: ids } } });
    await Promise.all(toRefresh.map((intent) => refreshIntent(intent)));
  }
  const rows = ids.length ? await prisma.paymentIntent.findMany({
    where: { ...listWhere, id: { in: ids } },
    orderBy: { createdAt: 'desc' },
    include: {
      outlet: { select: { name: true } },
      posDevice: { select: { label: true, serial: true } },
      transaction: { select: { id: true, reference: true, status: true, providerName: true, completedAt: true, createdAt: true } },
    },
  }) : [];

  return {
    summary: {
      total,
      created: counts.get('CREATED') ?? 0,
      pending: counts.get('PENDING') ?? 0,
      succeeded: counts.get('SUCCEEDED') ?? 0,
      failed: counts.get('FAILED') ?? 0,
      expired: counts.get('EXPIRED') ?? 0,
      cancelled: counts.get('CANCELLED') ?? 0,
    },
    items: await Promise.all(rows.map(async (intent) => ({
      ...(await presentIntent(intent)),
      outletName: intent.outlet?.name ?? null,
      deviceLabel: intent.posDevice?.label ?? null,
      deviceSerial: intent.posDevice?.serial ?? null,
      transaction: intent.transaction ? {
        id: intent.transaction.id,
        reference: intent.transaction.reference,
        status: intent.transaction.status,
        provider: intent.transaction.providerName,
        createdAt: intent.transaction.createdAt,
        completedAt: intent.transaction.completedAt,
      } : null,
    }))),
  };
}

export async function loadBusinessReconciliation(input: { businessId: string; dayStart: Date; dayEnd: Date }) {
  const wallet = await getOrCreateBusinessWallet(prisma, input.businessId, 'TZS');
  const dayWindow = { gte: input.dayStart, lt: input.dayEnd };
  const postings: Prisma.LedgerEntryWhereInput = { walletId: wallet.id, createdAt: dayWindow };
  const transactionScope: Prisma.TransactionWhereInput = {
    OR: [
      { createdAt: dayWindow, OR: [{ destinationWalletId: wallet.id }, { sourceWalletId: wallet.id }] },
      { ledgerEntries: { some: postings } },
    ],
  };
  const rows = await prisma.transaction.findMany({
    where: transactionScope,
    orderBy: { createdAt: 'desc' },
    take: 500,
    select: {
      ...paymentSourceTransactionSelect,
      id: true, reference: true, type: true, status: true, amount: true, fee: true, currencyCode: true,
      description: true, providerName: true, providerReference: true, sourceWalletId: true, destinationWalletId: true,
      railStatus: true, escalatedAt: true, failureCode: true, createdAt: true, completedAt: true,
      refundedBy: { where: { status: 'SUCCESS' }, select: { id: true, reference: true, amount: true, createdAt: true } },
      refunds: { select: paymentSourceTransactionSelect },
      reversedBy: { select: { id: true, reference: true } },
      reverses: { select: { ...paymentSourceTransactionSelect, refunds: { select: paymentSourceTransactionSelect } } },
    },
  });
  const units = await minorUnitsOf('TZS');
  // Use signed, immutable wallet postings on the selected business day.
  // A reversal may change the original transaction's status on a later day;
  // neither that status nor the display row limit changes the original posting.
  const [grossEntries, refundEntries, netEntries, grouped, escalated, needsReview] = await Promise.all([
    prisma.ledgerEntry.aggregate({ where: { ...postings, entryType: 'PRINCIPAL', amount: { gt: 0n }, transaction: { type: { in: ['MERCHANT_PAYMENT', 'MERCHANT_COLLECTION'] } } }, _sum: { amount: true } }),
    prisma.ledgerEntry.aggregate({ where: { ...postings, entryType: 'PRINCIPAL', amount: { lt: 0n }, transaction: { type: 'REFUND' } }, _sum: { amount: true } }),
    prisma.ledgerEntry.aggregate({ where: postings, _sum: { amount: true } }),
    prisma.transaction.groupBy({ by: ['status'], where: transactionScope, _count: { _all: true } }),
    prisma.transaction.count({ where: { AND: [transactionScope, { escalatedAt: { not: null } }] } }),
    prisma.transaction.count({ where: { AND: [transactionScope, { OR: [{ status: { not: 'SUCCESS' } }, { escalatedAt: { not: null } }, { railStatus: 'AMBIGUOUS' }] }] } }),
  ]);
  const byStatus = new Map(grouped.map(row => [row.status, row._count._all]));
  const counts = {
    total: grouped.reduce((sum, row) => sum + row._count._all, 0),
    successful: byStatus.get('SUCCESS') ?? 0,
    pending: (byStatus.get('PENDING') ?? 0) + (byStatus.get('PROCESSING') ?? 0),
    failed: (byStatus.get('FAILED') ?? 0) + (byStatus.get('CANCELLED') ?? 0),
    reversed: byStatus.get('REVERSED') ?? 0,
    escalated,
    needsReview,
  };
  const gross = grossEntries._sum.amount ?? 0n;
  const refunds = -(refundEntries._sum.amount ?? 0n);
  const net = netEntries._sum.amount ?? 0n;
  return {
    day: businessDayLabel(input.dayStart),
    mode: 'SIMULATED_LEDGER' as const,
    bankStatementConnected: false as const,
    note: 'Internal ledger review only. No bank statement or NBC settlement confirmation is connected in this test environment.',
    summary: {
      ...counts,
      gross: fromMinorUnits(gross, units),
      refunds: fromMinorUnits(refunds, units),
      net: fromMinorUnits(net, units),
      walletBalance: fromMinorUnits(wallet.balance, units),
    },
    items: rows.map((row) => {
      const refundedAmount = row.refundedBy.reduce((sum, refund) => sum + refund.amount, 0n);
      const remainingRefundable = row.type === 'MERCHANT_PAYMENT' && row.status === 'SUCCESS' ? row.amount - refundedAmount : 0n;
      return {
      id: row.id,
      reference: row.reference,
      type: row.type,
      status: row.status,
      direction: row.destinationWalletId === wallet.id ? 'IN' as const : 'OUT' as const,
      amount: fromMinorUnits(row.amount, units),
      fee: fromMinorUnits(row.fee, units),
      currency: row.currencyCode,
      description: row.description,
      provider: row.providerName,
      paymentSource: paymentSourceForRecord(row),
      providerReference: row.providerReference,
      railStatus: row.railStatus,
      failureCode: row.failureCode,
      createdAt: row.createdAt,
      completedAt: row.completedAt,
      refundedAmount: fromMinorUnits(refundedAmount, units),
      remainingRefundable: fromMinorUnits(remainingRefundable, units),
      refundable: remainingRefundable > 0n,
      refunds: row.refundedBy.map((refund) => ({ id: refund.id, reference: refund.reference, amount: fromMinorUnits(refund.amount, units), createdAt: refund.createdAt })),
      refundOf: row.refunds ? { id: row.refunds.id, reference: row.refunds.reference } : null,
      reversedBy: row.reversedBy,
      reverses: row.reverses ? { id: row.reverses.id, reference: row.reverses.reference } : null,
      requiresReview: row.status !== 'SUCCESS' || Boolean(row.escalatedAt) || row.railStatus === 'AMBIGUOUS',
      matchStatus: 'NOT_MATCHED' as const,
      };
    }),
  };
}
export async function presentIntent(intent: PaymentIntent) {
  const units = await minorUnitsOf(intent.currencyCode);
  const metadata = intent.metadata && typeof intent.metadata === 'object' && !Array.isArray(intent.metadata) ? intent.metadata : {};
  const terminal = Boolean(terminalSourceMetadata(intent));
  const attempt = terminal || ['CREATED', 'EXPIRED', 'CANCELLED'].includes(intent.status) ? null : await prisma.paymentAttempt.findFirst({
    where: { intentId: intent.id },
    orderBy: { createdAt: 'desc' },
    select: { method: true, transaction: { select: paymentSourceTransactionSelect } },
  });
  return {
    id: intent.id,
    reference: intent.reference,
    status: intent.status,
    channel: intent.channel,
    amount: fromMinorUnits(intent.amount, units),
    amountMinor: intent.amount.toString(),
    currency: intent.currencyCode,
    description: intent.description,
    merchantReference: intent.merchantReference,
    outletId: intent.outletId,
    checkoutUrl: terminal ? null : checkoutUrl(intent.checkoutToken),
    purpose: terminal && metadata.purpose === 'BILL' ? 'BILL' : 'MERCHANT',
    destination: terminal ? metadata.destination : null,
    billReference: terminal ? metadata.billReference : null,
    rail: terminal ? metadata.rail : null,
    provider: terminal ? metadata.provider : null,
    paymentSource: paymentSourceForIntent(intent, attempt),
    transactionId: intent.transactionId,
    expiresAt: intent.expiresAt,
    succeededAt: intent.succeededAt,
    createdAt: intent.createdAt,
  };
}

// ─────────────────────── payment links ───────────────────────

export async function createPaymentLink(input: {
  businessId: string;
  title: string;
  amount?: bigint;
  singleUse?: boolean;
  expiresAt?: Date;
  createdByUserId: string;
}): Promise<PaymentLink> {
  await activeBusiness(input.businessId);
  if (input.amount !== undefined && input.amount <= 0n) throw new AppError('INVALID_AMOUNT', 'Amount must be greater than zero', 400);
  return prisma.paymentLink.create({
    data: {
      businessId: input.businessId,
      token: newCheckoutToken(),
      title: input.title,
      amount: input.amount,
      singleUse: input.singleUse ?? false,
      expiresAt: input.expiresAt,
      createdByUserId: input.createdByUserId,
    },
  });
}

export async function loadPaymentLink(token: string) {
  const link = await prisma.paymentLink.findUnique({ where: { token }, include: { business: true } });
  if (!link) throw new AppError('PAYMENT_LINK_NOT_FOUND', 'This payment link does not exist', 404);
  return link;
}

/** A payer opens a link: a fresh intent is created for them (amount fixed or payer-entered). */
export async function openPaymentLink(token: string, payerAmount?: bigint): Promise<PaymentIntent> {
  const link = await loadPaymentLink(token);
  if (!link.isActive || !link.business.isActive) throw new AppError('PAYMENT_LINK_INACTIVE', 'This payment link is no longer active', 410);
  if (link.expiresAt && link.expiresAt <= new Date()) throw new AppError('PAYMENT_LINK_EXPIRED', 'This payment link has expired', 410);
  const amount = link.amount ?? payerAmount;
  if (amount === undefined) throw new AppError('AMOUNT_REQUIRED', 'Enter the amount to pay', 400);
  if (link.amount !== null && payerAmount !== undefined && payerAmount !== link.amount) {
    throw new AppError('AMOUNT_FIXED', 'This link has a fixed amount', 400);
  }
  return createIntent({ businessId: link.businessId, amount, description: link.title, channel: 'PAYMENT_LINK', paymentLinkId: link.id });
}

// ─────────────────────── API keys ───────────────────────

/** Returns the full key once; only its hash is stored. */
export async function createApiKey(businessId: string, name: string, scopes: string[], createdByUserId: string) {
  const bad = scopes.filter((s) => !(API_SCOPES as readonly string[]).includes(s));
  if (bad.length) throw new AppError('INVALID_SCOPE', `Unknown scope: ${bad.join(', ')}`, 400);
  const prefix = newApiKeyPrefix();
  const fullKey = `${prefix}.${newApiKeySecret()}`;
  const key = await prisma.merchantApiKey.create({
    data: { businessId, name, prefix, secretHash: sha256Hex(fullKey), scopes, createdByUserId },
  });
  return { key, fullKey };
}

/** Resolves `Authorization: Bearer spk_test_….…` to an active key with the needed scope. */
export async function authenticateApiKey(header: string | undefined, scope: (typeof API_SCOPES)[number]): Promise<MerchantApiKey> {
  if (!header?.startsWith('Bearer spk_')) throw new AppError('API_KEY_REQUIRED', 'Send your API key as a Bearer token', 401);
  const fullKey = header.slice(7).trim();
  const prefix = fullKey.split('.')[0]!;
  const key = await prisma.merchantApiKey.findUnique({ where: { prefix } });
  if (!key || key.revokedAt || !safeEqualHex(key.secretHash, sha256Hex(fullKey))) {
    throw new AppError('API_KEY_INVALID', 'Invalid or revoked API key', 401);
  }
  if (!key.scopes.includes(scope)) throw new AppError('API_KEY_SCOPE', `This key lacks the ${scope} scope`, 403);
  if (!key.lastUsedAt || Date.now() - key.lastUsedAt.getTime() > 60_000) {
    await prisma.merchantApiKey.update({ where: { id: key.id }, data: { lastUsedAt: new Date() } });
  }
  return key;
}

// ─────────────────────── webhooks ───────────────────────

/** HTTPS only; no private/loopback hosts outside development (SSRF, brief §8). */
export function assertWebhookUrl(raw: string): URL {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new AppError('INVALID_WEBHOOK_URL', 'Enter a valid URL', 400);
  }
  const host = url.hostname.toLowerCase();
  const local = host === 'localhost' || host.endsWith('.localhost') || host === '127.0.0.1' || host === '[::1]';
  if (env.NODE_ENV !== 'production' && local && (url.protocol === 'http:' || url.protocol === 'https:')) return url;
  if (url.protocol !== 'https:') throw new AppError('INVALID_WEBHOOK_URL', 'Webhook endpoints must use HTTPS', 400);
  const privateIp =
    isIP(host.replace(/^\[|\]$/g, '')) !== 0 &&
    (/^(10\.|127\.|169\.254\.|192\.168\.|0\.)/.test(host) || /^172\.(1[6-9]|2\d|3[01])\./.test(host) || host.includes(':'));
  if (local || privateIp) throw new AppError('INVALID_WEBHOOK_URL', 'Webhook endpoints must be publicly reachable', 400);
  return url;
}

export async function createWebhookEndpoint(businessId: string, url: string, events: string[]) {
  assertWebhookUrl(url);
  const bad = events.filter((e) => !(WEBHOOK_EVENTS as readonly string[]).includes(e));
  if (bad.length) throw new AppError('INVALID_EVENT', `Unknown event: ${bad.join(', ')}`, 400);
  const secret = `whsec_${newApiKeySecret()}`;
  const endpoint = await prisma.webhookEndpoint.create({
    data: { businessId, url, events, secretCiphertext: encryptSecret(secret) },
  });
  return { endpoint, secret };
}

/** Delivery worker: POSTs due outbox rows, signs them, and backs off on failure. */
export async function deliverDueWebhooks(limit = 50, fetchImpl: typeof fetch = fetch): Promise<{ delivered: number; retried: number; dead: number }> {
  const now = new Date();
  const due = await prisma.webhookDelivery.findMany({
    where: { status: 'PENDING', nextAttemptAt: { lte: now } },
    include: { endpoint: true },
    orderBy: { nextAttemptAt: 'asc' },
    take: limit,
  });
  const summary = { delivered: 0, retried: 0, dead: 0 };
  for (const d of due) {
    // Claim: only the worker that moves next_attempt_at forward sends this delivery.
    const claimed = await prisma.webhookDelivery.updateMany({
      where: { id: d.id, status: 'PENDING', nextAttemptAt: d.nextAttemptAt },
      data: { nextAttemptAt: new Date(Date.now() + 60_000) },
    });
    if (!claimed.count) continue;

    const body = JSON.stringify(d.payload);
    let statusCode: number | null = null;
    let error: string | null = null;
    if (d.endpoint.isActive) {
      try {
        const res = await fetchImpl(d.endpoint.url, {
          method: 'POST',
          headers: {
            'content-type': 'application/json',
            'user-agent': 'SurePesa-Webhooks/1.0 (sandbox)',
            [WEBHOOK_SIGNATURE_HEADER]: signWebhook(decryptSecret(d.endpoint.secretCiphertext), Math.floor(Date.now() / 1000), body),
          },
          body,
          redirect: 'manual',
          signal: AbortSignal.timeout(10_000),
        });
        statusCode = res.status;
      } catch (err) {
        error = err instanceof Error ? err.message : 'Delivery failed';
      }
    } else {
      error = 'Endpoint disabled';
    }

    const attempts = d.attempts + 1;
    if (statusCode !== null && statusCode >= 200 && statusCode < 300) {
      await prisma.webhookDelivery.update({ where: { id: d.id }, data: { status: 'SUCCEEDED', attempts, lastStatusCode: statusCode, lastError: null, deliveredAt: new Date() } });
      summary.delivered++;
    } else if (attempts > WEBHOOK_BACKOFF_SECONDS.length) {
      await prisma.webhookDelivery.update({ where: { id: d.id }, data: { status: 'DEAD', attempts, lastStatusCode: statusCode, lastError: error ?? `HTTP ${statusCode}` } });
      summary.dead++;
    } else {
      await prisma.webhookDelivery.update({
        where: { id: d.id },
        data: {
          attempts,
          lastStatusCode: statusCode,
          lastError: error ?? `HTTP ${statusCode}`,
          nextAttemptAt: new Date(Date.now() + WEBHOOK_BACKOFF_SECONDS[attempts - 1]! * 1000),
        },
      });
      summary.retried++;
    }
  }
  return summary;
}

// ─────────────────────── outlets, devices, team ───────────────────────

export async function createOutlet(businessId: string, input: { name: string; region?: string; address?: string }) {
  return prisma.outlet.create({ data: { businessId, ...input } });
}

export async function createDevice(businessId: string, input: { outletId: string; kind: PosDeviceKind; label: string }) {
  const outlet = await prisma.outlet.findUnique({ where: { id: input.outletId } });
  if (!outlet || outlet.businessId !== businessId) throw new AppError('OUTLET_NOT_FOUND', 'Outlet not found', 404);
  return prisma.posDevice.create({ data: { businessId, outletId: outlet.id, kind: input.kind, label: input.label, serial: newPosSerial() } });
}

export async function setDeviceStatus(businessId: string, deviceId: string, status: 'ACTIVE' | 'SUSPENDED' | 'RETIRED') {
  return prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM pos_devices WHERE id = ${deviceId}::uuid FOR UPDATE`;
    const { count } = await tx.posDevice.updateMany({ where: { id: deviceId, businessId }, data: { status } });
    if (count !== 1) throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
    if (status !== 'ACTIVE') await tx.posTerminalCredential.updateMany({ where: { deviceId }, data: { sessionTokenHash: null, sessionExpiresAt: null, pairingCodeHash: null, pairingExpiresAt: null, pairingCashierId: null } });
    return tx.posDevice.findUniqueOrThrow({ where: { id: deviceId } });
  }, TX_OPTIONS);
}

/** Grants a role to an existing SurePesa user (by phone). OWNER is never granted this way. */
export async function addTeamMember(
  businessId: string,
  actorUserId: string,
  input: { phoneNumber: string; role: Exclude<MerchantRole, 'OWNER'>; outletId?: string },
) {
  const user = await prisma.user.findUnique({ where: { phoneNumber: input.phoneNumber } });
  if (!user || user.status !== 'ACTIVE') throw new AppError('USER_NOT_FOUND', 'No active SurePesa account uses this number', 404);
  const business = await prisma.business.findUniqueOrThrow({ where: { id: businessId } });
  if (business.ownerId === user.id) throw new AppError('ALREADY_OWNER', 'This person owns the business', 409);
  if (input.role === 'CASHIER' && !input.outletId) throw new AppError('OUTLET_REQUIRED', 'Assign the cashier to an outlet', 400);
  if (input.outletId) {
    const outlet = await prisma.outlet.findUnique({ where: { id: input.outletId } });
    if (!outlet || outlet.businessId !== businessId) throw new AppError('OUTLET_NOT_FOUND', 'Outlet not found', 404);
  }
  const member = await prisma.merchantMember.upsert({
    where: { businessId_userId: { businessId, userId: user.id } },
    update: { role: input.role, outletId: input.outletId ?? null, isActive: true },
    create: { businessId, userId: user.id, role: input.role, outletId: input.outletId, createdById: actorUserId },
  });
  await prisma.auditLog.create({
    data: {
      actorType: 'USER',
      actorId: actorUserId,
      action: 'MERCHANT_ROLE_GRANTED',
      entityType: 'Business',
      entityId: businessId,
      after: { memberUserId: user.id, role: input.role, outletId: input.outletId ?? null },
    },
  }).catch(() => undefined);
  return member;
}

export async function removeTeamMember(businessId: string, actorUserId: string, memberUserId: string) {
  const { count } = await prisma.merchantMember.updateMany({ where: { businessId, userId: memberUserId, isActive: true }, data: { isActive: false } });
  if (count !== 1) throw new AppError('MEMBER_NOT_FOUND', 'Team member not found', 404);
  await prisma.auditLog.create({
    data: { actorType: 'USER', actorId: actorUserId, action: 'MERCHANT_ROLE_REVOKED', entityType: 'Business', entityId: businessId, before: { memberUserId } },
  }).catch(() => undefined);
}

// ─────────────────────── POS ───────────────────────

/** A till charge: an intent bound to a device and outlet, plus a dynamic TANQR payload. */
export async function createPosCharge(businessId: string, deviceId: string, amount: bigint, createdByUserId: string, description?: string) {
  const device = await prisma.posDevice.findUnique({ where: { id: deviceId }, include: { outlet: true, business: true } });
  if (!device || device.businessId !== businessId) throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
  if (device.status !== 'ACTIVE') throw new AppError('DEVICE_NOT_ACTIVE', 'This device is suspended or retired', 409);
  const intent = await createIntent({
    businessId,
    amount,
    description: description ?? `${device.outlet.name} — ${device.label}`,
    channel: 'POS',
    outletId: device.outletId,
    posDeviceId: device.id,
    createdByUserId,
  });
  await prisma.posDevice.update({ where: { id: device.id }, data: { lastSeenAt: new Date() } });
  const units = await minorUnitsOf(intent.currencyCode);
  const qrPayload = encodeTanqr({
    type: 'DYNAMIC',
    merchantCode: device.business.merchantCode,
    merchantName: device.business.tradingName,
    merchantCity: device.outlet.region ?? device.business.region ?? 'Dar es Salaam',
    mcc: DEFAULT_MCC,
    amount: fromMinorUnits(intent.amount, units),
    additionalData: { referenceLabel: intent.checkoutToken, terminalLabel: device.serial, storeLabel: device.outlet.name.slice(0, 25) },
  });
  return { intent, qrPayload };
}
