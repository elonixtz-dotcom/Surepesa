import {
  Circle,
  CircleGoal,
  CircleInvitation,
  CircleMember,
  ContributionRecord,
  Prisma,
} from '@prisma/client';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { newCircleInviteToken, newCircleReference } from '../../lib/reference';
import { assertNotInOpenRotation } from './circles-rotation.service';

/**
 * CircleGoalMonitor (blueprint §8): Circles track goals and contributions around a shared
 * purpose. They are monitoring and coordination tools only — this module NEVER moves,
 * holds or controls members' money. A contribution is PROVIDER_CONFIRMED only when it is
 * backed by a completed SurePesa transaction executed by that member; everything else is
 * self-reported and stays UNVERIFIED.
 */

export const CIRCLE_INVITE_TTL_MS = 7 * 24 * 60 * 60_000; // 7 days

type Db = Prisma.TransactionClient | typeof prisma;

// ─────────────────────── helpers ───────────────────────

async function recordEvent(
  db: Db,
  circleId: string,
  action: string,
  actor: { type: 'USER' | 'SYSTEM'; id?: string | null },
  data?: Prisma.InputJsonValue,
): Promise<void> {
  await db.circleEvent.create({
    data: { circleId, action, actorType: actor.type, actorId: actor.id ?? null, data },
  });
}

async function loadCircle(id: string): Promise<Circle> {
  const circle = await prisma.circle.findUnique({ where: { id } });
  if (!circle) throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
  return circle;
}

/** Loads the caller's ACTIVE membership, or hides the circle's existence. */
async function requireMember(circleId: string, userId: string): Promise<CircleMember> {
  const member = await prisma.circleMember.findUnique({
    where: { circleId_userId: { circleId, userId } },
  });
  if (!member || member.status !== 'ACTIVE') {
    throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
  }
  return member;
}

function requireOrganiser(member: CircleMember): void {
  if (member.role === 'MEMBER') {
    throw new AppError('CIRCLE_FORBIDDEN', 'Only the Circle owner or an admin can do this', 403);
  }
}

function assertActive(circle: Circle): void {
  if (circle.status !== 'ACTIVE') {
    throw new AppError('CIRCLE_ARCHIVED', 'This Circle is archived and read-only', 409);
  }
}

// Lifecycle changes must not strand pooled funds or silently alter an approval electorate.
async function lockCircleLifecycle(tx: Prisma.TransactionClient, circleId: string) {
  await tx.$queryRawUnsafe('SELECT id FROM circles WHERE id = $1::uuid FOR UPDATE', circleId);
  return tx.circle.findUniqueOrThrow({ where: { id: circleId } });
}

async function assertNoUnsettledGoalFunds(tx: Prisma.TransactionClient, circleId: string) {
  const goals = await tx.circleGoal.findMany({
    where: { circleId, funding: 'FUNDED' },
    select: { id: true, walletId: true },
  });
  const ids = goals.map(g => g.id);
  if (await tx.circleSettlementAgreement.count({ where: { goalId: { in: ids }, status: { in: ['PROPOSED', 'AGREED'] } } })) {
    throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Complete or safely cancel active collective settlements before changing membership or archiving', 409);
  }
  if (await tx.circleGoalDispute.count({ where: { goalId: { in: ids }, status: 'OPEN' } })) {
    throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Resolve open financial disputes before changing membership or archiving', 409);
  }
  const walletIds = goals.flatMap(g => g.walletId ? [g.walletId] : []);
  const [funded, pending, unresolved] = await Promise.all([
    tx.wallet.count({ where: { id: { in: walletIds }, balance: { not: 0n } } }),
    tx.circleWithdrawal.count({ where: { goalId: { in: ids }, status: { in: ['PENDING_APPROVAL', 'APPROVED'] } } }),
    tx.transaction.count({ where: {
      type: { in: ['CIRCLE_CONTRIBUTION', 'CIRCLE_RELEASE'] },
      OR: [{ sourceWalletId: { in: walletIds } }, { destinationWalletId: { in: walletIds } }],
      status: { notIn: ['SUCCESS', 'FAILED'] },
    } }),
  ]);
  if (funded || pending || unresolved || goals.some(g => !g.walletId)) {
    throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Settle funded goal balances and unresolved requests before changing membership or archiving. No funds have been moved.', 409);
  }
}

// ─────────────────────── lifecycle ───────────────────────

export interface CreateCircleInput {
  ownerId: string;
  name: string;
  purpose?: string;
  type: 'FAMILY' | 'STUDENT' | 'VIKOBA' | 'FRIENDS' | 'CUSTOM';
  currencyCode?: string;
  targetAmount?: bigint;
  targetDate?: Date;
}

