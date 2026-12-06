import { CircleGoal, CircleMember, CircleWithdrawal, Prisma, Transaction } from '@prisma/client';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { assertWithinKycLimits } from '../kyc/kyc-limits';
import { AppError, PaymentRejectedError } from '../../lib/errors';
import { verifyPin } from '../../services/pin.service';
import { postLedgerLines } from '../../services/ledger.service';
import { newTransactionReference } from '../../lib/reference';
import { getOrCreateBusinessWallet, getOrCreateUserWallet } from '../../services/wallet.service';
import { assertCanSend, transferLines } from '../../services/payment.service';

/**
 * Funded Circle goals (MVP V2.0 §4, PDF §06–§07). SIMULATED custody only.
 *
 * A FUNDED goal owns a dedicated CIRCLE_GOAL wallet in the central ledger. Members move money
 * into it with their PIN after accepting the goal's rules; money leaves it only through a
 * withdrawal that satisfies the agreed release policy and is then authorised with the
 * requester's PIN. Nobody — including the creator — can withdraw unilaterally, and no member
 * ever sees or touches another member's personal wallet.
 *
 * Real pooled funds need an NBC arrangement and regulatory approval before production.
 */

type Db = Prisma.TransactionClient | typeof prisma;

export type ReleasePolicy = 'INDIVIDUAL_ALLOCATION' | 'JOINT_APPROVAL' | 'MAJORITY_APPROVAL' | 'DIRECT_PAYMENT';

const goalWalletCode = (goalId: string, currency: string) => `CIRCLE_GOAL_${goalId}_${currency}`;

/** Milestones the dashboard shows (PDF §06): 25 / 50 / 75 / 100 %. */
export const MILESTONES = [25, 50, 75, 100] as const;

// ─────────────────────── pure rules (unit-tested) ───────────────────────

/**
 * Approvals needed besides the requester:
 * - INDIVIDUAL_ALLOCATION: none (the member takes back their own confirmed money).
 * - JOINT_APPROVAL: every designated approver other than the requester.
 * - MAJORITY_APPROVAL / DIRECT_PAYMENT: a strict majority of active members, with the
 *   requester's request counting as one vote.
 */
export function approvalsRequired(policy: ReleasePolicy, activeMembers: number, otherDesignatedApprovers: number): number {
  switch (policy) {
    case 'INDIVIDUAL_ALLOCATION':
      return 0;
    case 'JOINT_APPROVAL':
      return otherDesignatedApprovers;
    case 'MAJORITY_APPROVAL':
    case 'DIRECT_PAYMENT':
      return Math.max(0, Math.floor(activeMembers / 2) + 1 - 1);
  }
}

/** Highest milestone reached by `confirmed` out of `target`. */
export function milestoneReached(confirmed: bigint, target: bigint): number {
  if (target <= 0n) return 0;
  const pct = Number((confirmed * 100n) / target);
  return [...MILESTONES].reverse().find((m) => pct >= m) ?? 0;
}

/** Plan periods elapsed since `start` (the current one included). */
export function periodsElapsed(frequency: 'ONCE' | 'WEEKLY' | 'MONTHLY' | null, start: Date, now: Date): number {
  if (!frequency || frequency === 'ONCE') return 1;
  if (frequency === 'WEEKLY') return Math.floor((now.getTime() - start.getTime()) / (7 * 86_400_000)) + 1;
  return (now.getUTCFullYear() - start.getUTCFullYear()) * 12 + (now.getUTCMonth() - start.getUTCMonth()) + 1;
}

// ─────────────────────── helpers ───────────────────────

async function event(db: Db, circleId: string, action: string, actorId: string | null, data?: Prisma.InputJsonValue) {
  await db.circleEvent.create({ data: { circleId, action, actorType: actorId ? 'USER' : 'SYSTEM', actorId, data } });
}

// Match the lifecycle service's lock order: circle first, then goal/request/wallet.
async function lockActiveCircle(tx: Prisma.TransactionClient, circleId: string) {
  await tx.$queryRawUnsafe('SELECT id FROM circles WHERE id = $1::uuid FOR UPDATE', circleId);
  const circle = await tx.circle.findUniqueOrThrow({ where: { id: circleId } });
  if (circle.status !== 'ACTIVE') throw new AppError('CIRCLE_ARCHIVED', 'This Circle is archived and read-only', 409);
}
async function assertGoalNotDisputed(tx: Prisma.TransactionClient, goalId: string) {
  const open = await tx.circleGoalDispute.count({ where: { goalId, status: 'OPEN' } });
  if (open) throw new AppError('GOAL_DISPUTED', 'This goal has an open dispute. New contributions and releases are paused until resolution.', 409);
}

// Caller holds the Circle lifecycle lock. Verify recorded payouts against the
// actual ledger, destination ownership and the remaining reserved balance.
async function inspectSettlementRecovery(tx: Prisma.TransactionClient, agreementId: string, goalId: string) {
  const a = await tx.circleSettlementAgreement.findFirstOrThrow({
    where: { id: agreementId, goalId }, include: { allocations: { include: {
      withdrawal: { include: { transaction: { include: { destinationWallet: true, ledgerEntries: true, reversedBy: true } } } },
    } } },
  });
  const goal = await tx.circleGoal.findUniqueOrThrow({ where: { id: goalId }, include: { wallet: true } });
  const review = (message: string): never => { throw new AppError('SETTLEMENT_REVIEW_REQUIRED', message, 409); };
  if (!goal.wallet || goal.wallet.currencyCode !== a.currencyCode || goal.policyVersion !== a.policyVersion ||
      goal.releasePolicy !== a.releasePolicy) review('Settlement wallet or policy requires reconciliation');
  const wallet = goal.wallet!;
  const roster = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
  if (roster.length !== a.allocations.length || roster.some(m => !a.allocations.some(x => x.userId === m.userId)) ||
      a.allocations.some(x => !x.acceptedAt || x.amount < 0n) ||
      a.allocations.reduce((sum, x) => sum + x.amount, 0n) !== a.balance) review('Settlement allocations or consent require reconciliation');
  let paid = 0n;
  const rows: { userId: string; amountMinor: string; state: string; withdrawalId: string | null; transactionId: string | null }[] = [];
  for (const x of a.allocations) {
    const w = x.withdrawal;
    let state = x.amount === 0n ? 'NO_PAYOUT' : 'NOT_REQUESTED';
    if (w) {
      if (x.amount <= 0n || w.goalId !== goalId || w.requesterId !== x.userId || w.amount !== x.amount ||
          w.currencyCode !== a.currencyCode || w.policy !== a.releasePolicy || w.destination !== 'MEMBER_WALLET') review('A linked withdrawal does not match its allocation');
      const attempt = await tx.transaction.findUnique({ where: { initiatorUserId_idempotencyKey: {
        initiatorUserId: x.userId, idempotencyKey: 'circle-release:' + w.id,
      } } });
      if (w.status === 'EXECUTED') {
        const t = w.transaction;
        if (!t || !attempt || attempt.id !== t.id || t.status !== 'SUCCESS' || t.reversedBy ||
            t.type !== 'CIRCLE_RELEASE' || t.sourceWalletId !== wallet.id || t.initiatorUserId !== x.userId ||
            t.amount !== x.amount || t.currencyCode !== a.currencyCode || t.fee !== 0n ||
            !t.destinationWallet || t.destinationWallet.userId !== x.userId ||
            t.destinationWallet.currencyCode !== a.currencyCode ||
            t.ledgerEntries.length !== 2 ||
            !t.ledgerEntries.some(e => e.walletId === wallet.id && e.currencyCode === a.currencyCode && e.amount === -x.amount) ||
            !t.ledgerEntries.some(e => e.walletId === t.destinationWalletId && e.currencyCode === a.currencyCode && e.amount === x.amount)) {
          review('A recorded settlement payout requires ledger reconciliation');
        }
        paid += x.amount;
        state = 'PAID';
      } else {
        if (w.transactionId) review('An earlier withdrawal attempt requires reconciliation before retrying');
        if (attempt) {
          const entries = await tx.ledgerEntry.count({ where: { transactionId: attempt.id } });
          if (attempt.status !== 'FAILED' || entries !== 0 || attempt.type !== 'CIRCLE_RELEASE' ||
              attempt.sourceWalletId !== wallet.id || attempt.amount !== x.amount ||
              attempt.currencyCode !== a.currencyCode || attempt.initiatorUserId !== x.userId ||
              !['REJECTED', 'CANCELLED'].includes(w.status)) {
            review('An earlier withdrawal attempt requires reconciliation before retrying');
          }
        }
        if (w.status === 'PENDING_APPROVAL') state = 'AWAITING_APPROVAL';
        else if (w.status === 'APPROVED') state = 'AWAITING_PIN';
        else if (w.status === 'REJECTED' || w.status === 'CANCELLED') state = 'RETRY_REQUEST';
        else review('Unknown settlement withdrawal state requires reconciliation');
      }
    }
    rows.push({ userId: x.userId, amountMinor: x.amount.toString(), state, withdrawalId: w?.id ?? null,
      transactionId: state === 'PAID' ? w!.transactionId : null });
  }
  const outstanding = a.balance - paid;
  const ledger = await tx.ledgerEntry.aggregate({ where: { walletId: wallet.id }, _sum: { amount: true } });
  const unresolved = await tx.transaction.count({ where: {
    OR: [{ sourceWalletId: wallet.id }, { destinationWalletId: wallet.id }], status: { notIn: ['SUCCESS', 'FAILED'] },
  } });
  if (outstanding < 0n || wallet.balance !== outstanding || (ledger._sum.amount ?? 0n) !== wallet.balance || unresolved) {
    review('Remaining settlement balance or unresolved transactions require reconciliation');
  }
  return { paidMinor: paid.toString(), outstandingMinor: outstanding.toString(), allocations: rows };
}

