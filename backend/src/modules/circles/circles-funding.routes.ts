import { Request, Router } from 'express';
import { CircleWithdrawal } from '@prisma/client';
import { z } from 'zod';
import { AppError } from '../../lib/errors';
import {
  acceptGoalPolicy,
  cancelWithdrawal,
  contributeToGoal,
  createFundedGoal,
  decideWithdrawal,
  executeWithdrawal,
  getGoalFunding,
  requestWithdrawal,
} from './circles-funding.service';

/**
 * Funded Circle goals (MVP V2.0, simulated custody). Mounted inside circlesRouter (auth on).
 * Amounts are minor-unit strings, like the rest of /v1/circles.
 *
 *   POST /:id/funded-goals                       create (owner/admin), with release policy
 *   POST /goals/:goalId/accept-policy            member accepts the rules
 *   POST /goals/:goalId/contribute               PIN + Idempotency-Key
 *   GET  /goals/:goalId/funding                  dashboard: balance, milestones, paid/due/missed
 *   POST /goals/:goalId/withdrawals              request a release
 *   POST /withdrawals/:wid/approve | /reject     vote
 *   POST /withdrawals/:wid/execute               requester authorises with PIN
 *   POST /withdrawals/:wid/cancel
 */
export const circlesFundingRouter = Router();

const amount = z.string().regex(/^[1-9]\d{0,17}$/, 'Enter a valid amount');
const pin = z.string().regex(/^\d{4,6}$/, 'Enter your 4 to 6 digit PIN');

function idempotencyKey(req: Request): string {
  const key = req.header('idempotency-key');
  if (!key || key.length < 8 || key.length > 100) {
    throw new AppError('IDEMPOTENCY_KEY_REQUIRED', 'Send a unique Idempotency-Key header (8–100 characters)', 400);
  }
  return key;
}

const presentWithdrawal = (w: CircleWithdrawal & { approvals?: { approverId: string; decision: string }[]; business?: { tradingName: string; merchantCode: string | null } | null }) => ({
  id: w.id,
  goalId: w.goalId,
  requesterId: w.requesterId,
  amountMinor: w.amount.toString(),
  currencyCode: w.currencyCode,
  destination: w.destination,
  merchant: w.business ? { name: w.business.tradingName, code: w.business.merchantCode } : null,
  reason: w.reason,
  status: w.status,
  policy: w.policy,
  approvalsRequired: w.approvalsRequired,
  votes: w.approvals?.map((a) => ({ userId: a.approverId, decision: a.decision })),
  transactionId: w.transactionId,
  createdAt: w.createdAt,
  executedAt: w.executedAt,
});

circlesFundingRouter.post('/:id/funded-goals', async (req, res) => {
  const input = z
    .object({
      title: z.string().trim().min(2).max(120),
      targetAmount: amount,
      dueDate: z.string().date().optional(),
      expectedPerMember: amount.optional(),
      contributionModel: z.enum(['EQUAL', 'CUSTOM', 'GROUP_LUMP_SUM']).optional(),
      planPeriods: z.number().int().min(1).max(24).optional(),
      commitments: z.array(z.object({
        userId: z.string().uuid(),
        amount: z.string().regex(/^(0|[1-9]\d{0,17})$/),
      })).max(500).optional(),
      frequency: z.enum(['ONCE', 'WEEKLY', 'MONTHLY']).optional(),
      releasePolicy: z.enum(['INDIVIDUAL_ALLOCATION', 'JOINT_APPROVAL', 'MAJORITY_APPROVAL', 'DIRECT_PAYMENT']),
      approverUserIds: z.array(z.string().uuid()).max(20).optional(),
    })
    .parse(req.body);
  const goal = await createFundedGoal(req.user!.id, String(req.params.id), {
    ...input,
    targetAmount: BigInt(input.targetAmount),
    dueDate: input.dueDate ? new Date(`${input.dueDate}T00:00:00.000Z`) : undefined,
    expectedPerMember: input.expectedPerMember ? BigInt(input.expectedPerMember) : undefined,
    commitments: input.commitments?.map(c => ({ userId: c.userId, amount: BigInt(c.amount) })),
  });
  res.status(201).json({
    id: goal.id,
    title: goal.title,
    funding: goal.funding,
    releasePolicy: goal.releasePolicy,
    policyVersion: goal.policyVersion,
    targetAmountMinor: goal.targetAmount.toString(),
    status: goal.status,
  });
});