export async function createCircle(input: CreateCircleInput): Promise<Circle> {
  const owner = await prisma.user.findUniqueOrThrow({ where: { id: input.ownerId } });
  if (owner.status !== 'ACTIVE') throw new AppError('ACCOUNT_NOT_ACTIVE', 'Your account is not active', 403);

  return prisma.$transaction(async (tx) => {
    const circle = await tx.circle.create({
      data: {
        reference: newCircleReference(),
        ownerId: owner.id,
        name: input.name,
        purpose: input.purpose,
        type: input.type,
        currencyCode: input.currencyCode ?? 'TZS',
        targetAmount: input.targetAmount,
        targetDate: input.targetDate,
      },
    });
    await tx.circleMember.create({
      data: { circleId: circle.id, userId: owner.id, role: 'OWNER', status: 'ACTIVE' },
    });
    await recordEvent(tx, circle.id, 'CREATED', { type: 'USER', id: owner.id }, { type: input.type });
    return circle;
  }, TX_OPTIONS);
}

export async function listCircles(userId: string) {
  const memberships = await prisma.circleMember.findMany({
    where: { userId, status: 'ACTIVE' },
    include: {
      circle: {
        include: { _count: { select: { members: { where: { status: 'ACTIVE' } }, contributions: true } } },
      },
    },
    orderBy: { joinedAt: 'desc' },
  });
  return memberships;
}

export async function getCircle(userId: string, circleId: string) {
  await requireMember(circleId, userId);
  return prisma.circle.findUniqueOrThrow({
    where: { id: circleId },
    include: {
      members: { where: { status: 'ACTIVE' }, include: { user: { include: { profile: true } } } },
      goals: { orderBy: { createdAt: 'asc' } },
      invitations: { where: { status: 'PENDING' } },
    },
  });
}

export interface UpdateCircleInput {
  name?: string;
  purpose?: string;
  targetAmount?: bigint | null;
  targetDate?: Date | null;
  archive?: boolean;
}

export async function updateCircle(userId: string, circleId: string, input: UpdateCircleInput): Promise<Circle> {
  const circle = await loadCircle(circleId);
  const member = await requireMember(circleId, userId);
  requireOrganiser(member);

  const updated = await prisma.$transaction(async (tx) => {
    const current = await lockCircleLifecycle(tx, circleId);
    assertActive(current);
    const actor = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId, userId } } });
    if (!actor || actor.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
    requireOrganiser(actor);
    if (input.archive) {
      await assertNoUnsettledGoalFunds(tx, circleId);
      const rotations = await tx.circleRotation.count({ where: { circleId, status: { in: ['PENDING_ACCEPTANCE', 'ACTIVE'] } } });
      if (rotations) throw new AppError('ROTATION_IN_PROGRESS', 'Finish or cancel the rotation before archiving', 409);
      const pending = await tx.circleExitRequest.count({ where: { circleId, status: 'PENDING_SETTLEMENT' } });
      if (pending) throw new AppError('EXIT_SETTLEMENT_PENDING', 'Resolve pending member exit requests before archiving', 409);
    }
    const row = await tx.circle.update({
      where: { id: circle.id },
      data: {
        ...(input.name !== undefined ? { name: input.name } : {}),
        ...(input.purpose !== undefined ? { purpose: input.purpose } : {}),
        ...(input.targetAmount !== undefined ? { targetAmount: input.targetAmount } : {}),
        ...(input.targetDate !== undefined ? { targetDate: input.targetDate } : {}),
        ...(input.archive ? { status: 'ARCHIVED' as const } : {}),
      },
    });
    await recordEvent(tx, circle.id, input.archive ? 'ARCHIVED' : 'UPDATED', { type: 'USER', id: userId });
    return row;
  }, TX_OPTIONS);
  return updated;
}

// ─────────────────────── invitations & members ───────────────────────

export async function inviteToCircle(
  userId: string,
  circleId: string,
  inviteePhone: string,
): Promise<CircleInvitation> {
  const circle = await loadCircle(circleId);
  assertActive(circle);
  const member = await requireMember(circleId, userId);
  requireOrganiser(member);

  const invitee = await prisma.user.findUnique({ where: { phoneNumber: inviteePhone } });
  if (!invitee || invitee.status !== 'ACTIVE') {
    throw new AppError('INVITEE_NOT_FOUND', 'No active SurePesa account uses this number', 404);
  }
  const alreadyMember = await prisma.circleMember.findUnique({
    where: { circleId_userId: { circleId, userId: invitee.id } },
  });
  if (alreadyMember && alreadyMember.status === 'ACTIVE') {
    throw new AppError('ALREADY_MEMBER', 'This person is already in the Circle', 409);
  }
  const pending = await prisma.circleInvitation.findFirst({
    where: { circleId, inviteeId: invitee.id, status: 'PENDING' },
  });
  if (pending) return pending; // re-asking returns the same invite, not a duplicate

  const invitation = await prisma.$transaction(async (tx) => {
    const inv = await tx.circleInvitation.create({
      data: {
        circleId,
        inviterId: userId,
        inviteeId: invitee.id,
        inviteePhone,
        token: newCircleInviteToken(),
        expiresAt: new Date(Date.now() + CIRCLE_INVITE_TTL_MS),
      },
    });
    await tx.notification.create({
      data: {
        userId: invitee.id,
        channel: 'IN_APP',
        title: 'Circle invitation',
        body: `You have been invited to join "${circle.name}".`,
        data: { circleId, invitationToken: inv.token },
      },
    });
    await recordEvent(tx, circleId, 'INVITATION_SENT', { type: 'USER', id: userId }, { inviteeId: invitee.id });
    return inv;
  }, TX_OPTIONS);
  return invitation;
}