async function assertNoActiveSettlement(tx: Prisma.TransactionClient, goalId: string) {
  if (await tx.circleSettlementAgreement.count({ where: { goalId, status: { in: ['PROPOSED', 'AGREED'] } } })) {
    throw new AppError('SETTLEMENT_ACTIVE', 'This goal is reserved for a collective settlement', 409);
  }
}

async function activeMember(circleId: string, userId: string, db: Db = prisma): Promise<CircleMember> {
  const m = await db.circleMember.findUnique({ where: { circleId_userId: { circleId, userId } } });
  if (!m || m.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
  return m;
}

async function loadFundedGoal(goalId: string) {
  const goal = await prisma.circleGoal.findUnique({ where: { id: goalId }, include: { circle: true, wallet: true } });
  if (!goal) throw new AppError('GOAL_NOT_FOUND', 'Goal not found', 404);
  if (goal.funding !== 'FUNDED' || !goal.wallet || !goal.releasePolicy) {
    throw new AppError('GOAL_NOT_FUNDED', 'This goal only tracks commitments; it does not hold money', 409);
  }
  return goal as typeof goal & { wallet: NonNullable<typeof goal.wallet>; releasePolicy: ReleasePolicy };
}

async function hasAcceptedCurrentPolicy(goal: CircleGoal, userId: string): Promise<boolean> {
  const a = await prisma.circleGoalPolicyAcceptance.findUnique({
    where: { goalId_userId_policyVersion: { goalId: goal.id, userId, policyVersion: goal.policyVersion } },
  });
  return Boolean(a);
}

/** Money in the goal wallet not already promised to a pending or approved withdrawal. */
async function unreservedBalance(db: Db, goalId: string, walletBalance: bigint, excludeId?: string): Promise<bigint> {
  const reserved = await db.circleWithdrawal.aggregate({
    where: { goalId, status: { in: ['PENDING_APPROVAL', 'APPROVED'] }, ...(excludeId ? { id: { not: excludeId } } : {}) },
    _sum: { amount: true },
  });
  return walletBalance - (reserved._sum.amount ?? 0n);
}

/** A member's own confirmed money in the goal, net of what they already took out. */
export async function memberAllocation(goalId: string, memberId: string, userId: string, db: Db = prisma, excludeWithdrawalId?: string): Promise<bigint> {
  const [paidIn, takenOut] = await Promise.all([
    db.contributionRecord.aggregate({ where: { goalId, memberId, verification: 'PROVIDER_CONFIRMED' }, _sum: { amount: true } }),
    db.circleWithdrawal.aggregate({
      where: { goalId, requesterId: userId, status: { in: ['PENDING_APPROVAL', 'APPROVED', 'EXECUTED'] }, ...(excludeWithdrawalId ? { id: { not: excludeWithdrawalId } } : {}) },
      _sum: { amount: true },
    }),
  ]);
  return (paidIn._sum.amount ?? 0n) - (takenOut._sum.amount ?? 0n);
}

// ─────────────────────── goal setup ───────────────────────

export interface CreateFundedGoalInput {
  title: string;
  targetAmount: bigint;
  dueDate?: Date;
  expectedPerMember?: bigint;
  contributionModel?: 'EQUAL' | 'CUSTOM' | 'GROUP_LUMP_SUM';
  planPeriods?: number;
  commitments?: { userId: string; amount: bigint }[];
  frequency?: 'ONCE' | 'WEEKLY' | 'MONTHLY';
  releasePolicy: ReleasePolicy;
  /** JOINT_APPROVAL: the members who must approve releases. */
  approverUserIds?: string[];
}

export async function createFundedGoal(userId: string, circleId: string, input: CreateFundedGoalInput): Promise<CircleGoal> {
  const circle = await prisma.circle.findUnique({ where: { id: circleId } });
  if (!circle) throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
  if (circle.status !== 'ACTIVE') throw new AppError('CIRCLE_ARCHIVED', 'This Circle is archived and read-only', 409);
  const member = await activeMember(circleId, userId);
  if (member.role === 'MEMBER') throw new AppError('CIRCLE_FORBIDDEN', 'Only the Circle owner or an admin can create goals', 403);
  if (input.targetAmount <= 0n) throw new AppError('INVALID_AMOUNT', 'The goal target must be greater than zero', 400);

  const model = input.contributionModel ?? 'EQUAL';
  const commitments = input.commitments ?? [];
  if (model !== 'EQUAL' || input.planPeriods !== undefined || commitments.length) {
    if (!Number.isInteger(input.planPeriods) || input.planPeriods! < 1 || input.planPeriods! > 24 || !input.dueDate || input.dueDate <= new Date()) {
      throw new AppError('INVALID_PLAN', 'Choose a future due date and 1 to 24 contribution periods', 400);
    }
    if (model === 'GROUP_LUMP_SUM') {
      if (commitments.length || input.expectedPerMember !== undefined || input.frequency !== 'ONCE' || input.planPeriods !== 1) {
        throw new AppError('INVALID_PLAN', 'A group lump sum has one collective target and no individual commitments', 400);
      }
    } else {
      if (input.frequency !== 'MONTHLY') throw new AppError('INVALID_PLAN', 'Use monthly contributions for this plan', 400);
      const active = await prisma.circleMember.findMany({ where: { circleId, status: 'ACTIVE' }, select: { userId: true } });
      const ids = new Set(commitments.map(c => c.userId));
      if (ids.size !== commitments.length || ids.size !== active.length || active.some(m => !ids.has(m.userId))) {
        throw new AppError('INVALID_COMMITMENTS', 'Include every current active member exactly once', 400);
      }
      if (commitments.some(c => c.amount < 0n || c.amount > 999999999999999999n || c.amount % 100n !== 0n)) {
        throw new AppError('INVALID_COMMITMENTS', 'Commitments must be nonnegative whole shillings', 400);
      }
      if (model === 'EQUAL' && (!input.expectedPerMember || commitments.some(c => c.amount !== input.expectedPerMember))) {
        throw new AppError('INVALID_COMMITMENTS', 'Equal commitments must match the monthly amount', 400);
      }
      if (model === 'CUSTOM' && input.expectedPerMember !== undefined) throw new AppError('INVALID_PLAN', 'Custom plans use member-specific amounts', 400);
      const planned = commitments.reduce((sum, c) => sum + c.amount, 0n) * BigInt(input.planPeriods!);
      if (planned < input.targetAmount) throw new AppError('PLAN_BELOW_TARGET', 'The proposed commitments do not cover the goal target', 400);
    }
  }

  const approverIds = [...new Set(input.approverUserIds ?? [])];
  if (input.releasePolicy === 'JOINT_APPROVAL') {
    if (approverIds.length < 2) {
      throw new AppError('APPROVERS_REQUIRED', 'Joint approval needs at least two designated approvers', 400);
    }
    const valid = await prisma.circleMember.count({ where: { circleId, userId: { in: approverIds }, status: 'ACTIVE' } });
    if (valid !== approverIds.length) throw new AppError('APPROVER_NOT_MEMBER', 'Every approver must be an active member', 400);
  }

  return prisma.$transaction(async (tx) => {
    await lockActiveCircle(tx, circleId);
    const actor = await activeMember(circleId, userId, tx);
    if (actor.role === 'MEMBER') throw new AppError('CIRCLE_FORBIDDEN', 'Only organizers can create goals', 403);
    const currentMembers = await tx.circleMember.findMany({ where: { circleId, status: 'ACTIVE' }, select: { userId: true } });
    const pendingExits = await tx.circleExitRequest.count({ where: { circleId, status: 'PENDING_SETTLEMENT' } });
    if (pendingExits) throw new AppError('EXIT_SETTLEMENT_PENDING', 'Resolve pending member exits before creating a new funded goal', 409);
    const currentIds = new Set(currentMembers.map(m => m.userId));
    if (commitments.length && (commitments.length !== currentIds.size || commitments.some(c => !currentIds.has(c.userId)))) {
      throw new AppError('INVALID_COMMITMENTS', 'Membership changed. Refresh the contribution plan.', 409);
    }
    if (approverIds.some(id => !currentIds.has(id))) throw new AppError('APPROVER_NOT_MEMBER', 'Approver membership changed', 409);
    const goal = await tx.circleGoal.create({
      data: {
        circleId,
        title: input.title,
        targetAmount: input.targetAmount,
        dueDate: input.dueDate,
        expectedPerMember: input.expectedPerMember,
        contributionModel: model,
        planPeriods: input.planPeriods,
        frequency: input.frequency,
        funding: 'FUNDED',
        releasePolicy: input.releasePolicy,
      },
    });
    if (commitments.length) {
      await tx.circleGoalCommitment.createMany({ data: commitments.map(c => ({ goalId: goal.id, userId: c.userId, amount: c.amount })) });
    }
    const wallet = await tx.wallet.create({
      data: { kind: 'CIRCLE_GOAL', systemCode: goalWalletCode(goal.id, circle.currencyCode), currencyCode: circle.currencyCode },
    });
    if (input.releasePolicy === 'JOINT_APPROVAL') {
      await tx.circleGoalApprover.createMany({ data: approverIds.map((id) => ({ goalId: goal.id, userId: id })) });
    }
    // Creating the goal is the creator's acceptance of its rules; everyone else accepts explicitly.
    await tx.circleGoalPolicyAcceptance.create({ data: { goalId: goal.id, userId, policyVersion: 1 } });
    await event(tx, circleId, 'FUNDED_GOAL_CREATED', userId, { goalId: goal.id, releasePolicy: input.releasePolicy });
    return tx.circleGoal.update({ where: { id: goal.id }, data: { walletId: wallet.id } });
  }, TX_OPTIONS);
}

/** A member accepts the goal's current rules; required before contributing or withdrawing. */
export async function acceptGoalPolicy(userId: string, goalId: string, reviewedVersion?: number): Promise<void> {
  const goal = await loadFundedGoal(goalId);
  await prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const current = await tx.circleGoal.findUniqueOrThrow({ where: { id: goalId } });
    if (reviewedVersion !== undefined && reviewedVersion !== current.policyVersion) {
      throw new AppError('GOAL_POLICY_CHANGED', 'Review the latest goal rules before accepting', 409);
    }
    if (current.status === 'CANCELLED') throw new AppError('GOAL_CLOSED', 'This goal is closed', 409);
    if (await tx.circleGoalPolicyAcceptance.findUnique({ where: { goalId_userId_policyVersion: { goalId, userId, policyVersion: current.policyVersion } } })) return;
    await tx.circleGoalPolicyAcceptance.create({ data: { goalId, userId, policyVersion: current.policyVersion } });
    await event(tx, goal.circleId, 'GOAL_POLICY_ACCEPTED', userId, { goalId, policyVersion: current.policyVersion });
  }, TX_OPTIONS);
}

