import { Prisma, PushBillSession, PushBillState } from '@prisma/client';
import { createHash } from 'node:crypto';
import { sendPushToUser } from '../../services/push-notification.service';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError, PaymentRejectedError } from '../../lib/errors';
import { newPushBillReference } from '../../lib/reference';
import { verifyPin } from '../../services/pin.service';
import { payMerchant } from '../../services/payment.service';
import { getVoiceCarrier, simulatedVoiceCarrier } from '../../providers';
import { env } from '../../config/env';
import { assertBillStillValid, loadInquiry, payBill, resolveBillAmount } from '../bills/bills.service';
import { VoiceCallEvent, VoiceCarrier } from '../../providers/voice-carrier';
import {
  assertTermsUnchanged,
  assertTransition,
  computeTermsHash,
  PUSH_BILL_EXPIRABLE_STATES,
  PUSH_BILL_OPEN_STATES,
  callPolicyFor,
  pushBillExpiry,
  PushBillActor,
  PushBillTerms,
} from './pushbill.state-machine';

/**
 * PushBillOrchestrator (blueprint §6): destination validation, payer binding, session
 * expiry, voice-call coordination, explicit confirmations and payer authorisation.
 *
 * The session itself never moves money. The one payment happens in authorise(), through the
 * shared payment service, only after: a completed bridged call, both parties' explicit
 * confirmations, and the payer's PIN. Money-in-flight states never expire silently and an
 * unknown provider outcome is reconciled, not retried.
 */
export interface CreatePushBillInput {
  requesterId: string;
  destinationKind: 'QR_CODE' | 'MERCHANT_CODE' | 'AGENT_NUMBER' | 'CONTROL_NUMBER';
  /**
   * Scanned QR token, the manually entered Lipa Namba / merchant code / agent number, or —
   * for CONTROL_NUMBER — the id of a VERIFIED bill inquiry the requester ran first.
   */
  destination: string;
  /** Payer by phone (E.164 +255...) or by user id (must share an active Circle). */
  payerPhone?: string;
  payerUserId?: string;
  /** Minor units. For a fixed-amount bill it may be omitted: the biller's amount is used. */
  amount?: bigint;
  note?: string;
  idempotencyKey: string;
  /** V2: LIVE (at the till, minutes) or STANDARD (inbox, hours). Default LIVE. */
  mode?: 'LIVE' | 'STANDARD';
  /** STANDARD only: requested validity in hours (max 48). */
  validityHours?: number;
}

interface ResolvedDestination {
  businessId: string;
  qrCodeId?: string;
  label: string;
}

// ─────────────────────── helpers ───────────────────────

function termsOf(session: PushBillSession): PushBillTerms {
  return {
    destinationKind: session.destinationKind,
    destination: session.businessId ?? session.destinationInput,
    amount: session.amount,
    currencyCode: session.currencyCode,
  };
}

type VerifiedBill = Awaited<ReturnType<typeof loadInquiry>>;

/** Canonical, versioned commitment to the exact bill and designated parties. */
function billTermsHash(session: Pick<PushBillSession, 'requesterId' | 'payerId' | 'businessId' | 'amount' | 'currencyCode' | 'mode' | 'note' | 'expiresAt'>, inquiry: VerifiedBill): string {
  return 'bill-v2:' + createHash('sha256').update(JSON.stringify([
    session.requesterId, session.payerId, session.businessId, session.amount.toString(),
    session.currencyCode, session.mode, session.note ?? null, session.expiresAt.toISOString(),
    inquiry.id, inquiry.userId, inquiry.billerId, inquiry.biller.code, inquiry.biller.name,
    inquiry.biller.businessId, inquiry.reference, inquiry.beneficiaryName, inquiry.description,
    inquiry.amountType, inquiry.amount?.toString() ?? null, inquiry.minAmount?.toString() ?? null,
    inquiry.maxAmount?.toString() ?? null, inquiry.currencyCode,
    inquiry.validUntil?.toISOString() ?? null, inquiry.providerRef, inquiry.fingerprint,
  ])).digest('hex');
}

export async function verifiedPushBillInquiry(session: PushBillSession): Promise<VerifiedBill | null> {
  if (session.destinationKind !== 'CONTROL_NUMBER') return null;
  if (!session.billInquiryId || session.destinationInput !== session.billInquiryId) {
    throw new AppError('PUSHBILL_TERMS_CHANGED', 'Bill reference requires fresh verification', 409);
  }
  const inquiry = await loadInquiry(session.billInquiryId);
  if (inquiry.status !== 'VERIFIED' || inquiry.userId !== session.requesterId ||
      inquiry.biller.businessId !== session.businessId || inquiry.currencyCode !== session.currencyCode ||
      session.termsHash !== billTermsHash(session, inquiry)) {
    throw new AppError('PUSHBILL_TERMS_CHANGED', 'Verified bill details changed or predate the current security rules; create a new request', 409);
  }
  return inquiry;
}

async function resolveDestination(
  kind: Exclude<CreatePushBillInput['destinationKind'], 'CONTROL_NUMBER'>,
  input: string,
): Promise<ResolvedDestination> {
  if (kind === 'QR_CODE') {
    const qr = await prisma.qrCode.findUnique({ where: { token: input }, include: { business: true } });
    if (!qr || !qr.isActive || !qr.business.isActive) {
      throw new AppError('DESTINATION_NOT_FOUND', 'This QR code is not a registered SurePesa destination', 404);
    }
    return { businessId: qr.businessId, qrCodeId: qr.id, label: qr.business.tradingName };
  }
  if (kind === 'MERCHANT_CODE') {
    const business = await prisma.business.findUnique({ where: { merchantCode: input.toUpperCase() } });
    if (!business || !business.isActive) {
      throw new AppError('DESTINATION_NOT_FOUND', 'No active merchant uses this Lipa Namba', 404);
    }
    return { businessId: business.id, label: business.tradingName };
  }
  const business = await prisma.business.findFirst({ where: { phoneNumber: input, isActive: true } });
  if (!business) {
    throw new AppError('DESTINATION_NOT_FOUND', 'No active SurePesa agent uses this number', 404);
  }
  return { businessId: business.id, label: business.tradingName };
}