export async function listMyInvitations(userId: string) {
  return prisma.circleInvitation.findMany({
    where: { inviteeId: userId, status: 'PENDING', expiresAt: { gt: new Date() } },
    include: { circle: true, inviter: { include: { profile: true } } },
    orderBy: { createdAt: 'desc' },
  });
}

async function loadPendingInvitation(token: string, userId: string): Promise<CircleInvitation> {
  const inv = await prisma.circleInvitation.findUnique({ where: { token } });
  if (!inv || inv.inviteeId !== userId) {
    throw new AppError('INVITATION_NOT_FOUND', 'Invitation not found', 404);
  }
  if (inv.status !== 'PENDING') throw new AppError('INVITATION_USED', 'This invitation is no longer pending', 409);
  if (inv.expiresAt.getTime() <= Date.now()) {
    await prisma.circleInvitation.update({ where: { id: inv.id }, data: { status: 'EXPIRED' } });
    throw new AppError('INVITATION_EXPIRED', 'This invitation has expired', 410);
  }
  return inv;
}

/** Accepting an invitation re-activates a past membership or creates a new one. */
export async function acceptInvitation(userId: string, token: string): Promise<CircleMember> {
  const inv = await loadPendingInvitation(token, userId);
  return prisma.$transaction(async (tx) => {
    assertActive(await lockCircleLifecycle(tx, inv.circleId));
    await assertNoUnsettledGoalFunds(tx, inv.circleId);
    const claimed = await tx.circleInvitation.updateMany({
      where: { id: inv.id, inviteeId: userId, status: 'PENDING', expiresAt: { gt: new Date() } },
      data: { status: 'ACCEPTED', respondedAt: new Date() },
    });
    if (claimed.count !== 1) throw new AppError('INVITATION_USED', 'Invitation no longer available', 409);
    const existing = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId: inv.circleId, userId } } });
    if (existing?.status === 'ACTIVE') throw new AppError('ALREADY_MEMBER', 'You are already an active member', 409);
    const member = await tx.circleMember.upsert({
      where: { circleId_userId: { circleId: inv.circleId, userId } },
      create: { circleId: inv.circleId, userId, role: 'MEMBER', status: 'ACTIVE' },
      update: { status: 'ACTIVE', leftAt: null, role: 'MEMBER' },
    });
    if (existing) {
      // Preserve historical consent rows: bump the current version on unfinished
      // funded goals so every member reviews the current plan again.
      const goals = await tx.circleGoal.findMany({ where: { circleId: inv.circleId, funding: 'FUNDED', status: 'ACTIVE' }, select: { id: true } });
      for (const goal of goals) {
        await tx.circleGoal.update({ where: { id: goal.id }, data: { policyVersion: { increment: 1 } } });
        await recordEvent(tx, inv.circleId, 'GOAL_POLICY_REVIEW_REQUIRED', { type: 'USER', id: userId }, { goalId: goal.id, reason: 'MEMBER_REJOINED' });
      }
    }
    await recordEvent(tx, inv.circleId, 'MEMBER_JOINED', { type: 'USER', id: userId });
    return member;
  }, TX_OPTIONS);
}

export async function declineInvitation(userId: string, token: string): Promise<void> {
  const inv = await loadPendingInvitation(token, userId);
  await prisma.$transaction(async (tx) => {
    await tx.circleInvitation.update({
      where: { id: inv.id },
      data: { status: 'DECLINED', respondedAt: new Date() },
    });
    await recordEvent(tx, inv.circleId, 'INVITATION_DECLINED', { type: 'USER', id: userId });
  }, TX_OPTIONS);
}

export async function setMemberRole(
  actorUserId: string,
  circleId: string,
  targetUserId: string,
  role: 'ADMIN' | 'MEMBER',
): Promise<CircleMember> {
  await loadCircle(circleId);
  const actor = await requireMember(circleId, actorUserId);
  if (actor.role !== 'OWNER') {
    throw new AppError('CIRCLE_FORBIDDEN', 'Only the Circle owner can change roles', 403);
  }
  const target = await requireMember(circleId, targetUserId);
  if (target.role === 'OWNER') throw new AppError('CIRCLE_FORBIDDEN', 'The owner role cannot be changed', 403);
  const updated = await prisma.$transaction(async (tx) => {
    assertActive(await lockCircleLifecycle(tx, circleId));
    const currentActor = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId, userId: actorUserId } } });
    const currentTarget = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId, userId: targetUserId } } });
    if (currentActor?.status !== 'ACTIVE' || currentActor.role !== 'OWNER' ||
        currentTarget?.status !== 'ACTIVE' || currentTarget.role === 'OWNER') {
      throw new AppError('CIRCLE_FORBIDDEN', 'Membership or ownership changed', 403);
    }
    if (currentTarget.role === role) return currentTarget;
    const row = await tx.circleMember.update({ where: { id: currentTarget.id }, data: { role } });
    await recordEvent(tx, circleId, 'ROLE_CHANGED', { type: 'USER', id: actorUserId }, { targetUserId, role });
    return row;
  }, TX_OPTIONS);
  return updated;
}