// ─────────────────────── contributions ───────────────────────

/**
 * Moves money from the member's wallet into the goal wallet (CIRCLE_CONTRIBUTION). Progress
 * counts only this confirmed money; commitments and self-reports are never mixed in.
 */
export async function contributeToGoal(
  userId: string, goalId: string, amount: bigint, pin: string, idempotencyKey: string,
): Promise<Transaction> {
  if (amount <= 0n) throw new AppError('INVALID_AMOUNT', 'Enter an amount greater than zero', 400);
  const goal = await loadFundedGoal(goalId);
  const member = await activeMember(goal.circleId, userId);
  if (!(await hasAcceptedCurrentPolicy(goal, userId))) {
    throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Accept the goal rules before contributing', 409);
  }
  await verifyPin(userId, pin);
  const user = await prisma.user.findUniqueOrThrow({ where: { id: userId } });
  assertCanSend(user);
  await assertWithinKycLimits(user, amount, `circle-contribution:${goal.id}:${idempotencyKey}`);
  const source = await getOrCreateUserWallet(prisma, userId, goal.wallet.currencyCode);
  const key = 'circle-contribution:' + goal.id + ':' + idempotencyKey;

  // Ledger posting, contribution attribution, goal progress and audit records commit together.
  // Serialize contributions for this goal, including retries after reaching the target.
  return prisma.$transaction(async (tx) => {
    await lockActiveCircle(tx, goal.circleId);
    await tx.$queryRawUnsafe('SELECT id FROM circle_goals WHERE id = $1::uuid FOR UPDATE', goal.id);
    const current = await tx.circleGoal.findUniqueOrThrow({ where: { id: goal.id } });
    const existing = await tx.transaction.findUnique({
      where: { initiatorUserId_idempotencyKey: { initiatorUserId: userId, idempotencyKey: key } },
    });
    if (existing) {
      if (existing.type !== 'CIRCLE_CONTRIBUTION' || existing.amount !== amount ||
          existing.destinationWalletId !== goal.wallet.id || existing.sourceWalletId !== source.id ||
          existing.currencyCode !== goal.wallet.currencyCode) {
        throw new AppError('IDEMPOTENCY_KEY_REUSED', 'This payment key was used for different details', 409);
      }
      if (existing.status === 'SUCCESS') {
        const record = await tx.contributionRecord.findUnique({ where: { transactionId: existing.id } });
        if (!record || record.goalId !== goal.id || record.memberId !== member.id || record.amount !== amount ||
            record.verification !== 'PROVIDER_CONFIRMED') {
          throw new AppError('CONTRIBUTION_REVIEW_REQUIRED', 'Earlier payment requires reconciliation', 409);
        }
      }
      return existing;
    }
    await assertGoalNotDisputed(tx, goal.id);
    await assertNoActiveSettlement(tx, goal.id);
    const pendingExit = await tx.circleExitRequest.findFirst({
      where: { circleId: goal.circleId, userId, status: 'PENDING_SETTLEMENT' },
    });
    if (pendingExit) throw new AppError('EXIT_SETTLEMENT_PENDING', 'Cancel your exit request before making new funded contributions', 409);
    if (current.status !== 'ACTIVE') throw new AppError('GOAL_CLOSED', 'This goal is no longer taking contributions', 409);
    const circle = await tx.circle.findUniqueOrThrow({ where: { id: goal.circleId } });
    if (circle.status !== 'ACTIVE') throw new AppError('CIRCLE_ARCHIVED', 'This Circle is archived', 409);
    const membership = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId: goal.circleId, userId } } });
    if (membership?.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
    const accepted = await tx.circleGoalPolicyAcceptance.findUnique({
      where: { goalId_userId_policyVersion: { goalId: goal.id, userId, policyVersion: current.policyVersion } },
    });
    if (!accepted) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Accept the current goal rules first', 409);
    const txn = await tx.transaction.create({ data: {
      reference: newTransactionReference(), type: 'CIRCLE_CONTRIBUTION', status: 'PROCESSING',
      initiatorUserId: userId, idempotencyKey: key, sourceWalletId: source.id,
      destinationWalletId: goal.wallet.id, amount, currencyCode: goal.wallet.currencyCode, fee: 0n,
      description: goal.circle.name + ': ' + goal.title,
      metadata: { circleId: goal.circleId, goalId: goal.id },
      events: { create: { fromStatus: null, toStatus: 'PROCESSING', actorType: 'USER', actorId: userId } },
    } });
    await postLedgerLines(tx, txn.id, transferLines(source.id, goal.wallet.id, amount, 0n, goal.wallet.id));
    const confirmed = await tx.transaction.update({ where: { id: txn.id }, data: {
      status: 'SUCCESS', completedAt: new Date(),
      events: { create: { fromStatus: 'PROCESSING', toStatus: 'SUCCESS', actorType: 'USER', actorId: userId } },
    } });
    await tx.contributionRecord.create({ data: {
      circleId: goal.circleId, goalId: goal.id, memberId: membership.id,
      amount, currencyCode: goal.wallet.currencyCode, source: 'PAYMENT_TRANSACTION',
      verification: 'PROVIDER_CONFIRMED', transactionId: txn.id,
    } });
    const total = await tx.contributionRecord.aggregate({
      where: { goalId: goal.id, verification: 'PROVIDER_CONFIRMED' }, _sum: { amount: true },
    });
    const after = total._sum.amount ?? 0n;
    const before = milestoneReached(after - amount, current.targetAmount);
    const now = milestoneReached(after, current.targetAmount);
    await event(tx, goal.circleId, 'CONTRIBUTION_CONFIRMED', userId, { goalId: goal.id, transactionId: txn.id });
    if (now > before) await event(tx, goal.circleId, 'MILESTONE_REACHED', null, { goalId: goal.id, milestone: now });
    if (now === 100) await tx.circleGoal.update({ where: { id: goal.id }, data: { status: 'ACHIEVED' } });
    return confirmed;
  }, TX_OPTIONS);
}

// ─────────────────────── withdrawals ───────────────────────

export interface RequestWithdrawalInput {
  amount: bigint;
  destination: 'MEMBER_WALLET' | 'MERCHANT';
  merchantCode?: string;
  reason?: string;
}