/**
 * Moves a session from its current state, recording the event, with an optimistic
 * concurrency guard: two racing transitions cannot both win.
 */
async function transition(
  sessionId: string,
  from: PushBillState,
  to: PushBillState,
  actor: PushBillActor,
  actorId: string | null,
  note?: string,
  data?: Prisma.InputJsonValue,
): Promise<PushBillSession> {
  assertTransition(from, to, actor);
  return prisma.$transaction(async (tx) => {
    const changed = await tx.pushBillSession.updateMany({
      where: { id: sessionId, state: from, ...((to === 'PAYMENT_PROCESSING' || (PUSH_BILL_EXPIRABLE_STATES.has(from) && PUSH_BILL_EXPIRABLE_STATES.has(to))) ? { expiresAt: { gt: new Date() } } : {}) },
      data: { state: to },
    });
    if (changed.count !== 1) {
      throw new AppError('PUSHBILL_STATE_CHANGED', 'The PushBill request changed state or expired; refresh and try again', 409);
    }
    await tx.pushBillEvent.create({
      data: { sessionId, fromState: from, toState: to, actorType: actor === 'ADMIN' ? 'ADMIN' : actor === 'SYSTEM' || actor === 'VOICE_PROVIDER' ? 'SYSTEM' : 'USER', actorId, note, data },
    });
    return tx.pushBillSession.findUniqueOrThrow({ where: { id: sessionId } });
  }, TX_OPTIONS);
}

async function loadSession(id: string): Promise<PushBillSession> {
  const session = await prisma.pushBillSession.findUnique({ where: { id } });
  if (!session) throw new AppError('PUSHBILL_NOT_FOUND', 'PushBill request not found', 404);
  return session;
}

function assertParticipant(session: PushBillSession, userId: string): void {
  if (session.requesterId !== userId && session.payerId !== userId) {
    throw new AppError('PUSHBILL_NOT_FOUND', 'PushBill request not found', 404); // no existence leak
  }
}

async function expireIfNeeded(session: PushBillSession): Promise<PushBillSession> {
  if (session.expiresAt.getTime() <= Date.now() && PUSH_BILL_EXPIRABLE_STATES.has(session.state)) {
    return transition(session.id, session.state, 'EXPIRED', 'SYSTEM', null, 'Session expired');
  }
  return session;
}

/** Check participation before any expiry mutation. */
async function participantSession(userId: string, id: string, role?: 'PAYER' | 'REQUESTER'): Promise<PushBillSession> {
  const session = await loadSession(id);
  assertParticipant(session, userId);
  if ((role === 'PAYER' && session.payerId !== userId) || (role === 'REQUESTER' && session.requesterId !== userId)) {
    throw new AppError('PUSHBILL_NOT_FOUND', 'PushBill request not found', 404);
  }
  return expireIfNeeded(session);
}

/** Payer by phone, or by user id when both are active members of a shared Circle. */
async function resolvePayer(requesterId: string, input: CreatePushBillInput) {
  if (input.payerUserId) {
    const shared = await prisma.circleMember.findFirst({
      where: {
        userId: input.payerUserId,
        status: 'ACTIVE',
        circle: { status: 'ACTIVE', members: { some: { userId: requesterId, status: 'ACTIVE' } } },
      },
      include: { user: true },
    });
    if (!shared || shared.user.status !== 'ACTIVE') {
      throw new AppError('PAYER_NOT_FOUND', 'Choose a payer from one of your Circles', 404);
    }
    return shared.user;
  }
  if (!input.payerPhone) throw new AppError('PAYER_REQUIRED', 'Choose who should pay', 400);
  const payer = await prisma.user.findUnique({ where: { phoneNumber: input.payerPhone } });
  if (!payer || payer.status !== 'ACTIVE') {
    throw new AppError('PAYER_NOT_FOUND', 'No active SurePesa account uses this number', 404);
  }
  return payer;
}

/** Trusted contact: a previous PAID PushBill between the pair, or a shared active Circle. */
async function isKnownContact(a: string, b: string): Promise<boolean> {
  const [paid, circle] = await Promise.all([
    prisma.pushBillSession.findFirst({
      where: { state: 'PAID', OR: [{ requesterId: a, payerId: b }, { requesterId: b, payerId: a }] },
      select: { id: true },
    }),
    prisma.circleMember.findFirst({
      where: { userId: a, status: 'ACTIVE', circle: { status: 'ACTIVE', members: { some: { userId: b, status: 'ACTIVE' } } } },
      select: { id: true },
    }),
  ]);
  return Boolean(paid || circle);
}

// ─────────────────────── lifecycle ───────────────────────

/**
 * Creates a one-time, expiring PushBill session: resolves and verifies the destination,
 * binds the payer, pins the terms hash, and notifies the payer. Lands in PAYER_NOTIFIED.
 */