// Do not silently remove a designated approver or alter an existing goal's
// accepted roster. Empty unfinished joint goals can be closed before departure;
// funded or unresolved goals require explicit settlement first.
async function protectApproverDeparture(tx: Prisma.TransactionClient, circleId: string, userId: string) {
  const goals = await tx.circleGoal.findMany({
    where: { circleId, funding: 'FUNDED', releasePolicy: 'JOINT_APPROVAL',
      status: { in: ['ACTIVE', 'ACHIEVED'] }, approvers: { some: { userId } } },
    include: { wallet: true },
  });
  for (const goal of goals) {
    if (!goal.wallet || goal.wallet.balance !== 0n) {
      throw new AppError('APPROVER_SETTLEMENT_REQUIRED', 'Settle this designated-approval goal before changing its approver membership', 409);
    }
    if (goal.status === 'ACTIVE') {
      await tx.circleGoal.update({ where: { id: goal.id }, data: { status: 'CANCELLED' } });
      await recordEvent(tx, circleId, 'GOAL_CLOSED_APPROVER_DEPARTURE', { type: 'USER', id: userId }, { goalId: goal.id });
    }
  }
}

export async function leaveCircle(userId: string, circleId: string): Promise<void> {
  const member = await requireMember(circleId, userId);
  if (member.role === 'OWNER') {
    throw new AppError('OWNER_CANNOT_LEAVE', 'Transfer ownership or archive the Circle first', 409);
  }
  await prisma.$transaction(async (tx) => {
    assertActive(await lockCircleLifecycle(tx, circleId));
    const current = await exitMember(tx, circleId, userId);
    const pending = await tx.circleExitRequest.findFirst({ where: { circleId, userId, status: 'PENDING_SETTLEMENT' } });
    if (pending) throw new AppError('EXIT_SETTLEMENT_PENDING', 'Complete your pending exit using Exit & settlement', 409);
    await assertNoUnsettledGoalFunds(tx, circleId);
    await assertNotInOpenRotation(tx, circleId, userId);
    await protectApproverDeparture(tx, circleId, userId);
    await tx.circleMember.update({
      where: { id: current.id },
      data: { status: 'LEFT', leftAt: new Date() },
    });
    await recordEvent(tx, circleId, 'MEMBER_LEFT', { type: 'USER', id: userId });
  }, TX_OPTIONS);
}

export async function removeMember(actorUserId: string, circleId: string, targetUserId: string): Promise<void> {
  const actor = await requireMember(circleId, actorUserId);
  requireOrganiser(actor);
  const target = await requireMember(circleId, targetUserId);
  if (target.role === 'OWNER') throw new AppError('CIRCLE_FORBIDDEN', 'The owner cannot be removed', 403);
  if (target.role === 'ADMIN' && actor.role !== 'OWNER') {
    throw new AppError('CIRCLE_FORBIDDEN', 'Only the owner can remove an admin', 403);
  }
  await prisma.$transaction(async (tx) => {
    assertActive(await lockCircleLifecycle(tx, circleId));
    await assertNoUnsettledGoalFunds(tx, circleId);
    const currentActor = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId, userId: actorUserId } } });
    const currentTarget = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId, userId: targetUserId } } });
    if (!currentActor || currentActor.status !== 'ACTIVE' || !currentTarget || currentTarget.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Membership unavailable', 404);
    requireOrganiser(currentActor);
    if (currentTarget.role === 'OWNER' || (currentTarget.role === 'ADMIN' && currentActor.role !== 'OWNER')) throw new AppError('CIRCLE_FORBIDDEN', 'Cannot remove this member', 403);
    const pending = await tx.circleExitRequest.findFirst({ where: { circleId, userId: targetUserId, status: 'PENDING_SETTLEMENT' } });
    if (pending) throw new AppError('EXIT_SETTLEMENT_PENDING', 'The member has a pending voluntary exit. Resolve it before removal.', 409);
    await assertNotInOpenRotation(tx, circleId, targetUserId);
    await protectApproverDeparture(tx, circleId, targetUserId);
    await tx.circleMember.update({ where: { id: currentTarget.id }, data: { status: 'REMOVED', leftAt: new Date() } });
    await recordEvent(tx, circleId, 'MEMBER_REMOVED', { type: 'USER', id: actorUserId }, { targetUserId });
  }, TX_OPTIONS);
}

/** Exit is voluntary; neither an exit request nor a settlement preview moves money.
 * Individual allocations may settle independently after ledger reconciliation;
 * collectively controlled balances retain the Circle-wide settlement restriction.
 */
async function exitMember(tx: Prisma.TransactionClient, circleId: string, userId: string) {
  const member = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId, userId } } });
  if (!member || member.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
  if (member.role === 'OWNER') throw new AppError('OWNER_CANNOT_LEAVE', 'Ownership must be resolved before leaving', 409);
  return member;
}