export async function requestWithdrawal(userId: string, goalId: string, input: RequestWithdrawalInput, settlementId?: string): Promise<CircleWithdrawal> {
  if (input.amount <= 0n) throw new AppError('INVALID_AMOUNT', 'Enter an amount greater than zero', 400);
  const goal = await loadFundedGoal(goalId);
  const member = await activeMember(goal.circleId, userId);
  if (!(await hasAcceptedCurrentPolicy(goal, userId))) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', "Accept the goal's withdrawal rules first", 409);
  const policy = goal.releasePolicy;
  if (policy === 'DIRECT_PAYMENT' && input.destination !== 'MERCHANT') throw new AppError('DIRECT_PAYMENT_ONLY', 'This goal only pays merchants directly', 400);
  if (policy === 'INDIVIDUAL_ALLOCATION' && input.destination !== 'MEMBER_WALLET') throw new AppError('OWN_WALLET_ONLY', 'Withdraw your allocation to your own wallet', 400);

  let businessId: string | undefined;
  if (input.destination === 'MERCHANT') {
    const business = input.merchantCode ? await prisma.business.findUnique({ where: { merchantCode: input.merchantCode.toUpperCase() } }) : null;
    if (!business || !business.isActive) throw new AppError('DESTINATION_NOT_FOUND', 'No active merchant uses this Lipa Namba', 404);
    businessId = business.id;
  }
  // Serialize membership and reservation decisions before computing the electorate.
  return prisma.$transaction(async (tx) => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    await assertGoalNotDisputed(tx, goal.id);
    const allocation = settlementId ? await tx.circleSettlementAllocation.findUnique({
      where: { agreementId_userId: { agreementId: settlementId, userId } },
      include: { agreement: true, withdrawal: true },
    }) : null;
    if (settlementId) {
      if (!allocation || allocation.agreement.goalId !== goal.id || !allocation.acceptedAt ||
          allocation.amount !== input.amount || input.destination !== 'MEMBER_WALLET' ||
          allocation.agreement.releasePolicy !== policy || allocation.agreement.policyVersion !== goal.policyVersion) {
        throw new AppError('SETTLEMENT_ALLOCATION_INVALID', 'No matching agreed allocation', 409);
      }
      if (allocation.withdrawal && ['PENDING_APPROVAL', 'APPROVED', 'EXECUTED'].includes(allocation.withdrawal.status)) return allocation.withdrawal;
      if (allocation.agreement.status !== 'AGREED') throw new AppError('SETTLEMENT_NOT_AGREED', 'All members must consent first', 409);
      await inspectSettlementRecovery(tx, allocation.agreementId, goal.id);
      if (allocation.withdrawal && !['REJECTED', 'CANCELLED'].includes(allocation.withdrawal.status)) throw new AppError('SETTLEMENT_REVIEW_REQUIRED', 'Earlier withdrawal requires reconciliation', 409);
      if (allocation.withdrawal) {
        const prior = await tx.transaction.findUnique({ where: { initiatorUserId_idempotencyKey: {
          initiatorUserId: userId, idempotencyKey: 'circle-release:' + allocation.withdrawal.id,
        } } });
        if (prior && prior.status !== 'FAILED') throw new AppError('SETTLEMENT_REVIEW_REQUIRED', 'Earlier payment requires reconciliation', 409);
      }
    } else await assertNoActiveSettlement(tx, goal.id);
    const currentGoal = await tx.circleGoal.findUniqueOrThrow({ where: { id: goal.id } });
    if (currentGoal.policyVersion !== goal.policyVersion || currentGoal.releasePolicy !== policy) {
      throw new AppError('GOAL_POLICY_CHANGED', 'Review the current goal rules', 409);
    }
    const active = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
    const designated = await tx.circleGoalApprover.findMany({ where: { goalId: goal.id, userId: { not: userId } } });
    const accepted = await tx.circleGoalPolicyAcceptance.findMany({ where: { goalId: goal.id, policyVersion: goal.policyVersion } });
    const acceptedIds = new Set(accepted.map(m => m.userId));
    const activeIds = new Set(active.map(m => m.userId));
    if (!acceptedIds.has(userId)) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Accept the current rules first', 409);
    const required = approvalsRequired(policy, active.length, designated.length);
    const eligible = policy === 'JOINT_APPROVAL'
      ? designated.filter(m => activeIds.has(m.userId) && acceptedIds.has(m.userId))
      : active.filter(m => m.userId !== userId && acceptedIds.has(m.userId));
    if ((policy === 'JOINT_APPROVAL' && required === 0) || eligible.length < required) {
      throw new AppError('APPROVERS_UNAVAILABLE', 'Required active members must accept the goal rules before requesting this release', 409);
    }
    const locked = await tx.$queryRawUnsafe<{ id: string; balance: bigint }[]>(
      'SELECT id::text AS "id", balance FROM wallets WHERE id = $1::uuid FOR UPDATE', goal.wallet.id,
    );
    if (locked.length !== 1) throw new AppError('GOAL_WALLET_NOT_FOUND', 'Goal wallet not found', 409);
    if ((await unreservedBalance(tx, goal.id, locked[0]!.balance)) < input.amount) {
      throw new AppError('GOAL_FUNDS_INSUFFICIENT', 'The goal does not have enough unreserved funds', 422);
    }
    if (policy === 'INDIVIDUAL_ALLOCATION' && (await memberAllocation(goal.id, member.id, userId, tx)) < input.amount) {
      throw new AppError('ALLOCATION_EXCEEDED', 'You can only withdraw your own confirmed contributions', 422);
    }
    const w = await tx.circleWithdrawal.create({ data: {
      goalId: goal.id, requesterId: userId, amount: input.amount, currencyCode: goal.wallet.currencyCode,
      destination: input.destination, businessId, reason: input.reason, policy, approvalsRequired: required,
      status: required === 0 ? 'APPROVED' : 'PENDING_APPROVAL', decidedAt: required === 0 ? new Date() : null,
    } });
    if (allocation) {
      await tx.circleSettlementAllocation.update({ where: { agreementId_userId: { agreementId: allocation.agreementId, userId } }, data: { withdrawalId: w.id } });
      await event(tx, goal.circleId, 'SETTLEMENT_WITHDRAWAL_LINKED', userId, { agreementId: allocation.agreementId, withdrawalId: w.id });
    }
    await event(tx, goal.circleId, 'WITHDRAWAL_REQUESTED', userId, { goalId: goal.id, withdrawalId: w.id, approvalsRequired: required });
    if (required > 0) {
      const voters = policy === 'JOINT_APPROVAL'
        ? await tx.circleGoalApprover.findMany({ where: { goalId: goal.id, userId: { not: userId } }, select: { userId: true } })
        : await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE', userId: { not: userId } }, select: { userId: true } });
      await tx.notification.createMany({ data: voters.map((v) => ({
        userId: v.userId, channel: 'IN_APP' as const, title: goal.circle.name + ': approval needed',
        body: 'A member asked to release funds from "' + goal.title + '". Open SurePesa to approve or reject.',
        data: { circleId: goal.circleId, goalId: goal.id, withdrawalId: w.id },
      })) });
    }
    return w;
  }, TX_OPTIONS);
}