export async function createPushBill(input: CreatePushBillInput): Promise<PushBillSession> {
  const requester = await prisma.user.findUniqueOrThrow({ where: { id: input.requesterId } });
  if (requester.status !== 'ACTIVE') throw new AppError('ACCOUNT_NOT_ACTIVE', 'Your account is not active', 403);

  // A retried create with the same key returns the same session instead of a duplicate.
  const existing = await prisma.pushBillSession.findUnique({
    where: { requesterId_idempotencyKey: { requesterId: input.requesterId, idempotencyKey: input.idempotencyKey } },
  });
  if (existing) return existing;

  // Destination: a verified merchant/agent, or a verified bill (requester cannot alter its fields).
  let destination: ResolvedDestination;
  let amount: bigint;
  let billInquiryId: string | undefined;
  let verifiedBill: VerifiedBill | undefined;
  let billValidUntil: Date | null = null;
  if (input.destinationKind === 'CONTROL_NUMBER') {
    const inquiry = await loadInquiry(input.destination).catch(() => null);
    if (!inquiry || inquiry.userId !== requester.id) {
      throw new AppError('BILL_INQUIRY_NOT_FOUND', 'Look up the bill before requesting payment', 404);
    }
    await assertBillStillValid(inquiry);
    amount = resolveBillAmount(inquiry, input.amount);
    destination = {
      businessId: inquiry.biller.businessId,
      label: `${inquiry.biller.name}${inquiry.beneficiaryName ? ` — ${inquiry.beneficiaryName}` : ''} (${inquiry.reference})`,
    };
    if (!inquiry.biller.isActive || inquiry.currencyCode !== 'TZS' || amount <= 0n) throw new AppError('BILL_NOT_PAYABLE', 'This bill cannot be paid', 409);
    verifiedBill = inquiry;
    billInquiryId = inquiry.id;
    billValidUntil = inquiry.validUntil;
  } else {
    if (input.amount === undefined || input.amount <= 0n) {
      throw new AppError('INVALID_AMOUNT', 'Enter a valid amount greater than zero', 400);
    }
    amount = input.amount;
    destination = await resolveDestination(input.destinationKind, input.destination);
  }

  const payer = await resolvePayer(requester.id, input);
  if (payer.id === requester.id) throw new AppError('SELF_PUSHBILL', 'You cannot ask yourself to pay', 422);
  if (!payer.phoneNumber) throw new AppError('PAYER_NOT_REACHABLE', 'The payer has no verified phone number', 422);
  if (!requester.phoneNumber) throw new AppError('REQUESTER_NOT_REACHABLE', 'Verify your phone number first', 422);

  const now = new Date();
  const mode = input.mode ?? 'LIVE';
  const callPolicy = mode === 'STANDARD' ? 'OPTIONAL' : callPolicyFor({
    knownContact: await isKnownContact(requester.id, payer.id),
    amount,
    thresholdMinor: BigInt(env.PUSHBILL_CALL_THRESHOLD_TZS) * 100n,
  });
  const base = {
    requesterId: requester.id,
    payerId: payer.id,
    mode,
    callPolicy,
    billInquiryId,
    destinationKind: input.destinationKind,
    destinationInput: input.destination,
    destinationLabel: destination.label,
    businessId: destination.businessId,
    qrCodeId: destination.qrCodeId,
    amount,
    note: input.note,
    idempotencyKey: input.idempotencyKey,
    expiresAt: pushBillExpiry({
      mode,
      now,
      liveTtlSeconds: env.PUSHBILL_LIVE_TTL_SECONDS,
      standardTtlHours: env.PUSHBILL_STANDARD_TTL_HOURS,
      requestedHours: input.validityHours,
      billValidUntil,
    }),
  };
  const termsHash = verifiedBill ? billTermsHash({ ...base, currencyCode: 'TZS', note: base.note ?? null }, verifiedBill) : computeTermsHash({
    destinationKind: input.destinationKind,
    destination: destination.businessId,
    amount,
    currencyCode: 'TZS',
  });

  try {
    const created = await prisma.$transaction(async (tx) => {
      const session = await tx.pushBillSession.create({
        data: { ...base, reference: newPushBillReference(), state: 'CREATED', termsHash },
      });
      await tx.pushBillEvent.create({
        data: { sessionId: session.id, fromState: 'CREATED', toState: 'DESTINATION_VERIFIED', actorType: 'SYSTEM', note: `Destination verified: ${destination.label}` },
      });
      await tx.pushBillEvent.create({
        data: { sessionId: session.id, fromState: 'DESTINATION_VERIFIED', toState: 'PAYER_SELECTED', actorType: 'USER', actorId: requester.id, note: 'Payer selected' },
      });
      await tx.pushBillEvent.create({
        data: { sessionId: session.id, fromState: 'PAYER_SELECTED', toState: 'PAYER_NOTIFIED', actorType: 'SYSTEM', note: 'Payer notified' },
      });
      const updated = await tx.pushBillSession.update({
        where: { id: session.id },
        data: { state: 'PAYER_NOTIFIED' },
      });
      await tx.notification.create({
        data: {
          userId: payer.id,
          channel: 'IN_APP',
          title: mode === 'LIVE' ? 'Live payment request' : 'Payment request',
          body:
            `${requester.phoneNumber} asks you to pay ${destination.label} directly. ` +
            (callPolicy === 'REQUIRED'
              ? 'You will talk on a normal phone call first. Never share your PIN on the call.'
              : 'Open SurePesa to review and authorise. Never share your PIN.'),
          data: { pushBillSessionId: session.id, reference: session.reference, mode, priority: mode === 'LIVE' ? 'high' : 'normal' },
        },
      });
      return updated;
    }, TX_OPTIONS);
    // Push delivery is deliberately outside the DB transaction: FCM outages cannot
    // roll back the request or block in-app notification delivery.
    void sendPushToUser(payer.id, {
      title: mode === 'LIVE' ? 'Incoming Live PushBill' : 'New payment request',
      body: mode === 'LIVE' ? 'You have an urgent payment request. Open SurePesa to review it.' : 'You have a new payment request. Open SurePesa to review it.',
      data: { type: 'PUSHBILL', pushBillSessionId: created.id, reference: created.reference, mode },
      urgent: mode === 'LIVE',
    }).catch(() => undefined);
    return created;
  } catch (err) {
    if (err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002') {
      const retry = await prisma.pushBillSession.findUnique({
        where: { requesterId_idempotencyKey: { requesterId: input.requesterId, idempotencyKey: input.idempotencyKey } },
      });
      if (retry) return retry;
    }
    throw err;
  }
}

export async function listPushBills(userId: string, before?: Date, limit = 20): Promise<PushBillSession[]> {
  return prisma.pushBillSession.findMany({
    where: {
      OR: [{ requesterId: userId }, { payerId: userId }],
      ...(before ? { createdAt: { lt: before } } : {}),
    },
    orderBy: { createdAt: 'desc' },
    take: limit,
  });
}