export async function requestCircleExit(userId: string, circleId: string, reason: string) {
  return prisma.$transaction(async tx => {
    assertActive(await lockCircleLifecycle(tx, circleId));
    await exitMember(tx, circleId, userId);
    const pending = await tx.circleExitRequest.findFirst({ where: { circleId, userId, status: 'PENDING_SETTLEMENT' } });
    if (pending) return pending;
    await assertNotInOpenRotation(tx, circleId, userId);
    const request = await tx.circleExitRequest.create({ data: { circleId, userId, reason } });
    await recordEvent(tx, circleId, 'EXIT_REQUESTED', { type: 'USER', id: userId }, { exitRequestId: request.id });
    const organisers = await tx.circleMember.findMany({
      where: { circleId, status: 'ACTIVE', role: { in: ['OWNER', 'ADMIN'] }, userId: { not: userId } },
      select: { userId: true },
    });
    if (organisers.length) await tx.notification.createMany({ data: organisers.map(m => ({
      userId: m.userId, channel: 'IN_APP' as const, title: 'Circle settlement requested',
      body: 'A member requested to leave. Review outstanding goals and existing withdrawal rules.',
      data: { circleId, exitRequestId: request.id },
    })) });
    return request;
  }, TX_OPTIONS);
}

// Only individually allocated balances can be settled independently. The circle
// lock shared with funding operations must already be held by the caller.
async function assertMemberSettlement(tx: Prisma.TransactionClient, circleId: string, member: CircleMember) {
  const goals = await tx.circleGoal.findMany({ where: { circleId, funding: 'FUNDED' }, include: { wallet: true } });
  const ids = goals.map(g => g.id);
  if (await tx.circleSettlementAgreement.count({ where: { goalId: { in: ids }, status: { in: ['PROPOSED', 'AGREED'] } } })) {
    throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Complete or safely cancel active collective settlements before changing membership or archiving', 409);
  }
  if (await tx.circleGoalDispute.count({ where: { goalId: { in: ids }, status: 'OPEN' } })) {
    throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Resolve open financial disputes before changing membership or archiving', 409);
  }
  const walletIds = goals.flatMap(g => g.walletId ? [g.walletId] : []);
  const unsettled = await tx.transaction.count({ where: {
    OR: [{ sourceWalletId: { in: walletIds } }, { destinationWalletId: { in: walletIds } }],
    status: { notIn: ['SUCCESS', 'FAILED'] },
  } });
  if (unsettled) throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'An unresolved financial transaction requires reconciliation', 409);
  const pending = await tx.circleWithdrawal.count({ where: { goalId: { in: ids }, status: { in: ['PENDING_APPROVAL', 'APPROVED'] } } });
  if (pending) throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Resolve outstanding withdrawal requests before leaving', 409);
  for (const goal of goals) {
    if (!goal.wallet) throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Goal wallet requires reconciliation', 409);
    const ledger = await tx.ledgerEntry.aggregate({ where: { walletId: goal.wallet.id }, _sum: { amount: true } });
    if ((ledger._sum.amount ?? 0n) !== goal.wallet.balance || goal.wallet.balance < 0n) {
      throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Goal wallet ledger requires reconciliation', 409);
    }
    if (goal.releasePolicy !== 'INDIVIDUAL_ALLOCATION') {
      if (goal.wallet.balance !== 0n) throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Collectively controlled goals still hold funds', 409);
      continue;
    }
    // Verify the entire individual-allocation goal, not just the exiting member:
    // confirmed deposits less confirmed personal releases must equal the wallet.
    const deposits = await tx.contributionRecord.findMany({
      where: { goalId: goal.id, verification: 'PROVIDER_CONFIRMED' },
      include: { transaction: { include: { sourceWallet: true, ledgerEntries: true, reversedBy: true } } },
    });
    const members = await tx.circleMember.findMany({ where: { circleId }, select: { id: true, userId: true } });
    const memberByUser = new Map(members.map(m => [m.userId, m.id]));
    const net = new Map<string, bigint>();
    const memberById = new Map(members.map(m => [m.id, m.userId]));
    for (const d of deposits) {
      const t = d.transaction;
      const owner = memberById.get(d.memberId);
      if (!owner || d.amount <= 0n || !t || t.status !== 'SUCCESS' || t.reversedBy ||
          t.type !== 'CIRCLE_CONTRIBUTION' || t.initiatorUserId !== owner || t.sourceWallet?.userId !== owner ||
          t.destinationWalletId !== goal.wallet.id || t.amount !== d.amount ||
          t.currencyCode !== goal.wallet.currencyCode || t.sourceWallet.currencyCode !== goal.wallet.currencyCode ||
          t.fee !== 0n || t.ledgerEntries.length !== 2 ||
          !t.ledgerEntries.some(e => e.walletId === goal.wallet!.id && e.currencyCode === t.currencyCode && e.amount === d.amount) ||
          !t.ledgerEntries.some(e => e.walletId === t.sourceWalletId && e.currencyCode === t.currencyCode && e.amount === -d.amount)) {
        throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'An earlier contribution requires ledger reconciliation', 409);
      }
      net.set(d.memberId, (net.get(d.memberId) ?? 0n) + d.amount);
    }
    const releases = await tx.circleWithdrawal.findMany({
      where: { goalId: goal.id, status: 'EXECUTED' }, include: { transaction: { include: { destinationWallet: true, ledgerEntries: true, reversedBy: true } } },
    });
    for (const w of releases) {
      const t = w.transaction;
      const id = memberByUser.get(w.requesterId);
      if (!id || w.destination !== 'MEMBER_WALLET' || !t || t.status !== 'SUCCESS' ||
          t.type !== 'CIRCLE_RELEASE' || t.sourceWalletId !== goal.wallet.id ||
          t.amount !== w.amount || t.initiatorUserId !== w.requesterId || t.reversedBy ||
          w.amount <= 0n || w.currencyCode !== goal.wallet.currencyCode ||
          t.currencyCode !== goal.wallet.currencyCode || t.fee !== 0n ||
          t.destinationWallet?.userId !== w.requesterId || t.destinationWallet.currencyCode !== t.currencyCode ||
          t.ledgerEntries.length !== 2 ||
          !t.ledgerEntries.some(e => e.walletId === goal.wallet!.id && e.currencyCode === t.currencyCode && e.amount === -w.amount) ||
          !t.ledgerEntries.some(e => e.walletId === t.destinationWalletId && e.currencyCode === t.currencyCode && e.amount === w.amount)) {
        throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'An earlier goal release requires reconciliation', 409);
      }
      net.set(id, (net.get(id) ?? 0n) - w.amount);
    }
    if ([...net.values()].some(v => v < 0n) || [...net.values()].reduce((a, b) => a + b, 0n) !== goal.wallet.balance) {
      throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Individual goal balances require reconciliation', 409);
    }
    if ((net.get(member.id) ?? 0n) !== 0n) {
      throw new AppError('CIRCLE_SETTLEMENT_REQUIRED', 'Withdraw your remaining individual allocation using the existing goal rules first', 409);
    }
  }
}

