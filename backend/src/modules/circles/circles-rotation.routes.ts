import { Request, Router } from 'express';
import { CircleRotation, Transaction } from '@prisma/client';
import { z } from 'zod';
import { AppError } from '../../lib/errors';
import {
  acceptRotation,
  cancelRotation,
  createRotation,
  findRotationByPayNumber,
  getRotation,
  listRotations,
  payRotation,
  remindRotation,
} from './circles-rotation.service';

/**
 * Rotating savings (vikoba) inside a Circle. Mounted inside circlesRouter (auth on).
 * Amounts are minor-unit strings, like the rest of /v1/circles.
 *
 *   POST /:id/rotations                    organiser proposes amount, frequency, start and order
 *   GET  /:id/rotations                    the Circle's rotations
 *   GET  /rotations/:rid                   pot, order, rounds, who paid and who still owes
 *   GET  /rotations/by-number/:payNumber   find the pot by its lipa namba (members only)
 *   POST /rotations/:rid/accept            a member in the order accepts the rules
 *   POST /rotations/:rid/cancel            organiser, only before it starts
 *   POST /rotations/:rid/remind            organiser nudges members who have not agreed / paid (once a day)
 *   POST /rotations/:rid/pay               PIN + Idempotency-Key; pays this round, may trigger the payout
 */
export const circlesRotationRouter = Router();

const uuid = z.string().uuid();
const pin = z.string().regex(/^\d{4,6}$/, 'Enter your 4 to 6 digit PIN');

function idempotencyKey(req: Request): string {
  const key = req.header('idempotency-key');
  if (!key || key.length < 8 || key.length > 100) {
    throw new AppError('IDEMPOTENCY_KEY_REQUIRED', 'Send a unique Idempotency-Key header (8–100 characters)', 400);
  }
  return key;
}

const presentRotation = (r: CircleRotation) => ({
  id: r.id,
  circleId: r.circleId,
  payNumber: r.payNumber,
  status: r.status,
  contributionMinor: r.contributionAmount.toString(),
  currencyCode: r.currencyCode,
  frequency: r.frequency,
  startDate: r.startDate.toISOString().slice(0, 10),
  currentRound: r.currentRound,
});

const presentTxn = (t: Transaction) => ({
  transactionId: t.id,
  reference: t.reference,
  status: t.status,
  amountMinor: t.amount.toString(),
});

circlesRotationRouter.post('/:id/rotations', async (req, res) => {
  const input = z.object({
    contributionAmount: z.string().regex(/^[1-9]\d{0,17}$/, 'Enter a valid amount'),
    frequency: z.enum(['WEEKLY', 'MONTHLY']),
    startDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use YYYY-MM-DD'),
    order: z.array(uuid).min(2).max(30),
  }).parse(req.body);
  const rotation = await createRotation(req.user!.id, uuid.parse(req.params.id), {
    contributionAmount: BigInt(input.contributionAmount),
    frequency: input.frequency,
    startDate: new Date(`${input.startDate}T00:00:00.000Z`),
    order: input.order,
  });
  res.status(201).json(presentRotation(rotation));
});

circlesRotationRouter.get('/:id/rotations', async (req, res) => {
  res.json({ items: await listRotations(req.user!.id, uuid.parse(req.params.id)) });
});

circlesRotationRouter.get('/rotations/by-number/:payNumber', async (req, res) => {
  const payNumber = z.string().regex(/^\d{8}$/, 'A pay number has 8 digits').parse(req.params.payNumber);
  res.json(await findRotationByPayNumber(req.user!.id, payNumber));
});

circlesRotationRouter.get('/rotations/:rid', async (req, res) => {
  res.json(await getRotation(req.user!.id, uuid.parse(req.params.rid)));
});

circlesRotationRouter.post('/rotations/:rid/accept', async (req, res) => {
  res.json(presentRotation(await acceptRotation(req.user!.id, uuid.parse(req.params.rid))));
});

circlesRotationRouter.post('/rotations/:rid/cancel', async (req, res) => {
  res.json(presentRotation(await cancelRotation(req.user!.id, uuid.parse(req.params.rid))));
});

circlesRotationRouter.post('/rotations/:rid/remind', async (req, res) => {
  res.json(await remindRotation(req.user!.id, uuid.parse(req.params.rid)));
});

circlesRotationRouter.post('/rotations/:rid/pay', async (req, res) => {
  const input = z.object({ pin }).parse(req.body);
  const result = await payRotation(req.user!.id, uuid.parse(req.params.rid), input.pin, idempotencyKey(req));
  res.status(201).json({ ...presentTxn(result.transaction), payout: result.payout ? presentTxn(result.payout) : null });
});
