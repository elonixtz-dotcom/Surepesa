import { Request, Router } from 'express';
import { PushBillSession } from '@prisma/client';
import { z } from 'zod';
import { AppError } from '../../lib/errors';
import { toMinorUnits } from '../../lib/money';
import { requireAuth } from '../../middleware/auth';
import { displayMoney, minorUnitsOf } from '../../services/receipt.service';
import { quoteFee } from '../../services/fee.service';
import { deliverDuePushNotifications } from '../../services/push-notification.service';
import { presentInquiry } from '../bills/bills.routes';
import {
  acceptPushBill,
  authorisePushBill,
  cancelPushBill,
  confirmPushBill,
  createPushBill,
  declinePushBill,
  getPushBill,
  listIncomingPushBills,
  listPushBills,
  requestCall,
  reviewPushBill,
  verifiedPushBillInquiry,
} from './pushbill.service';

/**
 * PushBill ★ (blueprint §6): /v1/pushbills
 *
 * A requester asks another SurePesa user to pay a verified merchant, agent or bill directly.
 * MVP V2: LIVE (minutes, at the till) or STANDARD (inbox, up to 48 h); the call is optional
 * unless risk rules require it. Money moves only in authorise(), with the payer's PIN.
 */
export const pushBillRouter = Router();
pushBillRouter.use(requireAuth);

const phone = z.string().regex(/^\+255[67]\d{8}$/, 'Use the format +2557XXXXXXXX');
const pin = z.string().regex(/^\d{4,6}$/, 'Enter your 4 to 6 digit PIN');

function idempotencyKey(req: Request): string {
  const key = req.header('idempotency-key');
  if (!key || key.length < 8 || key.length > 100) {
    throw new AppError('IDEMPOTENCY_KEY_REQUIRED', 'Send a unique Idempotency-Key header (8–100 characters)', 400);
  }
  return key;
}

async function present(session: PushBillSession, viewerId: string) {
  // The payer authorises a merchant payment; the fee they would be charged is disclosed up front.
  const fee = await quoteFee('MERCHANT_PAYMENT', session.amount);
  let bill = null;
  let billVerificationRequired = false;
  if (session.destinationKind === 'CONTROL_NUMBER') {
    try {
      const inquiry = await verifiedPushBillInquiry(session);
      if (inquiry) bill = await presentInquiry(inquiry);
      else billVerificationRequired = true;
    } catch (err) {
      if (!(err instanceof AppError) || !['PUSHBILL_TERMS_CHANGED', 'BILL_INQUIRY_NOT_FOUND'].includes(err.code)) throw err;
      billVerificationRequired = true;
    }
  }
  return {
    id: session.id,
    reference: session.reference,
    state: session.state,
    role: session.requesterId === viewerId ? 'REQUESTER' : 'PAYER',
    mode: session.mode,
    callPolicy: session.callPolicy,
    canReviewWithoutCall: !billVerificationRequired && (session.mode === 'STANDARD' || session.callPolicy === 'OPTIONAL') && session.state === 'PAYER_NOTIFIED',
    bill,
    billVerificationRequired,
    destination: {
      kind: session.destinationKind,
      label: session.destinationLabel,
    },
    amount: await displayMoney(session.amount, session.currencyCode),
    fee: await displayMoney(fee, session.currencyCode),
    total: await displayMoney(session.amount + fee, session.currencyCode),
    note: session.note,
    expiresAt: session.expiresAt,
    paidTransactionId: session.paymentTransactionId,
    createdAt: session.createdAt,
  };
}