/** An eligible member approves or rejects a pending withdrawal. One vote each; never your own. */
export async function decideWithdrawal(userId: string, withdrawalId: string, decision: 'APPROVE' | 'REJECT'): Promise<CircleWithdrawal> {
  const found = await prisma.circleWithdrawal.findUnique({ where: { id: withdrawalId }, include: { goal: true } });
  if (!found) throw new AppError('WITHDRAWAL_NOT_FOUND', 'Withdrawal request not found', 404);
  await activeMember(found.goal.circleId, userId);
  return prisma.$transaction(async (tx) => {
    await lockActiveCircle(tx, found.goal.circleId);
    const w = await tx.circleWithdrawal.findUniqueOrThrow({ where: { id: withdrawalId }, include: { goal: true } });
    await activeMember(w.goal.circleId, userId, tx);
    if (w.requesterId === userId) throw new AppError('SELF_APPROVAL', 'You cannot approve your own request', 403);
    if (w.status !== 'PENDING_APPROVAL') throw new AppError('WITHDRAWAL_NOT_PENDING', 'This request is no longer awaiting approval', 409);
    const acceptance = await tx.circleGoalPolicyAcceptance.findUnique({
      where: { goalId_userId_policyVersion: { goalId: w.goalId, userId, policyVersion: w.goal.policyVersion } },
    });
    if (!acceptance) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Accept the current goal rules before voting', 409);
    if (w.policy === 'JOINT_APPROVAL') {
      const designated = await tx.circleGoalApprover.findUnique({ where: { goalId_userId: { goalId: w.goalId, userId } } });
      if (!designated) throw new AppError('NOT_AN_APPROVER', 'Only designated approvers can decide this request', 403);
    }
    try {
      await tx.circleWithdrawalApproval.create({ data: { withdrawalId, approverId: userId, decision } });
    } catch (err) {
      if (err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002') {
        throw new AppError('ALREADY_VOTED', 'You already decided this request', 409);
      }
      throw err;
    }
    const votes = await tx.circleWithdrawalApproval.groupBy({ by: ['decision'], where: { withdrawalId }, _count: true });
    const approvals = votes.find((v) => v.decision === 'APPROVE')?._count ?? 0;
    const rejections = votes.find((v) => v.decision === 'REJECT')?._count ?? 0;

    const eligible =
      w.policy === 'JOINT_APPROVAL'
        ? await tx.circleGoalApprover.count({ where: { goalId: w.goalId, userId: { not: w.requesterId } } })
        : await tx.circleMember.count({ where: { circleId: w.goal.circleId, status: 'ACTIVE', userId: { not: w.requesterId } } });

    let status: CircleWithdrawal['status'] = 'PENDING_APPROVAL';
    if (approvals >= w.approvalsRequired) status = 'APPROVED';
    else if (w.policy === 'JOINT_APPROVAL' ? rejections > 0 : eligible - rejections < w.approvalsRequired) status = 'REJECTED';

    // Guarded update: two racing votes cannot both flip the status.
    const { count } = await tx.circleWithdrawal.updateMany({
      where: { id: withdrawalId, status: 'PENDING_APPROVAL' },
      data: { status, decidedAt: status === 'PENDING_APPROVAL' ? null : new Date() },
    });
    if (count !== 1) throw new AppError('WITHDRAWAL_NOT_PENDING', 'This request changed; refresh and try again', 409);
    await event(tx, w.goal.circleId, `WITHDRAWAL_${decision === 'APPROVE' ? 'APPROVED_BY' : 'REJECTED_BY'}`, userId, { withdrawalId });
    if (status !== 'PENDING_APPROVAL') {
      await event(tx, w.goal.circleId, `WITHDRAWAL_${status}`, null, { withdrawalId });
      await tx.notification.create({
        data: {
          userId: w.requesterId,
          channel: 'IN_APP',
          title: status === 'APPROVED' ? 'Withdrawal approved' : 'Withdrawal rejected',
          body:
            status === 'APPROVED'
              ? `Your request from "${w.goal.title}" was approved. Authorise it with your PIN to release the funds.`
              : `Your request from "${w.goal.title}" was not approved.`,
          data: { withdrawalId },
        },
      });
    }
    return tx.circleWithdrawal.findUniqueOrThrow({ where: { id: withdrawalId } });
  }, TX_OPTIONS);
}

/**
 * Releases an APPROVED withdrawal. Approval never bypasses payment authorisation: the
 * requester still enters their PIN. The idempotency key is fixed per withdrawal, so a
 * double tap or retry can never release twice.
 */
/**
 * Executes an internal simulated release atomically. The conditional withdrawal claim,
 * transaction row, ledger posting and final state commit together. Cancellation cannot race it.
 */
export async function executeWithdrawal(userId: string, withdrawalId: string, pin: string): Promise<CircleWithdrawal> {
  const w = await prisma.circleWithdrawal.findUnique({ where: { id: withdrawalId } });
  if (!w || w.requesterId !== userId) throw new AppError('WITHDRAWAL_NOT_FOUND', 'Withdrawal request not found', 404);
  if (w.status === 'EXECUTED') return w;
  if (w.status !== 'APPROVED') throw new AppError('WITHDRAWAL_NOT_APPROVED', 'This request has not been approved', 409);
  await verifyPin(userId, pin);
  const goal = await loadFundedGoal(w.goalId);
  await activeMember(goal.circleId, userId);
  assertCanSend(await prisma.user.findUniqueOrThrow({ where: { id: userId } }));
  if (!(await hasAcceptedCurrentPolicy(goal, userId))) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Accept the current withdrawal rules first', 409);
  if (w.destination === 'MERCHANT') {
    const business = w.businessId ? await prisma.business.findUnique({ where: { id: w.businessId } }) : null;
    if (!business?.isActive) throw new AppError('DESTINATION_NOT_FOUND', 'Merchant is unavailable', 409);
  }
  const destination = w.destination === 'MERCHANT'
    ? await getOrCreateBusinessWallet(prisma, w.businessId!, w.currencyCode)
    : await getOrCreateUserWallet(prisma, userId, w.currencyCode);
  const idempotencyKey = 'circle-release:' + w.id;

  return prisma.$transaction(async (tx) => {
    await lockActiveCircle(tx, goal.circleId);
    await assertGoalNotDisputed(tx, goal.id);
    const linked = await tx.circleSettlementAllocation.findUnique({ where: { withdrawalId: w.id }, include: { agreement: true } });
    if (linked) {
      if (linked.agreement.status !== 'AGREED' || linked.agreement.goalId !== goal.id ||
          linked.userId !== userId || linked.amount !== w.amount || !linked.acceptedAt ||
          linked.agreement.policyVersion !== goal.policyVersion || linked.agreement.releasePolicy !== goal.releasePolicy ||
          w.policy !== goal.releasePolicy || w.destination !== 'MEMBER_WALLET' || linked.agreement.currencyCode !== w.currencyCode) {
        throw new AppError('SETTLEMENT_ALLOCATION_INVALID', 'Settlement terms require review', 409);
      }
      await inspectSettlementRecovery(tx, linked.agreementId, goal.id);
      const roster = await tx.circleSettlementAllocation.findMany({ where: { agreementId: linked.agreementId } });
      const active = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
      if (roster.some(a => !a.acceptedAt) || active.length !== roster.length || active.some(m => !roster.some(a => a.userId === m.userId))) {
        throw new AppError('SETTLEMENT_ROSTER_CHANGED', 'Settlement membership or consent requires review', 409);
      }
    } else await assertNoActiveSettlement(tx, goal.id);
    // Competing execution/cancellation requests serialize on this conditional row update.
    const claim = await tx.circleWithdrawal.updateMany({
      where: { id: w.id, requesterId: userId, status: 'APPROVED' }, data: { status: 'EXECUTED' },
    });
    if (claim.count !== 1) {
      const current = await tx.circleWithdrawal.findUniqueOrThrow({ where: { id: w.id } });
      if (current.status === 'EXECUTED' && current.transactionId) return current;
      throw new AppError('WITHDRAWAL_NOT_APPROVED', 'Withdrawal status changed; refresh and try again', 409);
    }
    const member = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId: goal.circleId, userId } } });
    if (member?.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
    const accepted = await tx.circleGoalPolicyAcceptance.findUnique({
      where: { goalId_userId_policyVersion: { goalId: goal.id, userId, policyVersion: goal.policyVersion } },
    });
    if (!accepted) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Accept the current withdrawal rules first', 409);

    // Keep other pending/approved reservations protected when this request is paid.
    const locked = await tx.$queryRawUnsafe<{ id: string; balance: bigint }[]>(
      'SELECT id::text AS "id", balance FROM wallets WHERE id = $1::uuid FOR UPDATE', goal.wallet.id,
    );
    if (locked.length !== 1) throw new AppError('GOAL_WALLET_NOT_FOUND', 'Goal wallet not found', 409);
    if ((await unreservedBalance(tx, goal.id, locked[0]!.balance, w.id)) < w.amount) {
      throw new AppError('GOAL_FUNDS_INSUFFICIENT', 'Other requests have reserved these funds', 409);
    }
    if (w.policy === 'INDIVIDUAL_ALLOCATION' && (await memberAllocation(goal.id, member.id, userId, tx, w.id)) < w.amount) {
      throw new AppError('ALLOCATION_EXCEEDED', 'This request exceeds your remaining confirmed allocation', 409);
    }

    const existing = await tx.transaction.findUnique({
      where: { initiatorUserId_idempotencyKey: { initiatorUserId: userId, idempotencyKey } },
    });
    if (existing && (existing.type !== 'CIRCLE_RELEASE' || existing.sourceWalletId !== goal.wallet.id ||
      existing.destinationWalletId !== destination.id || existing.amount !== w.amount ||
      existing.currencyCode !== w.currencyCode || existing.status !== 'SUCCESS')) {
      throw new AppError('RELEASE_REVIEW_REQUIRED', 'An earlier release attempt needs reconciliation before continuing', 409);
    }

    let txn = existing;
    if (!txn) {
      txn = await tx.transaction.create({ data: {
        reference: newTransactionReference(), type: 'CIRCLE_RELEASE', status: 'PROCESSING',
        initiatorUserId: userId, idempotencyKey, sourceWalletId: goal.wallet.id, destinationWalletId: destination.id,
        amount: w.amount, currencyCode: w.currencyCode, fee: 0n,
        description: goal.circle.name + ': release from ' + goal.title,
        metadata: { circleId: goal.circleId, goalId: goal.id, withdrawalId: w.id },
        events: { create: { fromStatus: null, toStatus: 'PROCESSING', actorType: 'USER', actorId: userId } },
      } });
      if (w.destination === 'MERCHANT') {
        await tx.$queryRaw`SELECT id FROM businesses WHERE id = ${w.businessId!}::uuid FOR UPDATE`;
        const merchant = await tx.business.findUnique({ where: { id: w.businessId! }, select: { isActive: true } });
        if (!merchant?.isActive) throw new PaymentRejectedError('MERCHANT_UNAVAILABLE', 'This merchant cannot accept payments');
      }
      await postLedgerLines(tx, txn.id, transferLines(goal.wallet.id, destination.id, w.amount, 0n, destination.id));
      txn = await tx.transaction.update({ where: { id: txn.id }, data: {
        status: 'SUCCESS', completedAt: new Date(),
        events: { create: { fromStatus: 'PROCESSING', toStatus: 'SUCCESS', actorType: 'USER', actorId: userId } },
      } });
    }
    const done = await tx.circleWithdrawal.update({
      where: { id: w.id }, data: { transactionId: txn.id, executedAt: new Date() },
    });
    await event(tx, goal.circleId, 'WITHDRAWAL_EXECUTED', userId, { withdrawalId: w.id, transactionId: txn.id });
    if (linked) {
      const verified = await inspectSettlementRecovery(tx, linked.agreementId, goal.id);
      if (verified.outstandingMinor === '0') {
        await tx.circleSettlementAgreement.update({ where: { id: linked.agreementId }, data: { status: 'COMPLETED', completedAt: new Date() } });
        // Preserve achieved status; a settled unfinished goal no longer accepts deposits.
        await tx.circleGoal.updateMany({ where: { id: goal.id, status: 'ACTIVE' }, data: { status: 'CANCELLED' } });
        await event(tx, goal.circleId, 'SETTLEMENT_COMPLETED', userId, { goalId: goal.id, agreementId: linked.agreementId });
      }
    }
    return done;
  }, TX_OPTIONS);
}