/** Reconcile existing internal wallet payments only. Never dispatch or post ledger entries.
 * Legacy keys and external-rail outcomes require separate evidence review.
 */
export async function reconcilePushBillPayment(id: string): Promise<PushBillSession> {
  return prisma.$transaction(async tx => {
    await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', id);
    const session = await tx.pushBillSession.findUniqueOrThrow({ where: { id } });
    if (!['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN'].includes(session.state) || !session.payerId) return session;
    const key = (session.billInquiryId ? 'bill:' + session.billInquiryId + ':' : '') + 'pushbill:' + id;
    const txn = await tx.transaction.findUnique({
      where: { initiatorUserId_idempotencyKey: { initiatorUserId: session.payerId, idempotencyKey: key } },
      include: { sourceWallet: true, destinationWallet: true, reversedBy: true, billPayment: true,
        ledgerEntries: { include: { wallet: true } } },
    });
    // No record is not proof of failure. An authorised dispatch may still be running.
    if (!txn) return session;
    await tx.$queryRawUnsafe('SELECT id FROM transactions WHERE id = $1::uuid FOR UPDATE', txn.id);
    // Re-read after obtaining the transaction lock.
    const evidence = await tx.transaction.findUniqueOrThrow({
      where: { id: txn.id },
      include: { sourceWallet: true, destinationWallet: true, reversedBy: true, billPayment: true,
        ledgerEntries: { include: { wallet: true } } },
    });
    if (['PENDING', 'PROCESSING'].includes(evidence.status)) return session;
    const bound = evidence.type === 'MERCHANT_PAYMENT' && evidence.initiatorUserId === session.payerId &&
      evidence.amount === session.amount && evidence.currencyCode === session.currencyCode &&
      evidence.sourceWallet?.userId === session.payerId && evidence.destinationWallet?.businessId === session.businessId &&
      evidence.sourceWalletId !== evidence.destinationWalletId && evidence.fee >= 0n &&
      evidence.sourceWallet?.currencyCode === session.currencyCode && evidence.destinationWallet?.currencyCode === session.currencyCode &&
      (!session.paymentTransactionId || session.paymentTransactionId === evidence.id) &&
      evidence.qrCodeId === session.qrCodeId && !evidence.providerName && !evidence.providerReference && !evidence.reversedBy;
    const entries = evidence.ledgerEntries;
    const exact = (walletId: string | null, amount: bigint, type: string) => entries.filter(e =>
      e.walletId === walletId && e.amount === amount && e.entryType === type && e.currencyCode === session.currencyCode).length === 1;
    const ledgerVerified = entries.length === (evidence.fee > 0n ? 4 : 2) &&
      exact(evidence.sourceWalletId, -session.amount, 'PRINCIPAL') &&
      exact(evidence.destinationWalletId, session.amount, 'PRINCIPAL') &&
      (evidence.fee === 0n || (exact(evidence.sourceWalletId, -evidence.fee, 'FEE') &&
        entries.filter(e => e.wallet.systemCode === 'FEES_' + session.currencyCode && e.amount === evidence.fee &&
          e.entryType === 'FEE' && e.currencyCode === session.currencyCode).length === 1));
    let billVerified = !session.billInquiryId && !evidence.billPayment;
    if (session.billInquiryId && evidence.billPayment) {
      const bill = evidence.billPayment;
      const inquiry = await tx.billInquiry.findUnique({ where: { id: session.billInquiryId }, include: { biller: true } });
      billVerified = !!inquiry && session.termsHash === billTermsHash(session, inquiry) &&
        bill.inquiryId === inquiry.id && bill.billerId === inquiry.billerId && bill.reference === inquiry.reference &&
        bill.payerId === session.payerId && bill.amount === session.amount && bill.pushBillSessionId === id;
    }
    const paid = bound && ledgerVerified && billVerified && evidence.status === 'SUCCESS';
    const failed = bound && entries.length === 0 && evidence.status === 'FAILED' && !evidence.billPayment &&
      evidence.failureCode !== 'INTERNAL_ERROR';
    let next: PushBillState = paid ? 'PAID' : failed ? 'PAYMENT_FAILED' :
      session.state === 'PAYMENT_PROCESSING' ? 'PAYMENT_UNKNOWN' : 'REVIEW_REQUIRED';
    assertTransition(session.state, next, 'SYSTEM');
    await tx.pushBillEvent.create({ data: {
      sessionId: id, fromState: session.state, toState: next, actorType: 'SYSTEM',
      note: paid ? 'Internal payment and ledger evidence verified' : failed ? 'Definitive failure with no ledger postings' : 'Payment evidence requires further review',
      data: { candidateTransactionId: evidence.id, transactionStatus: evidence.status },
    } });
    return tx.pushBillSession.update({ where: { id }, data: {
      state: next, ...(paid || failed ? { paymentTransactionId: evidence.id } : {}),
    } });
  }, TX_OPTIONS);
}

/** Bounded maintenance pass. Uses the existing session lock; never moves money.
 * A 15-minute investigation threshold is a provisional internal test default.
 */