pushBillRouter.post('/', async (req, res) => {
  const input = z
    .object({
      destinationKind: z.enum(['QR_CODE', 'MERCHANT_CODE', 'AGENT_NUMBER', 'CONTROL_NUMBER']),
      // CONTROL_NUMBER: the id of the verified bill inquiry (POST /v1/bills/inquiries).
      destination: z.string().trim().min(3).max(64),
      payerPhone: phone.optional(),
      payerUserId: z.string().uuid().optional(), // a member of one of your Circles
      amount: z.string().trim().min(1).max(20).optional(), // optional for fixed-amount bills
      note: z.string().trim().max(140).optional(),
      mode: z.enum(['LIVE', 'STANDARD']).default('LIVE'),
      validityHours: z.number().int().min(1).max(48).optional(),
    })
    .refine((v) => v.payerPhone || v.payerUserId, { message: 'Choose a payer by phone or from a Circle' })
    .parse(req.body);
  const minor = input.amount ? toMinorUnits(input.amount, await minorUnitsOf('TZS')) : undefined;
  if (minor !== undefined && minor <= 0n) throw new AppError('INVALID_AMOUNT', 'Enter a valid amount greater than zero', 400);
  const session = await createPushBill({
    requesterId: req.user!.id,
    destinationKind: input.destinationKind,
    destination: input.destination,
    payerPhone: input.payerPhone,
    payerUserId: input.payerUserId,
    amount: minor,
    note: input.note,
    mode: input.mode,
    validityHours: input.mode === 'STANDARD' ? input.validityHours : undefined,
    idempotencyKey: idempotencyKey(req),
  });
  // Vercel uses a serverless entrypoint, not the long-running outbox worker.
  // Attempt only this request's queued alerts, with a small bounded budget.
  // The durable outbox and in-app inbox remain intact on transport failure.
  if (session.state === 'PAYER_NOTIFIED') {
    await deliverDuePushNotifications(2, session.id, 2_500).catch(() => undefined);
  }
  res.status(201).json(await present(session, req.user!.id));
});

pushBillRouter.get('/', async (req, res) => {
  const { limit, before } = z
    .object({ limit: z.coerce.number().int().min(1).max(50).default(20), before: z.coerce.date().optional() })
    .parse(req.query);
  const items = await listPushBills(req.user!.id, before, limit);
  res.json({
    items: await Promise.all(items.map((s) => present(s, req.user!.id))),
    next: items.length === limit ? items[items.length - 1]!.createdAt : null,
  });
});

/** The payer's inbox of open requests (Standard and Live). */
pushBillRouter.get('/incoming', async (req, res) => {
  const items = await listIncomingPushBills(req.user!.id);
  res.json({ items: await Promise.all(items.map((s) => present(s, req.user!.id))) });
});

pushBillRouter.get('/:id', async (req, res) => {
  const session = await getPushBill(req.user!.id, String(req.params.id));
  res.json(await present(session, req.user!.id));
});

/** V2: payer reviews the verified details in app and proceeds to authorisation (call optional). */
pushBillRouter.post('/:id/review', async (req, res) => {
  res.json(await present(await reviewPushBill(req.user!.id, String(req.params.id)), req.user!.id));
});

/** Payer agrees to proceed to the call. */
pushBillRouter.post('/:id/accept', async (req, res) => {
  res.json(await present(await acceptPushBill(req.user!.id, String(req.params.id)), req.user!.id));
});

pushBillRouter.post('/:id/decline', async (req, res) => {
  res.json(await present(await declinePushBill(req.user!.id, String(req.params.id)), req.user!.id));
});

pushBillRouter.post('/:id/cancel', async (req, res) => {
  res.json(await present(await cancelPushBill(req.user!.id, String(req.params.id)), req.user!.id));
});

/** Either participant triggers the bridged cellular call once the payer accepted. */
pushBillRouter.post('/:id/call', async (req, res) => {
  const { session, providerCallId } = await requestCall(req.user!.id, String(req.params.id));
  res.json({ ...(await present(session, req.user!.id)), providerCallId });
});

pushBillRouter.post('/:id/confirm', async (req, res) => {
  const input = z
    .object({
      method: z.enum(['IN_APP', 'USSD']).default('IN_APP'),
      result: z.enum(['CONFIRMED', 'REJECTED', 'MISMATCH']),
    })
    .parse(req.body);
  res.json(await present(await confirmPushBill(req.user!.id, String(req.params.id), input.method, input.result), req.user!.id));
});

/** The only endpoint that can move money: payer's PIN + idempotency key, after the call. */
pushBillRouter.post('/:id/authorize', async (req, res) => {
  const input = z.object({ pin }).parse(req.body);
  const session = await authorisePushBill(req.user!.id, String(req.params.id), input.pin, idempotencyKey(req));
  res.json(await present(session, req.user!.id));
});