export async function cancelWithdrawal(userId: string, withdrawalId: string): Promise<CircleWithdrawal> {
  const w = await prisma.circleWithdrawal.findUnique({ where: { id: withdrawalId }, include: { goal: true } });
  if (!w || w.requesterId !== userId) throw new AppError('WITHDRAWAL_NOT_FOUND', 'Withdrawal request not found', 404);
  return prisma.$transaction(async (tx) => {
    await lockActiveCircle(tx, w.goal.circleId);
    await activeMember(w.goal.circleId, userId, tx);
    const payment = await tx.transaction.findUnique({ where: { initiatorUserId_idempotencyKey: {
      initiatorUserId: userId, idempotencyKey: 'circle-release:' + w.id,
    } } });
    if (payment && payment.status !== 'FAILED') throw new AppError('RELEASE_REVIEW_REQUIRED', 'An earlier payment must be reconciled before cancellation', 409);
    const { count } = await tx.circleWithdrawal.updateMany({
      where: { id: withdrawalId, requesterId: userId, status: { in: ['PENDING_APPROVAL', 'APPROVED'] } },
      data: { status: 'CANCELLED', decidedAt: new Date() },
    });
    if (count !== 1) throw new AppError('WITHDRAWAL_NOT_CANCELLABLE', 'This request can no longer be cancelled', 409);
    await event(tx, w.goal.circleId, 'WITHDRAWAL_CANCELLED', userId, { withdrawalId });
    return tx.circleWithdrawal.findUniqueOrThrow({ where: { id: withdrawalId } });
  }, TX_OPTIONS);
}

// ─────────────────────── dashboard ───────────────────────

/** Goal dashboard: confirmed balance, milestones, paid / due / missed per member, withdrawals. */
/** Goal disputes are member initiated; the Circle lock serializes holds with ledger writes.
 * Withdrawal of a complaint is not a settlement agreement and moves no money.
 */
export async function raiseGoalDispute(userId: string, goalId: string, reason: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const accepted = await tx.circleGoalPolicyAcceptance.findUnique({
      where: { goalId_userId_policyVersion: { goalId, userId, policyVersion: goal.policyVersion } },
    });
    if (!accepted) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'Only a member who accepted the goal rules can register a financial dispute', 403);
    const existing = await tx.circleGoalDispute.findFirst({ where: { goalId, raisedById: userId, status: 'OPEN' } });
    if (existing) return existing;
    const dispute = await tx.circleGoalDispute.create({ data: { goalId, raisedById: userId, reason } });
    await event(tx, goal.circleId, 'GOAL_DISPUTE_OPENED', userId, { goalId, disputeId: dispute.id });
    const members = await tx.circleMember.findMany({
      where: { circleId: goal.circleId, status: 'ACTIVE', userId: { not: userId } }, select: { userId: true },
    });
    if (members.length) await tx.notification.createMany({ data: members.map(m => ({
      userId: m.userId, channel: 'IN_APP' as const, title: 'Goal dispute opened',
      body: 'Financial movements for this goal are paused. Review the dispute before proceeding.',
      data: { circleId: goal.circleId, goalId, disputeId: dispute.id },
    })) });
    return dispute;
  }, TX_OPTIONS);
}

export async function listGoalDisputes(userId: string, goalId: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.circleGoalDispute.findMany({ where: { goalId }, orderBy: { createdAt: 'desc' }, include: { resolutions: { orderBy: { createdAt: 'desc' }, include: { consents: true } } } });
}

export async function withdrawGoalDispute(userId: string, goalId: string, disputeId: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const dispute = await tx.circleGoalDispute.findFirst({ where: { id: disputeId, goalId, raisedById: userId } });
    if (!dispute) throw new AppError('DISPUTE_NOT_FOUND', 'Dispute not found', 404);
    if (dispute.status === 'WITHDRAWN') return dispute;
    if (dispute.status !== 'OPEN') throw new AppError('DISPUTE_NOT_OPEN', 'This dispute is no longer open', 409);
    await tx.circleDisputeResolution.updateMany({ where: { disputeId, cancelledAt: null, acceptedAt: null }, data: { cancelledAt: new Date() } });
    const result = await tx.circleGoalDispute.update({
      where: { id: dispute.id }, data: { status: 'WITHDRAWN', resolvedAt: new Date() },
    });
    await event(tx, goal.circleId, 'GOAL_DISPUTE_WITHDRAWN', userId, { goalId, disputeId });
    return result;
  }, TX_OPTIONS);
}

/** Unanimous consent of every active Circle member is required. Written terms are
 * immutable and do not authorize any money movement or change withdrawal policy.
 * All resolution changes serialize on the same Circle lock as financial operations.
 */
export async function proposeDisputeResolution(userId: string, goalId: string, disputeId: string, terms: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  const text = terms.trim();
  if (!text || text.length > 2000) throw new AppError('INVALID_RESOLUTION_TERMS', 'Enter resolution terms (1 to 2000 characters)', 400);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const dispute = await tx.circleGoalDispute.findFirst({ where: { id: disputeId, goalId, status: 'OPEN' } });
    if (!dispute) throw new AppError('DISPUTE_NOT_OPEN', 'No open dispute found', 409);
    const pending = await tx.circleDisputeResolution.findFirst({ where: { disputeId, acceptedAt: null, cancelledAt: null }, include: { consents: true } });
    if (pending) {
      if (pending.proposedBy === userId && pending.terms === text) return pending;
      throw new AppError('RESOLUTION_PENDING', 'Cancel or decide the existing proposal before creating another', 409);
    }
    const members = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
    if (!members.some(m => m.userId === dispute.raisedById)) throw new AppError('DISPUTE_REVIEW_REQUIRED', 'Dispute member is unavailable; reconciliation required', 409);
    const proposal = await tx.circleDisputeResolution.create({
      data: { disputeId, proposedBy: userId, terms: text, consents: { create: members.map(m => ({ userId: m.userId })) } },
      include: { consents: true },
    });
    await event(tx, goal.circleId, 'DISPUTE_RESOLUTION_PROPOSED', userId, { goalId, disputeId, resolutionId: proposal.id });
    await tx.notification.createMany({ data: members.map(m => ({
      userId: m.userId, channel: 'IN_APP' as const, title: 'Review dispute resolution',
      body: 'A written resolution is available. Every required member must explicitly consent. No money is moved by consent.',
      data: { circleId: goal.circleId, goalId, disputeId, resolutionId: proposal.id },
    })) });
    return proposal;
  }, TX_OPTIONS);
}