export async function getCircleExitSettlement(userId: string, circleId: string) {
  return prisma.$transaction(async tx => {
    const circle = await lockCircleLifecycle(tx, circleId);
    const member = await exitMember(tx, circleId, userId);
    const request = await tx.circleExitRequest.findFirst({ where: { circleId, userId }, orderBy: { createdAt: 'desc' } });
    const goals = await tx.circleGoal.findMany({ where: { circleId, funding: 'FUNDED' }, include: { wallet: true } });
    const ids = goals.map(g => g.id);
    const contributions = await tx.contributionRecord.groupBy({
      by: ['goalId'], where: { memberId: member.id, goalId: { in: ids }, verification: 'PROVIDER_CONFIRMED' }, _sum: { amount: true },
    });
    const withdrawals = await tx.circleWithdrawal.findMany({
      where: { goalId: { in: ids }, status: { in: ['PENDING_APPROVAL', 'APPROVED', 'EXECUTED'] } },
      include: { transaction: { select: { status: true } } },
    });
    let canComplete = circle.status === 'ACTIVE' && request?.status === 'PENDING_SETTLEMENT';
    let blocker: string | null = null;
    try { await assertMemberSettlement(tx, circleId, member); }
    catch (err) {
      if (!(err instanceof AppError) || err.code !== 'CIRCLE_SETTLEMENT_REQUIRED') throw err;
      canComplete = false;
      blocker = err.message;
    }
    return {
      request, currencyCode: circle.currencyCode, canComplete, blocker,
      goals: goals.map(g => {
        const paid = contributions.find(c => c.goalId === g.id)?._sum.amount ?? 0n;
        const rows = withdrawals.filter(w => w.goalId === g.id);
        const releasedToMember = rows.filter(w => w.requesterId === userId && w.destination === 'MEMBER_WALLET' &&
          w.status === 'EXECUTED' && w.transaction?.status === 'SUCCESS').reduce((sum, w) => sum + w.amount, 0n);
        const pending = rows.filter(w => w.status !== 'EXECUTED').reduce((sum, w) => sum + w.amount, 0n);
        return {
          goalId: g.id, title: g.title, releasePolicy: g.releasePolicy,
          confirmedContributionMinor: paid.toString(), confirmedPersonalReleaseMinor: releasedToMember.toString(),
          goalBalanceMinor: g.wallet?.balance.toString() ?? null, reservedMinor: pending.toString(),
          // Only an indicative bound under individual allocation, never an entitlement
          // under majority, joint or direct merchant payment rules.
          indicativeOwnAllocationMinor: g.releasePolicy === 'INDIVIDUAL_ALLOCATION'
            ? (paid > releasedToMember ? paid - releasedToMember : 0n).toString() : null,
        };
      }),
    };
  }, TX_OPTIONS);
}