export async function sweepPushBillPayments(limit = 100, reviewAfterMs = 15 * 60_000) {
  const summary = { checked: 0, paid: 0, failed: 0, waiting: 0, escalated: 0, errors: 0 };
  const candidates = await prisma.pushBillSession.findMany({
    where: { state: { in: ['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN'] },
      updatedAt: { lte: new Date(Date.now() - 30_000) } },
    orderBy: [{ updatedAt: 'asc' }, { id: 'asc' }],
    take: Math.max(1, Math.min(limit, 500)), select: { id: true },
  });
  for (const candidate of candidates) {
    summary.checked++;
    try {
      let current = await reconcilePushBillPayment(candidate.id);
      if (['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN'].includes(current.state)) {
        current = await prisma.$transaction(async tx => {
          await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', candidate.id);
          const s = await tx.pushBillSession.findUniqueOrThrow({ where: { id: candidate.id } });
          if (!['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN'].includes(s.state)) return s;
          const authorization = await tx.pushBillEvent.findFirst({
            where: { sessionId: s.id, toState: 'PAYMENT_PROCESSING' },
            orderBy: { createdAt: 'asc' }, select: { createdAt: true },
          });
          const age = Date.now() - (authorization?.createdAt ?? s.createdAt).getTime();
          if (age < reviewAfterMs) {
            // Rotate waiting records to the back of the bounded sweep.
            return tx.pushBillSession.update({ where: { id: s.id }, data: { updatedAt: new Date() } });
          }
          if (s.state === 'PAYMENT_PROCESSING') {
            assertTransition(s.state, 'PAYMENT_UNKNOWN', 'SYSTEM');
            await tx.pushBillEvent.create({ data: { sessionId: s.id, fromState: s.state, toState: 'PAYMENT_UNKNOWN', actorType: 'SYSTEM', note: 'Payment resolution deadline exceeded' } });
          }
          assertTransition('PAYMENT_UNKNOWN', 'REVIEW_REQUIRED', 'SYSTEM');
          await tx.pushBillEvent.create({ data: { sessionId: s.id, fromState: 'PAYMENT_UNKNOWN', toState: 'REVIEW_REQUIRED', actorType: 'SYSTEM',
            note: 'Unresolved payment escalated for financial investigation; do not retry' } });
          return tx.pushBillSession.update({ where: { id: s.id }, data: { state: 'REVIEW_REQUIRED' } });
        }, TX_OPTIONS);
      }
      if (current.state === 'PAID') summary.paid++;
      else if (current.state === 'PAYMENT_FAILED') summary.failed++;
      else if (current.state === 'REVIEW_REQUIRED') summary.escalated++;
      else summary.waiting++;
    } catch {
      summary.errors++;
    }
  }
  return summary;
}

export async function getPushBill(userId: string, id: string): Promise<PushBillSession> {
  const session = await loadSession(id);
  assertParticipant(session, userId);
  if (['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN'].includes(session.state)) return reconcilePushBillPayment(id);
  return expireIfNeeded(session);
}

/** Payer's inbox: open requests addressed to them, newest first (Standard and Live). */
export async function listIncomingPushBills(payerId: string): Promise<PushBillSession[]> {
  const sessions = await prisma.pushBillSession.findMany({
    where: { payerId, state: { in: [...PUSH_BILL_OPEN_STATES] as PushBillState[] } },
    orderBy: { createdAt: 'desc' },
    take: 50,
  });
  const live: PushBillSession[] = [];
  for (const s of sessions) {
    const current = await expireIfNeeded(s);
    if (PUSH_BILL_OPEN_STATES.has(current.state)) live.push(current);
  }
  return live;
}

/**
 * V2: the payer reviews the verified details in the authenticated app and moves straight to
 * authorisation — allowed only when risk rules made the call optional.
 */
export async function reviewPushBill(payerId: string, sessionId: string): Promise<PushBillSession> {
  const session = await participantSession(payerId, sessionId, 'PAYER');
  if (session.state === 'AWAITING_PAYER_AUTH') return session;
  if (session.state !== 'PAYER_NOTIFIED') throw new AppError('PUSHBILL_ILLEGAL_TRANSITION', 'This request is no longer awaiting review', 409);
  if (session.destinationKind === 'CONTROL_NUMBER') {
    try {
      const inquiry = await verifiedPushBillInquiry(session);
      if (!inquiry) throw new AppError('BILL_NOT_PAYABLE', 'Bill details unavailable', 409);
      await assertBillStillValid(inquiry);
    } catch (err) {
      if (err instanceof PaymentRejectedError || (err instanceof AppError && ['PUSHBILL_TERMS_CHANGED', 'BILL_INQUIRY_NOT_FOUND', 'BILL_NOT_PAYABLE'].includes(err.code))) {
        await transition(session.id, session.state, 'MISMATCH', 'SYSTEM', null, 'Bill requires fresh verification').catch(() => null);
      }
      throw err;
    }
  }
  if (session.mode !== 'STANDARD' && session.callPolicy === 'REQUIRED') {
    throw new AppError('PUSHBILL_CALL_REQUIRED', 'This request needs a quick call with the requester before you can pay', 409);
  }
  return transition(session.id, session.state, 'AWAITING_PAYER_AUTH', 'PAYER', payerId, 'Payer reviewed the request in app');
}

/** Payer agrees to proceed: the request moves to CALL_REQUESTED, ready for the bridge. */
export async function acceptPushBill(payerId: string, sessionId: string): Promise<PushBillSession> {
  const session = await participantSession(payerId, sessionId, 'PAYER');
  if (session.mode === 'STANDARD') return reviewPushBill(payerId, sessionId);
  if (session.state === 'CALL_REQUESTED') return session;
  return transition(session.id, session.state, 'CALL_REQUESTED', 'PAYER', payerId, 'Payer accepted');
}

export async function declinePushBill(payerId: string, sessionId: string): Promise<PushBillSession> {
  const session = await participantSession(payerId, sessionId, 'PAYER');
  return transition(session.id, session.state, 'DECLINED', 'PAYER', payerId, 'Payer declined');
}

export async function cancelPushBill(requesterId: string, sessionId: string): Promise<PushBillSession> {
  const session = await participantSession(requesterId, sessionId, 'REQUESTER');
  return transition(session.id, session.state, 'CANCELLED', 'REQUESTER', requesterId, 'Requester cancelled');
}

/**
 * Starts the bridged cellular call through the voice carrier. The carrier's webhooks drive
 * the session from here: connected, no-answer, failed. The USSD session, if any, must already
 * be closed before this point (blueprint §6 USSD rule).
 */