export async function decideDisputeResolution(userId: string, goalId: string, disputeId: string, resolutionId: string, decision: 'ACCEPT' | 'REJECT') {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const dispute = await tx.circleGoalDispute.findFirst({ where: { id: disputeId, goalId } });
    const proposal = await tx.circleDisputeResolution.findFirst({ where: { id: resolutionId, disputeId }, include: { consents: true } });
    if (!dispute || !proposal || !proposal.consents.some(v => v.userId === userId)) throw new AppError('RESOLUTION_NOT_FOUND', 'Resolution not found', 404);
    if (proposal.acceptedAt && decision === 'ACCEPT') return proposal;
    if (proposal.cancelledAt && decision === 'REJECT') return proposal;
    if (dispute.status !== 'OPEN' || proposal.acceptedAt || proposal.cancelledAt) throw new AppError('RESOLUTION_NOT_PENDING', 'This proposal is no longer pending', 409);
    const members = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
    const electorate = new Set(proposal.consents.map(v => v.userId));
    if (members.length !== electorate.size || members.some(m => !electorate.has(m.userId))) throw new AppError('RESOLUTION_ROSTER_CHANGED', 'Membership changed; review a new resolution proposal', 409);
    const now = new Date();
    if (decision === 'REJECT') {
      await tx.circleDisputeResolution.update({ where: { id: resolutionId }, data: { cancelledAt: now } });
      await event(tx, goal.circleId, 'DISPUTE_RESOLUTION_REJECTED', userId, { goalId, disputeId, resolutionId });
    } else {
      const recorded = await tx.circleDisputeConsent.updateMany({ where: { resolutionId, userId, acceptedAt: null }, data: { acceptedAt: now } });
      if (recorded.count) await event(tx, goal.circleId, 'DISPUTE_RESOLUTION_CONSENTED', userId, { goalId, disputeId, resolutionId });
      const remaining = await tx.circleDisputeConsent.count({ where: { resolutionId, acceptedAt: null } });
      if (!remaining) {
        await tx.circleDisputeResolution.update({ where: { id: resolutionId }, data: { acceptedAt: now } });
        await tx.circleGoalDispute.update({ where: { id: disputeId }, data: { status: 'RESOLVED', resolvedAt: now } });
        await event(tx, goal.circleId, 'GOAL_DISPUTE_RESOLVED', userId, { goalId, disputeId, resolutionId });
      }
    }
    return tx.circleDisputeResolution.findUniqueOrThrow({ where: { id: resolutionId }, include: { consents: true } });
  }, TX_OPTIONS);
}

/** Full-balance settlement for collective personal-wallet release policies only.
 * No debit occurs during proposal or consent. Ordinary financial movements remain
 * blocked until a linked withdrawal execution path is implemented.
 */
export async function proposeCollectiveSettlement(userId: string, goalId: string, reason: string, allocations: { userId: string; amount: bigint }[]) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  if (goal.releasePolicy !== 'JOINT_APPROVAL' && goal.releasePolicy !== 'MAJORITY_APPROVAL') {
    throw new AppError('SETTLEMENT_POLICY_UNSUPPORTED', 'Use individual allocation or direct merchant payment under the existing goal rules', 409);
  }
  const details = reason.trim();
  if (!details || details.length > 1000 || !allocations.length || allocations.length > 500 ||
      allocations.some(a => a.amount < 0n || a.amount > 999999999999999999n || a.amount % 100n !== 0n) ||
      new Set(allocations.map(a => a.userId)).size !== allocations.length) {
    throw new AppError('INVALID_SETTLEMENT', 'Provide one valid whole-shilling allocation per active member and a reason', 400);
  }
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    await assertGoalNotDisputed(tx, goalId);
    await assertNoActiveSettlement(tx, goalId);
    const current = await tx.circleGoal.findUniqueOrThrow({ where: { id: goalId } });
    if (current.policyVersion !== goal.policyVersion || current.releasePolicy !== goal.releasePolicy || current.walletId !== goal.wallet.id) {
      throw new AppError('GOAL_POLICY_CHANGED', 'Review the current goal rules', 409);
    }
    const members = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
    const ids = new Set(allocations.map(a => a.userId));
    if (members.length < 2 || members.length !== ids.size || members.some(m => !ids.has(m.userId))) {
      throw new AppError('INVALID_SETTLEMENT_ROSTER', 'Include every active member, even members receiving zero', 409);
    }
    const accepted = await tx.circleGoalPolicyAcceptance.findMany({ where: { goalId, policyVersion: current.policyVersion }, select: { userId: true } });
    const acceptedIds = new Set(accepted.map(m => m.userId));
    if (members.some(m => !acceptedIds.has(m.userId))) throw new AppError('GOAL_POLICY_NOT_ACCEPTED', 'All active members must accept the current goal rules first', 409);
    const pending = await tx.circleWithdrawal.count({ where: { goalId, status: { in: ['PENDING_APPROVAL', 'APPROVED'] } } });
    if (pending) throw new AppError('WITHDRAWALS_PENDING', 'Resolve existing withdrawal requests before proposing settlement', 409);
    const unresolved = await tx.transaction.count({ where: {
      OR: [{ sourceWalletId: goal.wallet.id }, { destinationWalletId: goal.wallet.id }],
      status: { notIn: ['SUCCESS', 'FAILED'] },
    } });
    if (unresolved) throw new AppError('SETTLEMENT_REVIEW_REQUIRED', 'Reconcile unresolved wallet transactions first', 409);
    const wallet = await tx.wallet.findUniqueOrThrow({ where: { id: goal.wallet.id } });
    if (wallet.balance <= 0n || allocations.reduce((sum, a) => sum + a.amount, 0n) !== wallet.balance) {
      throw new AppError('SETTLEMENT_BALANCE_MISMATCH', 'Allocations must equal the entire confirmed goal balance', 409);
    }
    const agreement = await tx.circleSettlementAgreement.create({
      data: { goalId, proposedById: userId, balance: wallet.balance, currencyCode: wallet.currencyCode,
        policyVersion: current.policyVersion, releasePolicy: goal.releasePolicy, reason: details,
        allocations: { create: allocations.map(a => ({ userId: a.userId, amount: a.amount })) } },
      include: { allocations: true },
    });
    await event(tx, goal.circleId, 'SETTLEMENT_PROPOSED', userId, { goalId, agreementId: agreement.id });
    await tx.notification.createMany({ data: members.map(m => ({
      userId: m.userId, channel: 'IN_APP' as const, title: 'Collective settlement proposal',
      body: 'Review every allocation before consenting. No payment is authorized by consent.',
      data: { circleId: goal.circleId, goalId, agreementId: agreement.id },
    })) });
    return agreement;
  }, TX_OPTIONS);
}

export async function decideCollectiveSettlement(userId: string, goalId: string, agreementId: string, decision: 'ACCEPT' | 'REJECT') {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const agreement = await tx.circleSettlementAgreement.findFirst({ where: { id: agreementId, goalId }, include: { allocations: true } });
    if (!agreement || !agreement.allocations.some(a => a.userId === userId)) throw new AppError('SETTLEMENT_NOT_FOUND', 'Settlement not found', 404);
    if (agreement.status === 'AGREED' && decision === 'ACCEPT') return agreement;
    if (agreement.status === 'CANCELLED' && decision === 'REJECT') return agreement;
    if (agreement.status !== 'PROPOSED') throw new AppError('SETTLEMENT_NOT_PENDING', 'This agreement is no longer pending', 409);
    const now = new Date();
    if (decision === 'REJECT') {
      await tx.circleSettlementAgreement.update({ where: { id: agreementId }, data: { status: 'CANCELLED', cancelledAt: now } });
      await event(tx, goal.circleId, 'SETTLEMENT_REJECTED', userId, { goalId, agreementId });
    } else {
      await assertGoalNotDisputed(tx, goalId);
      const current = await tx.circleGoal.findUniqueOrThrow({ where: { id: goalId } });
      const wallet = await tx.wallet.findUniqueOrThrow({ where: { id: goal.wallet.id } });
      const members = await tx.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, select: { userId: true } });
      const ids = new Set(agreement.allocations.map(a => a.userId));
      if (members.length !== ids.size || members.some(m => !ids.has(m.userId)) ||
          current.policyVersion !== agreement.policyVersion || current.releasePolicy !== agreement.releasePolicy ||
          current.walletId !== wallet.id || wallet.balance !== agreement.balance || wallet.currencyCode !== agreement.currencyCode) {
        throw new AppError('SETTLEMENT_TERMS_CHANGED', 'Reject this proposal and create a new agreement with current terms', 409);
      }
      const recorded = await tx.circleSettlementAllocation.updateMany({ where: { agreementId, userId, acceptedAt: null }, data: { acceptedAt: now } });
      if (recorded.count) await event(tx, goal.circleId, 'SETTLEMENT_CONSENTED', userId, { goalId, agreementId });
      if (!(await tx.circleSettlementAllocation.count({ where: { agreementId, acceptedAt: null } }))) {
        await tx.circleSettlementAgreement.update({ where: { id: agreementId }, data: { status: 'AGREED', agreedAt: now } });
        await event(tx, goal.circleId, 'SETTLEMENT_AGREED', userId, { goalId, agreementId });
      }
    }
    return tx.circleSettlementAgreement.findUniqueOrThrow({ where: { id: agreementId }, include: { allocations: true } });
  }, TX_OPTIONS);
}

/** The recipient requests only their own fixed allocation through ordinary approvals. */
export async function requestSettlementWithdrawal(userId: string, goalId: string, agreementId: string) {
  const allocation = await prisma.circleSettlementAllocation.findUnique({
    where: { agreementId_userId: { agreementId, userId } }, include: { agreement: true },
  });
  if (!allocation || allocation.agreement.goalId !== goalId || allocation.amount <= 0n) {
    throw new AppError('SETTLEMENT_ALLOCATION_INVALID', 'No positive allocation for you', 404);
  }
  return requestWithdrawal(userId, goalId, { amount: allocation.amount, destination: 'MEMBER_WALLET', reason: 'Collective settlement ' + agreementId }, agreementId);
}