circlesFundingRouter.post('/goals/:goalId/accept-policy', async (req, res) => {
  await acceptGoalPolicy(req.user!.id, String(req.params.goalId));
  res.json({ accepted: true });
});

circlesFundingRouter.post('/goals/:goalId/contribute', async (req, res) => {
  const input = z.object({ amount, pin }).parse(req.body);
  const txn = await contributeToGoal(req.user!.id, String(req.params.goalId), BigInt(input.amount), input.pin, idempotencyKey(req));
  res.status(txn.status === 'SUCCESS' ? 201 : 422).json({
    transactionId: txn.id,
    reference: txn.reference,
    status: txn.status,
    amountMinor: txn.amount.toString(),
    failureReason: txn.failureReason,
  });
});

circlesFundingRouter.get('/goals/:goalId/funding', async (req, res) => {
  const f = await getGoalFunding(req.user!.id, String(req.params.goalId));
  res.json({
    goalId: f.goal.id,
    title: f.goal.title,
    status: f.goal.status,
    releasePolicy: f.goal.releasePolicy,
    policyVersion: f.goal.policyVersion,
    currencyCode: f.goal.wallet.currencyCode,
    targetAmountMinor: f.goal.targetAmount.toString(),
    contributionModel: f.goal.contributionModel,
    planPeriods: f.goal.planPeriods,
    frequency: f.goal.frequency,
    dueDate: f.goal.dueDate,
    balanceMinor: f.balance.toString(),
    confirmedContributionsMinor: f.confirmedContributions.toString(),
    remainingMinor: f.remaining.toString(),
    milestone: f.milestone,
    approverUserIds: f.approverUserIds,
    members: f.members.map((m) => ({
      userId: m.userId,
      name: m.name,
      acceptedPolicy: m.acceptedPolicy,
      commitmentMinor: m.commitment?.toString() ?? null,
      paidMinor: m.paid.toString(),
      dueMinor: m.due.toString(),
      missedMinor: m.missed.toString(),
    })),
    withdrawals: f.withdrawals.map(presentWithdrawal),
  });
});

circlesFundingRouter.post('/goals/:goalId/withdrawals', async (req, res) => {
  const input = z
    .object({
      amount,
      destination: z.enum(['MEMBER_WALLET', 'MERCHANT']),
      merchantCode: z.string().trim().min(3).max(20).optional(),
      reason: z.string().trim().max(240).optional(),
    })
    .parse(req.body);
  const w = await requestWithdrawal(req.user!.id, String(req.params.goalId), { ...input, amount: BigInt(input.amount) });
  res.status(201).json(presentWithdrawal(w));
});

circlesFundingRouter.post('/withdrawals/:wid/approve', async (req, res) => {
  res.json(presentWithdrawal(await decideWithdrawal(req.user!.id, String(req.params.wid), 'APPROVE')));
});

circlesFundingRouter.post('/withdrawals/:wid/reject', async (req, res) => {
  res.json(presentWithdrawal(await decideWithdrawal(req.user!.id, String(req.params.wid), 'REJECT')));
});

circlesFundingRouter.post('/withdrawals/:wid/execute', async (req, res) => {
  const input = z.object({ pin }).parse(req.body);
  res.json(presentWithdrawal(await executeWithdrawal(req.user!.id, String(req.params.wid), input.pin)));
});

circlesFundingRouter.post('/withdrawals/:wid/cancel', async (req, res) => {
  res.json(presentWithdrawal(await cancelWithdrawal(req.user!.id, String(req.params.wid))));
});