export async function requestCall(
  userId: string,
  sessionId: string,
  carrierName = simulatedVoiceCarrier.name,
): Promise<{ session: PushBillSession; providerCallId: string }> {
  let session = await participantSession(userId, sessionId);
  if (session.mode === 'STANDARD') throw new AppError('PUSHBILL_CALL_NOT_ALLOWED', 'Standard PushBill does not require a call', 409);
  if (session.destinationKind === 'CONTROL_NUMBER') {
    const inquiry = await verifiedPushBillInquiry(session);
    if (!inquiry) throw new AppError('BILL_NOT_PAYABLE', 'Bill details unavailable', 409);
    await assertBillStillValid(inquiry);
  }

  const [requester, payer] = await Promise.all([
    prisma.user.findUniqueOrThrow({ where: { id: session.requesterId } }),
    prisma.user.findUniqueOrThrow({ where: { id: session.payerId! } }),
  ]);
  if (!requester.phoneNumber || !payer.phoneNumber) {
    throw new AppError('CALL_NOT_POSSIBLE', 'Both parties need a verified phone number for the call', 422);
  }

  const carrier: VoiceCarrier = getVoiceCarrier(carrierName);
  // Persist a single dispatch claim BEFORE calling the external carrier.
  const claim = await prisma.$transaction(async tx => {
    await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', sessionId);
    const current = await tx.pushBillSession.findUniqueOrThrow({ where: { id: sessionId } });
    assertParticipant(current, userId);
    if (current.mode !== 'LIVE' || current.expiresAt <= new Date()) throw new AppError('PUSHBILL_EXPIRED', 'Live request expired', 409);
    const previous = await tx.voiceCallAttempt.findFirst({ where: { sessionId }, orderBy: { requestedAt: 'desc' } });
    if (previous) {
      if (previous.providerCallId) return { attempt: previous, session: current, dispatch: false };
      throw new AppError('CALL_DISPATCH_PENDING', 'Call dispatch already recorded; refresh status rather than starting another call', 409);
    }
    // Payer must explicitly accept before either participant starts a bridge.
    if (current.state !== 'CALL_REQUESTED') throw new AppError('PUSHBILL_ILLEGAL_TRANSITION', 'The payer must accept the Live request before a call starts', 409);
    const attempt = await tx.voiceCallAttempt.create({ data: { sessionId, provider: carrier.name, status: 'REQUESTED' } });
    return { attempt, session: current, dispatch: true };
  }, TX_OPTIONS);
  if (!claim.dispatch) return { session: claim.session, providerCallId: claim.attempt.providerCallId! };
  try {
    const bridge = await carrier.startBridge({
      sessionReference: session.reference,
      requesterPhone: requester.phoneNumber,
      payerPhone: payer.phoneNumber,
    });
    await prisma.voiceCallAttempt.update({ where: { id: claim.attempt.id }, data: { providerCallId: bridge.providerCallId } });
    // An early authenticated callback may already have advanced or ended the call.
    session = await transition(session.id, 'CALL_REQUESTED', 'CALLING', 'VOICE_PROVIDER', null, 'Carrier accepted bridge request')
      .catch(async err => {
        if (!(err instanceof AppError) || err.code !== 'PUSHBILL_STATE_CHANGED') throw err;
        return loadSession(session.id);
      });
    return { session, providerCallId: bridge.providerCallId };
  } catch (err) {
    // A timeout is ambiguous. Keep the dispatch claim; never initiate another call.
    // Expiry or verified carrier events determine the outcome.
    throw err;
  }
}

/**
 * Records one party's explicit confirmation of the details discussed on the call. When both
 * parties have confirmed, the session advances to AWAITING_PAYER_AUTH. A mismatch or
 * rejection ends the request — no payment.
 */
export async function confirmPushBill(
  userId: string,
  sessionId: string,
  method: 'IN_APP' | 'USSD',
  result: 'CONFIRMED' | 'REJECTED' | 'MISMATCH',
): Promise<PushBillSession> {
  const session = await participantSession(userId, sessionId);
  if (session.mode !== 'LIVE') throw new AppError('PUSHBILL_CALL_NOT_ALLOWED', 'Standard PushBill does not require a call', 409);
  if (session.destinationKind === 'CONTROL_NUMBER' && result === 'CONFIRMED' && session.state === 'CALL_CONNECTED') {
    const inquiry = await verifiedPushBillInquiry(session);
    if (!inquiry) throw new AppError('BILL_NOT_PAYABLE', 'Bill details unavailable', 409);
    await assertBillStillValid(inquiry);
  }
  return prisma.$transaction(async tx => {
    await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', sessionId);
    const current = await tx.pushBillSession.findUniqueOrThrow({ where: { id: sessionId } });
    assertParticipant(current, userId);
    if (current.mode !== 'LIVE' || current.termsHash !== session.termsHash || !current.termsHash ||
        current.expiresAt <= new Date()) {
      throw new AppError('PUSHBILL_TERMS_CHANGED', 'The request changed or expired; refresh the request', 409);
    }
    const role = current.requesterId === userId ? 'REQUESTER' : 'PAYER';
    const detailsHash = current.termsHash;
    const previous = await tx.pushBillConfirmation.findFirst({
      where: { sessionId, userId, role, detailsHash }, orderBy: { createdAt: 'desc' },
    });
    if (previous && previous.result === result && current.state !== 'CALL_CONNECTED') return current;
    if (current.state !== 'CALL_CONNECTED') throw new AppError('PUSHBILL_ILLEGAL_TRANSITION', 'Confirmations require a connected Live call', 409);
    if (result === 'CONFIRMED') {
      if (current.destinationKind === 'CONTROL_NUMBER') {
        const inquiry = await tx.billInquiry.findUnique({ where: { id: current.billInquiryId ?? '' }, include: { biller: true } });
        if (!inquiry || inquiry.status !== 'VERIFIED' || inquiry.userId !== current.requesterId ||
            current.destinationInput !== inquiry.id || current.businessId !== inquiry.biller.businessId ||
            current.currencyCode !== inquiry.currencyCode || !inquiry.biller.isActive ||
            detailsHash !== billTermsHash(current, inquiry)) throw new AppError('PUSHBILL_TERMS_CHANGED', 'Bill details require fresh verification', 409);
      } else assertTermsUnchanged(detailsHash, termsOf(current));
    }
    if (!previous || previous.result !== result) {
      await tx.pushBillConfirmation.create({ data: { sessionId, userId, role, method, detailsHash, result } });
    }
    if (result !== 'CONFIRMED') {
      assertTransition('CALL_CONNECTED', 'MISMATCH', role);
      await tx.pushBillEvent.create({ data: { sessionId, fromState: 'CALL_CONNECTED', toState: 'MISMATCH', actorType: 'USER', actorId: userId, note: 'Participant rejected or reported mismatch' } });
      return tx.pushBillSession.update({ where: { id: sessionId }, data: { state: 'MISMATCH' } });
    }
    const confirmed = await tx.pushBillConfirmation.findMany({
      where: { sessionId, detailsHash, result: 'CONFIRMED' }, select: { userId: true, role: true },
    });
    if (!confirmed.some(v => v.role === 'REQUESTER' && v.userId === current.requesterId) ||
        !confirmed.some(v => v.role === 'PAYER' && v.userId === current.payerId)) return current;
    assertTransition('CALL_CONNECTED', 'BOTH_PARTIES_CONFIRMED', 'SYSTEM');
    assertTransition('BOTH_PARTIES_CONFIRMED', 'AWAITING_PAYER_AUTH', 'SYSTEM');
    await tx.pushBillEvent.createMany({ data: [
      { sessionId, fromState: 'CALL_CONNECTED', toState: 'BOTH_PARTIES_CONFIRMED', actorType: 'SYSTEM', note: 'Both participants confirmed identical protected terms' },
      { sessionId, fromState: 'BOTH_PARTIES_CONFIRMED', toState: 'AWAITING_PAYER_AUTH', actorType: 'SYSTEM', note: 'Separate payer PIN authorization required' },
    ] });
    return tx.pushBillSession.update({ where: { id: sessionId }, data: { state: 'AWAITING_PAYER_AUTH' } });
  }, TX_OPTIONS);
}