export async function getSettlementRecovery(userId: string, goalId: string, agreementId: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const agreement = await tx.circleSettlementAgreement.findFirst({ where: { id: agreementId, goalId, status: 'AGREED' } });
    if (!agreement) throw new AppError('SETTLEMENT_NOT_AGREED', 'No active agreed settlement', 409);
    let recovery: Awaited<ReturnType<typeof inspectSettlementRecovery>>;
    try {
      recovery = await inspectSettlementRecovery(tx, agreementId, goalId);
    } catch (err) {
      if (!(err instanceof AppError) || err.code !== 'SETTLEMENT_REVIEW_REQUIRED') throw err;
      return { canResume: false, reviewRequired: true, reviewReason: err.message,
        paidMinor: null, outstandingMinor: null, allocations: [] };
    }
    const disputed = await tx.circleGoalDispute.count({ where: { goalId, status: 'OPEN' } }) > 0;
    return { ...recovery, disputed, canResume: !disputed, reviewRequired: false };
  }, TX_OPTIONS);
}

/** Member request for human reconciliation. No financial state is changed. */
export async function requestSettlementEscalation(userId: string, goalId: string, agreementId: string, reason: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const a = await tx.circleSettlementAgreement.findFirst({ where: { id: agreementId, goalId }, include: { allocations: true } });
    if (!a || !a.allocations.some(row => row.userId === userId)) throw new AppError('SETTLEMENT_NOT_FOUND', 'Settlement not found', 404);
    const existing = await tx.circleSettlementEscalation.findUnique({ where: { agreementId_requestedById: { agreementId, requestedById: userId } } });
    if (existing) return existing;
    if (a.status !== 'AGREED') throw new AppError('SETTLEMENT_NOT_AGREED', 'Only outstanding agreed settlements can be escalated', 409);
    const entry = await tx.circleSettlementEscalation.create({ data: { agreementId, requestedById: userId, reason } });
    await event(tx, goal.circleId, 'SETTLEMENT_RECONCILIATION_REQUESTED', userId, { goalId, agreementId, escalationId: entry.id });
    return entry;
  }, TX_OPTIONS);
}

export async function listCollectiveSettlements(userId: string, goalId: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.circleSettlementAgreement.findMany({
    where: { goalId }, orderBy: { createdAt: 'desc' },
    include: { allocations: { include: { withdrawal: true } }, escalations: { where: { requestedById: userId }, select: { id: true, createdAt: true } } },
  });
}

/** Before any payout, every member retains the right to stop an agreed settlement.
 * After a payout, the remaining agreement stays reserved for reconciliation.
 */
export async function cancelAgreedSettlement(userId: string, goalId: string, agreementId: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  return prisma.$transaction(async tx => {
    await lockActiveCircle(tx, goal.circleId);
    await activeMember(goal.circleId, userId, tx);
    const a = await tx.circleSettlementAgreement.findFirst({ where: { id: agreementId, goalId }, include: { allocations: { include: { withdrawal: true } } } });
    if (!a || !a.allocations.some(row => row.userId === userId)) throw new AppError('SETTLEMENT_NOT_FOUND', 'Settlement not found', 404);
    if (a.status === 'CANCELLED') return a;
    if (a.status !== 'AGREED') throw new AppError('SETTLEMENT_NOT_AGREED', 'Only an agreed settlement can be stopped here', 409);
    const wallet = await tx.wallet.findUniqueOrThrow({ where: { id: goal.wallet.id } });
    if (wallet.balance !== a.balance || wallet.currencyCode !== a.currencyCode) throw new AppError('SETTLEMENT_REVIEW_REQUIRED', 'Settlement balance changed; reconciliation required', 409);
    const unresolved = await tx.transaction.count({ where: {
      OR: [{ sourceWalletId: wallet.id }, { destinationWalletId: wallet.id }], status: { notIn: ['SUCCESS', 'FAILED'] },
    } });
    if (unresolved) throw new AppError('SETTLEMENT_REVIEW_REQUIRED', 'Reconcile unresolved transactions before cancelling', 409);
    for (const row of a.allocations) {
      const w = row.withdrawal;
      if (!w) continue;
      if (w.status === 'EXECUTED' || w.transactionId) throw new AppError('SETTLEMENT_PARTIALLY_PAID', 'A payment already exists; remaining funds must stay reserved', 409);
      const payment = await tx.transaction.findUnique({ where: { initiatorUserId_idempotencyKey: {
        initiatorUserId: w.requesterId, idempotencyKey: 'circle-release:' + w.id,
      } } });
      if (payment && payment.status !== 'FAILED') throw new AppError('SETTLEMENT_REVIEW_REQUIRED', 'Earlier payment requires reconciliation', 409);
      if (w.status === 'PENDING_APPROVAL' || w.status === 'APPROVED') {
        await tx.circleWithdrawal.update({ where: { id: w.id }, data: { status: 'CANCELLED', decidedAt: new Date() } });
        await event(tx, goal.circleId, 'WITHDRAWAL_CANCELLED_FOR_SETTLEMENT', userId, { withdrawalId: w.id, agreementId });
      }
    }
    await tx.circleSettlementAgreement.update({ where: { id: agreementId }, data: { status: 'CANCELLED', cancelledAt: new Date() } });
    await event(tx, goal.circleId, 'SETTLEMENT_CANCELLED_BEFORE_PAYMENT', userId, { goalId, agreementId });
    return tx.circleSettlementAgreement.findUniqueOrThrow({ where: { id: agreementId }, include: { allocations: { include: { withdrawal: true } } } });
  }, TX_OPTIONS);
}

export async function getGoalFunding(userId: string, goalId: string) {
  const goal = await loadFundedGoal(goalId);
  await activeMember(goal.circleId, userId);
  const [members, contributions, withdrawals, approvers, accepted, commitments, openDisputeCount, activeSettlement] = await Promise.all([
    prisma.circleMember.findMany({ where: { circleId: goal.circleId, status: 'ACTIVE' }, include: { user: { include: { profile: true } } } }),
    prisma.contributionRecord.groupBy({ by: ['memberId'], where: { goalId, verification: 'PROVIDER_CONFIRMED' }, _sum: { amount: true } }),
    prisma.circleWithdrawal.findMany({ where: { goalId }, orderBy: { createdAt: 'desc' }, include: { approvals: true, business: { select: { tradingName: true, merchantCode: true } }, settlementAllocation: { select: { agreementId: true } } } }),
    prisma.circleGoalApprover.findMany({ where: { goalId }, select: { userId: true } }),
    prisma.circleGoalPolicyAcceptance.findMany({ where: { goalId, policyVersion: goal.policyVersion }, select: { userId: true } }),
    prisma.circleGoalCommitment.findMany({ where: { goalId } }),
    prisma.circleGoalDispute.count({ where: { goalId, status: 'OPEN' } }),
    prisma.circleSettlementAgreement.findFirst({ where: { goalId, status: { in: ['PROPOSED', 'AGREED'] } }, select: { id: true, status: true } }),
  ]);
  const paidBy = new Map(contributions.map((c) => [c.memberId, c._sum.amount ?? 0n]));
  const confirmed = [...paidBy.values()].reduce((a, b) => a + b, 0n);
  const now = new Date();
  const periods = Math.max(0, Math.min(goal.planPeriods ?? Number.MAX_SAFE_INTEGER, periodsElapsed(goal.frequency, goal.createdAt, now)));
  const plannedBy = new Map(commitments.map(c => [c.userId, c.amount]));
  const acceptedSet = new Set(accepted.map((a) => a.userId));

  return {
    goal,
    balance: goal.wallet.balance,
    openDisputeCount,
    activeSettlement,
    confirmedContributions: confirmed,
    remaining: goal.targetAmount > confirmed ? goal.targetAmount - confirmed : 0n,
    milestone: milestoneReached(confirmed, goal.targetAmount),
    approverUserIds: approvers.map((a) => a.userId),
    members: members.map((m) => {
      const paid = paidBy.get(m.id) ?? 0n;
      const commitment = goal.contributionModel === 'GROUP_LUMP_SUM' ? null :
        plannedBy.get(m.userId) ?? (goal.planPeriods == null ? goal.expectedPerMember : null);
      const expectedToDate = commitment != null ? commitment * BigInt(periods) : null;
      const expectedBeforeThisPeriod = commitment != null ? commitment * BigInt(Math.max(0, periods - 1)) : null;
      return {
        userId: m.userId,
        name: m.user.profile ? `${m.user.profile.firstName} ${m.user.profile.lastName}`.trim() : null,
        acceptedPolicy: acceptedSet.has(m.userId),
        commitment,
        paid,
        due: expectedToDate != null && expectedToDate > paid ? expectedToDate - paid : 0n,
        missed: expectedBeforeThisPeriod != null && expectedBeforeThisPeriod > paid ? expectedBeforeThisPeriod - paid : 0n,
      };
    }),
    withdrawals,
  };
}