export async function resolveCircleExit(userId: string, circleId: string, requestId: string, action: 'COMPLETE' | 'CANCEL') {
  return prisma.$transaction(async tx => {
    assertActive(await lockCircleLifecycle(tx, circleId));
    const request = await tx.circleExitRequest.findFirst({ where: { id: requestId, circleId, userId } });
    if (request && request.status === (action === 'COMPLETE' ? 'COMPLETED' : 'CANCELLED')) return request;
    if (!request || request.status !== 'PENDING_SETTLEMENT') throw new AppError('EXIT_NOT_PENDING', 'No pending exit request', 409);
    const member = await exitMember(tx, circleId, userId);
    if (action === 'COMPLETE') {
      await assertMemberSettlement(tx, circleId, member);
      await protectApproverDeparture(tx, circleId, userId);
      await tx.circleMember.update({ where: { id: member.id }, data: { status: 'LEFT', leftAt: new Date() } });
    }
    const result = await tx.circleExitRequest.update({
      where: { id: request.id }, data: { status: action === 'COMPLETE' ? 'COMPLETED' : 'CANCELLED', resolvedAt: new Date() },
    });
    await recordEvent(tx, circleId, action === 'COMPLETE' ? 'EXIT_COMPLETED' : 'EXIT_CANCELLED',
      { type: 'USER', id: userId }, { exitRequestId: request.id });
    return result;
  }, TX_OPTIONS);
}

export async function setReminderPreference(userId: string, circleId: string, enabled: boolean): Promise<void> {
  const member = await requireMember(circleId, userId);
  await prisma.circleMember.update({ where: { id: member.id }, data: { reminders: enabled } });
}

// ─────────────────────── goals ───────────────────────

export interface CreateGoalInput {
  title: string;
  targetAmount: bigint;
  dueDate?: Date;
  expectedPerMember?: bigint;
  frequency?: 'ONCE' | 'WEEKLY' | 'MONTHLY';
}

export async function createGoal(userId: string, circleId: string, input: CreateGoalInput): Promise<CircleGoal> {
  const circle = await loadCircle(circleId);
  assertActive(circle);
  const member = await requireMember(circleId, userId);
  requireOrganiser(member);
  if (input.targetAmount <= 0n) throw new AppError('INVALID_AMOUNT', 'The goal target must be greater than zero', 400);
  return prisma.$transaction(async (tx) => {
    const goal = await tx.circleGoal.create({
      data: {
        circleId,
        title: input.title,
        targetAmount: input.targetAmount,
        dueDate: input.dueDate,
        expectedPerMember: input.expectedPerMember,
        frequency: input.frequency,
      },
    });
    await recordEvent(tx, circleId, 'GOAL_CREATED', { type: 'USER', id: userId }, { goalId: goal.id });
    return goal;
  }, TX_OPTIONS);
}

// ─────────────────────── contributions ───────────────────────

export interface RecordContributionInput {
  goalId?: string;
  amount: bigint;
  note?: string;
  externalRef?: string;
  /** Optional: a completed transaction executed by this member, for PROVIDER_CONFIRMED. */
  transactionId?: string;
}

export async function recordContribution(
  userId: string,
  circleId: string,
  input: RecordContributionInput,
): Promise<ContributionRecord> {
  const circle = await loadCircle(circleId);
  assertActive(circle);
  const member = await requireMember(circleId, userId);
  if (input.amount <= 0n) throw new AppError('INVALID_AMOUNT', 'Enter an amount greater than zero', 400);

  let goal: CircleGoal | null = null;
  if (input.goalId) {
    goal = await prisma.circleGoal.findUnique({ where: { id: input.goalId } });
    if (!goal || goal.circleId !== circleId) throw new AppError('GOAL_NOT_FOUND', 'Goal not found in this Circle', 404);
    if (goal.status !== 'ACTIVE') throw new AppError('GOAL_CLOSED', 'This goal is no longer active', 409);
    if (goal.funding === 'FUNDED') {
      throw new AppError('USE_FUNDED_CONTRIBUTION', 'Contribute to this goal from your wallet; self-reports are for tracking-only goals', 409);
    }
  }

  // Verification: a contribution is provider-confirmed ONLY when it points at a real,
  // completed transaction initiated by this member in the circle's currency.
  let verification: 'UNVERIFIED' | 'PROVIDER_CONFIRMED' = 'UNVERIFIED';
  let source: 'SELF_REPORT' | 'PAYMENT_TRANSACTION' = 'SELF_REPORT';
  if (input.transactionId) {
    const txn = await prisma.transaction.findUnique({ where: { id: input.transactionId } });
    if (
      txn &&
      txn.initiatorUserId === userId &&
      txn.status === 'SUCCESS' &&
      txn.currencyCode === circle.currencyCode &&
      txn.amount === input.amount
    ) {
      verification = 'PROVIDER_CONFIRMED';
      source = 'PAYMENT_TRANSACTION';
    } else {
      throw new AppError(
        'CONTRIBUTION_NOT_VERIFIABLE',
        'That payment could not be verified against your completed transactions',
        422,
      );
    }
  }

  return prisma.$transaction(async (tx) => {
    const record = await tx.contributionRecord.create({
      data: {
        circleId,
        goalId: goal?.id,
        memberId: member.id,
        amount: input.amount,
        currencyCode: circle.currencyCode,
        source,
        verification,
        transactionId: source === 'PAYMENT_TRANSACTION' ? input.transactionId : null,
        externalRef: input.externalRef,
        note: input.note,
      },
    });
    await recordEvent(tx, circleId, 'CONTRIBUTION_RECORDED', { type: 'USER', id: userId }, {
      contributionId: record.id,
      verification,
    });

    // Auto-achieve a goal whose confirmed total reaches the target.
    if (goal) {
      const confirmed = await tx.contributionRecord.aggregate({
        where: { goalId: goal.id, verification: 'PROVIDER_CONFIRMED' },
        _sum: { amount: true },
      });
      if ((confirmed._sum.amount ?? 0n) >= goal.targetAmount) {
        await tx.circleGoal.update({ where: { id: goal.id }, data: { status: 'ACHIEVED' } });
        await recordEvent(tx, circleId, 'GOAL_ACHIEVED', { type: 'SYSTEM' }, { goalId: goal.id });
      }
    }
    return record;
  }, TX_OPTIONS);
}