/**
 * The only point where money can move. Requires: session in AWAITING_PAYER_AUTH, unchanged
 * terms, the payer's PIN. The payment runs through the shared payment service and reuses its
 * idempotency, ledger and receipt machinery.
 */
export async function authorisePushBill(
  payerId: string,
  sessionId: string,
  pin: string,
  idempotencyKey: string,
): Promise<PushBillSession> {
  const session = await participantSession(payerId, sessionId, 'PAYER');
  // A client retry (even from a different device) must never dispatch a second payment.
  if (['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN', 'REVIEW_REQUIRED', 'PAID', 'PAYMENT_FAILED'].includes(session.state)) return session;
  if (session.state !== 'AWAITING_PAYER_AUTH') {
    throw new AppError('PUSHBILL_ILLEGAL_TRANSITION', 'Review the request before authorising payment', 409);
  }
  if (session.destinationKind !== 'CONTROL_NUMBER') assertTermsUnchanged(session.termsHash!, termsOf(session));
  await verifyPin(payerId, pin);
  // The public request key is accepted for API compatibility; financial identity is the session.
  void idempotencyKey;
  const paymentKey = 'pushbill:' + session.id;

  // A bill must still be the bill the payer reviewed; otherwise end the request (no payment).
  if (session.destinationKind === 'CONTROL_NUMBER') {
    try {
      const inquiry = await verifiedPushBillInquiry(session);
      if (!inquiry) throw new AppError('BILL_NOT_PAYABLE', 'Bill details unavailable', 409);
      await assertBillStillValid(inquiry);
    } catch (err) {
      if (err instanceof PaymentRejectedError || (err instanceof AppError && ['PUSHBILL_TERMS_CHANGED', 'BILL_INQUIRY_NOT_FOUND', 'BILL_NOT_PAYABLE'].includes(err.code))) {
        await transition(session.id, session.state, 'MISMATCH', 'SYSTEM', null, err.message).catch(() => null);
      }
      throw err;
    }
  }

  try {
    await transition(session.id, session.state, 'PAYMENT_PROCESSING', 'PAYER', payerId, 'Payer authorised');
  } catch (err) {
    if (!(err instanceof AppError) || err.code !== 'PUSHBILL_STATE_CHANGED') throw err;
    const current = await participantSession(payerId, sessionId, 'PAYER');
    if (['PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN', 'REVIEW_REQUIRED', 'PAID', 'PAYMENT_FAILED'].includes(current.state)) return current;
    throw err;
  }

  try {
    const txn = session.billInquiryId
      ? (
          await payBill({
            payerId,
            inquiryId: session.billInquiryId,
            amount: session.amount,
            pin,
            idempotencyKey: paymentKey,
            pushBillSessionId: session.id,
            preAuthorised: true,
            alreadyValidated: true,
          })
        ).transaction
      : await payMerchant({
          payerUserId: payerId,
          businessId: session.businessId!,
          amount: session.amount,
          idempotencyKey: paymentKey,
          qrCodeId: session.qrCodeId ?? undefined,
          description: `PushBill ${session.reference}${session.note ? ` — ${session.note}` : ''}`,
        });
    // Persist the transaction link and state in a single commit. A pending or
    // unfamiliar status is not evidence of failure.
    return await prisma.$transaction(async tx => {
      await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', session.id);
      const current = await tx.pushBillSession.findUniqueOrThrow({ where: { id: session.id } });
      if (current.state !== 'PAYMENT_PROCESSING') return current;
      const next: PushBillState = txn.status === 'SUCCESS' ? 'PAID' : 'PAYMENT_UNKNOWN';
      assertTransition(current.state, next, 'SYSTEM');
      await tx.pushBillEvent.create({ data: {
        sessionId: session.id, fromState: current.state, toState: next, actorType: 'SYSTEM',
        note: next === 'PAID' ? 'Payment verified: ' + txn.reference : 'Transaction outcome requires reconciliation',
        data: { transactionId: txn.id, transactionStatus: txn.status },
      } });
      return tx.pushBillSession.update({ where: { id: session.id }, data: { state: next, paymentTransactionId: txn.id } });
    }, TX_OPTIONS);
  } catch (err) {
    // After dispatch begins, even a thrown rejection can follow a committed
    // financial operation. Reconcile the ledger before asserting failure.
    await transition(session.id, 'PAYMENT_PROCESSING', 'PAYMENT_UNKNOWN', 'SYSTEM', null, 'Payment outcome requires reconciliation').catch(() => null);
    return participantSession(payerId, sessionId, 'PAYER');
  }
}

