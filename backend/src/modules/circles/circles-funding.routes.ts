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
  raiseGoalDispute,
  listGoalDisputes,
  withdrawGoalDispute,
  proposeDisputeResolution,
  decideDisputeResolution,
  proposeCollectiveSettlement,
  decideCollectiveSettlement,
  listCollectiveSettlements,
  cancelAgreedSettlement,
  requestSettlementWithdrawal,
  getSettlementRecovery,
  requestSettlementEscalation,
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

const presentWithdrawal = (w: CircleWithdrawal & { settlementAllocation?: { agreementId: string } | null; approvals?: { approverId: string; decision: string }[]; business?: { tradingName: string; merchantCode: string | null } | null }) => ({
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
  settlementAgreementId: w.settlementAllocation?.agreementId ?? null,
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
  const input = z.object({ policyVersion: z.number().int().positive() }).parse(req.body);
  await acceptGoalPolicy(req.user!.id, z.string().uuid().parse(req.params.goalId), input.policyVersion);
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
    openDisputeCount: f.openDisputeCount,
    disputed: f.openDisputeCount > 0,
    settlementReserved: f.activeSettlement !== null,
    activeSettlement: f.activeSettlement,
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

circlesFundingRouter.get('/goals/:goalId/disputes', async (req, res) => {
  res.json({ items: await listGoalDisputes(req.user!.id, z.string().uuid().parse(req.params.goalId)) });
});
circlesFundingRouter.post('/goals/:goalId/disputes', async (req, res) => {
  const input = z.object({ reason: z.string().trim().min(1).max(1000) }).parse(req.body);
  res.status(201).json(await raiseGoalDispute(req.user!.id, z.string().uuid().parse(req.params.goalId), input.reason));
});
circlesFundingRouter.post('/goals/:goalId/disputes/:disputeId/withdraw', async (req, res) => {
  res.json(await withdrawGoalDispute(req.user!.id, z.string().uuid().parse(req.params.goalId), z.string().uuid().parse(req.params.disputeId)));
});
circlesFundingRouter.post('/goals/:goalId/disputes/:disputeId/resolutions', async (req, res) => {
  const input = z.object({ terms: z.string().trim().min(1).max(2000) }).parse(req.body);
  res.status(201).json(await proposeDisputeResolution(req.user!.id, z.string().uuid().parse(req.params.goalId), z.string().uuid().parse(req.params.disputeId), input.terms));
});
circlesFundingRouter.post('/goals/:goalId/disputes/:disputeId/resolutions/:resolutionId/decide', async (req, res) => {
  const input = z.object({ decision: z.enum(['ACCEPT', 'REJECT']) }).parse(req.body);
  res.json(await decideDisputeResolution(req.user!.id, z.string().uuid().parse(req.params.goalId), z.string().uuid().parse(req.params.disputeId), z.string().uuid().parse(req.params.resolutionId), input.decision));
});

// Serialize minor-unit BigInts explicitly, including nested withdrawal summaries.
const presentSettlement = (a: Awaited<ReturnType<typeof listCollectiveSettlements>>[number] | Awaited<ReturnType<typeof proposeCollectiveSettlement>>) => ({
  id: a.id, goalId: a.goalId, proposedById: a.proposedById, status: a.status,
  balanceMinor: a.balance.toString(), currencyCode: a.currencyCode,
  policyVersion: a.policyVersion, releasePolicy: a.releasePolicy, reason: a.reason,
  createdAt: a.createdAt, agreedAt: a.agreedAt, completedAt: a.completedAt, cancelledAt: a.cancelledAt,
  escalations: 'escalations' in a ? a.escalations : [],
  allocations: a.allocations.map(row => ({
    userId: row.userId, amountMinor: row.amount.toString(), acceptedAt: row.acceptedAt,
    withdrawalId: row.withdrawalId,
    withdrawal: 'withdrawal' in row && row.withdrawal ? presentWithdrawal(row.withdrawal as CircleWithdrawal) : null,
  })),
});

circlesFundingRouter.get('/goals/:goalId/settlements', async (req, res) => {
  res.json({ items: (await listCollectiveSettlements(req.user!.id, z.string().uuid().parse(req.params.goalId))).map(presentSettlement) });
});
circlesFundingRouter.post('/goals/:goalId/settlements', async (req, res) => {
  const input = z.object({
    reason: z.string().trim().min(1).max(1000),
    allocations: z.array(z.object({ userId: z.string().uuid(), amount: z.string().regex(/^(0|[1-9]\d{0,17})$/) })).min(2).max(500),
  }).parse(req.body);
  const a = await proposeCollectiveSettlement(req.user!.id, z.string().uuid().parse(req.params.goalId),
    input.reason, input.allocations.map(row => ({ userId: row.userId, amount: BigInt(row.amount) })));
  res.status(201).json(presentSettlement(a));
});
circlesFundingRouter.post('/goals/:goalId/settlements/:agreementId/decide', async (req, res) => {
  const input = z.object({ decision: z.enum(['ACCEPT', 'REJECT']) }).parse(req.body);
  res.json(presentSettlement(await decideCollectiveSettlement(req.user!.id, z.string().uuid().parse(req.params.goalId),
    z.string().uuid().parse(req.params.agreementId), input.decision)));
});
circlesFundingRouter.post('/goals/:goalId/settlements/:agreementId/cancel', async (req, res) => {
  res.json(presentSettlement(await cancelAgreedSettlement(req.user!.id, z.string().uuid().parse(req.params.goalId),
    z.string().uuid().parse(req.params.agreementId))));
});
circlesFundingRouter.post('/goals/:goalId/settlements/:agreementId/escalations', async (req, res) => {
  const input = z.object({ reason: z.string().trim().min(1).max(1000) }).parse(req.body);
  const entry = await requestSettlementEscalation(req.user!.id, z.string().uuid().parse(req.params.goalId),
    z.string().uuid().parse(req.params.agreementId), input.reason);
  res.json({ id: entry.id, createdAt: entry.createdAt });
});
circlesFundingRouter.get('/goals/:goalId/settlements/:agreementId/recovery', async (req, res) => {
  res.json(await getSettlementRecovery(req.user!.id, z.string().uuid().parse(req.params.goalId),
    z.string().uuid().parse(req.params.agreementId)));
});
circlesFundingRouter.post('/goals/:goalId/settlements/:agreementId/withdrawal', async (req, res) => {
  res.json(presentWithdrawal(await requestSettlementWithdrawal(req.user!.id, z.string().uuid().parse(req.params.goalId),
    z.string().uuid().parse(req.params.agreementId))));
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