// ─────────────────────── progress & report ───────────────────────

export interface CircleProgress {
  circleId: string;
  currencyCode: string;
  targetAmount: bigint | null;
  fundedBalance: bigint | null;
  confirmedTotal: bigint;
  unverifiedTotal: bigint;
  goals: {
    goalId: string;
    title: string;
    targetAmount: bigint;
    walletBalance: bigint | null;
    confirmed: bigint;
    unverified: bigint;
    status: string;
    dueDate: Date | null;
  }[];
  members: {
    memberId: string;
    userId: string;
    role: string;
    confirmed: bigint;
    unverified: bigint;
    lastContributionAt: Date | null;
  }[];
}

/**
 * CircleGoalMonitor calculation: confirmed vs unverified amounts are always reported
 * separately — a self-reported number is never presented as real money.
 */
export async function getProgress(userId: string, circleId: string): Promise<CircleProgress> {
  await requireMember(circleId, userId);
  const circle = await prisma.circle.findUniqueOrThrow({ where: { id: circleId } });

  const contributions = await prisma.contributionRecord.findMany({
    where: { circleId },
    select: { memberId: true, goalId: true, amount: true, verification: true, recordedAt: true },
  });
  const members = await prisma.circleMember.findMany({ where: { circleId, status: 'ACTIVE' } });
  const goals = await prisma.circleGoal.findMany({ where: { circleId }, include: { wallet: { select: { balance: true, currencyCode: true } } } });
  const funded = goals.filter(g => g.funding === 'FUNDED');
  const validWallet = (g: typeof goals[number]) => g.wallet && g.wallet.currencyCode === circle.currencyCode && g.wallet.balance >= 0n;
  const fundedBalance = funded.every(validWallet) ? funded.reduce((sum, g) => sum + g.wallet!.balance, 0n) : null;

  const sum = (rows: typeof contributions, verification: string) =>
    rows.filter((r) => r.verification === verification).reduce((acc, r) => acc + r.amount, 0n);

  return {
    circleId,
    currencyCode: circle.currencyCode,
    targetAmount: circle.targetAmount,
    fundedBalance,
    confirmedTotal: sum(contributions, 'PROVIDER_CONFIRMED'),
    unverifiedTotal: sum(contributions, 'UNVERIFIED'),
    goals: goals.map((g) => {
      const rows = contributions.filter((c) => c.goalId === g.id);
      return {
        goalId: g.id,
        title: g.title,
        targetAmount: g.targetAmount,
        walletBalance: g.funding === 'FUNDED' && validWallet(g) ? g.wallet!.balance : null,
        confirmed: sum(rows, 'PROVIDER_CONFIRMED'),
        unverified: sum(rows, 'UNVERIFIED'),
        status: g.status,
        dueDate: g.dueDate,
      };
    }),
    members: members.map((m) => {
      const rows = contributions.filter((c) => c.memberId === m.id);
      const last = rows.reduce<Date | null>((acc, r) => (!acc || r.recordedAt > acc ? r.recordedAt : acc), null);
      return {
        memberId: m.id,
        userId: m.userId,
        role: m.role,
        confirmed: sum(rows, 'PROVIDER_CONFIRMED'),
        unverified: sum(rows, 'UNVERIFIED'),
        lastContributionAt: last,
      };
    }),
  };
}

/** Full exportable report: circle, members, goals with progress, contributions, activity. */
export async function getReport(userId: string, circleId: string) {
  await requireMember(circleId, userId);
  const [circle, progress, contributions, events] = await Promise.all([
    prisma.circle.findUniqueOrThrow({
      where: { id: circleId },
      include: {
        members: { include: { user: { include: { profile: true } } } },
        goals: true,
      },
    }),
    getProgress(userId, circleId),
    prisma.contributionRecord.findMany({
      where: { circleId },
      include: { member: { include: { user: { include: { profile: true } } } } },
      orderBy: { recordedAt: 'desc' },
    }),
    prisma.circleEvent.findMany({ where: { circleId }, orderBy: { id: 'desc' }, take: 200 }),
  ]);
  return { circle, progress, contributions, events };
}

/** Lists the caller's recorded contributions in a circle. */
export async function listContributions(userId: string, circleId: string) {
  await requireMember(circleId, userId);
  return prisma.contributionRecord.findMany({
    where: { circleId },
    include: { member: { include: { user: { include: { profile: true } } } }, goal: true },
    orderBy: { recordedAt: 'desc' },
    take: 100,
  });
}