/** Expiry sweep for the scheduled job. Money-in-flight states are never swept. */
export async function expireOverdueSessions(now = new Date()): Promise<number> {
  const overdue = await prisma.pushBillSession.findMany({
    where: { state: { in: [...PUSH_BILL_EXPIRABLE_STATES] as PushBillState[] }, expiresAt: { lt: now } },
    select: { id: true, state: true },
  });
  let count = 0;
  for (const s of overdue) {
    await transition(s.id, s.state, 'EXPIRED', 'SYSTEM', null, 'Session expired')
      .then(() => count++)
      .catch(() => null);
  }
  return count;
}

// ─────────────────────── voice webhooks ───────────────────────

/** Apply authenticated carrier events under the same session lock as Live confirmations.
 * Carrier callbacks can never authorize or settle a payment.
 */
export async function handleVoiceEvent(
  carrier: VoiceCarrier,
  event: VoiceCallEvent,
): Promise<{ outcome: string }> {
  const found = await prisma.voiceCallAttempt.findUnique({
    where: { provider_providerCallId: { provider: carrier.name, providerCallId: event.providerCallId } },
  });
  if (!found) return { outcome: 'UNKNOWN_CALL' };
  return prisma.$transaction(async tx => {
    await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', found.sessionId);
    const attempt = await tx.voiceCallAttempt.findUniqueOrThrow({ where: { id: found.id }, include: { session: true } });
    const session = attempt.session;
    if (attempt.lastEventId === event.eventId) return { outcome: 'ALREADY_APPLIED' };
    if (session.mode !== 'LIVE') return { outcome: 'IGNORED_MODE' };
    // Persist every applied event id in the session audit trail, not just the latest id.
    const seen = await tx.pushBillEvent.findFirst({ where: {
      sessionId: session.id, data: { path: ['voiceEventKey'], equals: carrier.name + ':' + event.eventId },
    }, select: { id: true } });
    if (seen) return { outcome: 'ALREADY_APPLIED' };
    const terminal = ['COMPLETED', 'NO_ANSWER', 'BUSY', 'FAILED', 'CANCELLED'];
    if (terminal.includes(attempt.status)) return { outcome: 'IGNORED_TERMINAL_CALL' };
    if (attempt.status === 'CONNECTED' && ['RINGING', 'CONNECTED', 'NO_ANSWER', 'BUSY'].includes(event.status)) {
      return { outcome: 'IGNORED_STALE_EVENT' };
    }
    if (attempt.status === 'RINGING' && event.status === 'RINGING') return { outcome: 'ALREADY_APPLIED' };
    const active = ['CALL_REQUESTED', 'CALLING', 'CALL_CONNECTED'].includes(session.state);
    let next: PushBillState = session.state;
    const now = new Date();
    if (active && session.expiresAt <= now) {
      next = 'EXPIRED';
    } else if (active) {
      if (event.status === 'CONNECTED' && session.state === 'CALLING') next = 'CALL_CONNECTED';
      else if (['NO_ANSWER', 'BUSY'].includes(event.status) && ['CALL_REQUESTED', 'CALLING'].includes(session.state)) {
        next = session.state === 'CALL_REQUESTED' ? 'CALL_FAILED' : 'NO_ANSWER';
      } else if (event.status === 'FAILED' || event.status === 'COMPLETED') {
        // Ending a call before both confirmations is not consent.
        next = 'CALL_FAILED';
      }
    }
    // If dispatch has not yet advanced CALL_REQUESTED, allow a verified connection
    // to record both legal steps atomically rather than lose an early callback.
    if (active && session.expiresAt > now && event.status === 'CONNECTED' && session.state === 'CALL_REQUESTED') {
      assertTransition('CALL_REQUESTED', 'CALLING', 'VOICE_PROVIDER');
      await tx.pushBillEvent.create({ data: {
        sessionId: session.id, fromState: 'CALL_REQUESTED', toState: 'CALLING', actorType: 'SYSTEM', note: 'Carrier bridge verified',
      } });
      next = 'CALL_CONNECTED';
      assertTransition('CALLING', next, 'VOICE_PROVIDER');
    } else if (next !== session.state) {
      assertTransition(session.state, next, next === 'EXPIRED' ? 'SYSTEM' : 'VOICE_PROVIDER');
    }
    const status = event.status === 'BUSY' ? 'NO_ANSWER' : event.status;
    await tx.voiceCallAttempt.update({ where: { id: attempt.id }, data: {
      status, lastEventId: event.eventId, failureCode: event.failureCode,
      ...(status === 'CONNECTED' ? { connectedAt: attempt.connectedAt ?? now } : {}),
      ...(terminal.includes(status) ? { endedAt: now } : {}),
    } });
    await tx.pushBillEvent.create({ data: {
      sessionId: session.id,
      fromState: session.state === 'CALL_REQUESTED' && next === 'CALL_CONNECTED' ? 'CALLING' : session.state,
      toState: next, actorType: 'SYSTEM', note: 'Verified carrier event: ' + event.status,
      data: { voiceEventKey: carrier.name + ':' + event.eventId, attemptId: attempt.id, carrierStatus: event.status },
    } });
    if (next !== session.state) await tx.pushBillSession.update({ where: { id: session.id }, data: { state: next } });
    return { outcome: 'APPLIED' };
  }, TX_OPTIONS);
}
