import { prisma, TX_OPTIONS } from '../lib/prisma';
import { AppError } from '../lib/errors';
import { audit } from './audit';

/**
 * Account suspension (Compliance / System Controller).
 *
 *   - Suspend: immediate, one officer, reason required. The customer can no longer sign in to
 *     move money (API answers ACCOUNT_SUSPENDED), card authorisations are declined and USSD is
 *     closed to them.
 *   - Reactivate: maker-checker. One officer files the request with a reason; a different
 *     officer approves or declines it. Nobody can lift a suspension alone.
 */

export async function suspendUser(userId: string, adminId: string, reason: string, ipAddress?: string) {
  const user = await prisma.user.findUnique({ where: { id: userId } });
  if (!user) throw new AppError('CUSTOMER_NOT_FOUND', 'Customer not found', 404);
  if (user.status === 'SUSPENDED') throw new AppError('NO_CHANGE', 'Account is already suspended', 409);
  if (user.status === 'CLOSED') throw new AppError('ACCOUNT_CLOSED', 'This account is closed', 409);
  return prisma.$transaction(async (tx) => {
    const u = await tx.user.update({ where: { id: userId }, data: { status: 'SUSPENDED', suspendedAt: new Date() } });
    // A pending reactivation no longer makes sense after a fresh suspension.
    await tx.approvalRequest.updateMany({
      where: { userId, type: 'USER_REACTIVATION', status: 'PENDING' },
      data: { status: 'REJECTED', decidedById: adminId, decidedAt: new Date(), decisionNote: 'Superseded by a new suspension' },
    });
    await audit(
      { actorId: adminId, action: 'USER_SUSPENDED', entityType: 'User', entityId: userId, before: { status: user.status }, after: { status: 'SUSPENDED', reason }, ipAddress },
      tx,
    );
    await tx.notification.create({
      data: {
        userId,
        channel: 'IN_APP',
        title: 'Account suspended',
        body: 'Your SurePesa account is suspended, so you cannot send, pay or withdraw money. Contact SurePesa support for help.',
        data: { kind: 'ACCOUNT_STATUS' },
      },
    });
    return { id: u.id, status: u.status, suspendedAt: u.suspendedAt };
  }, TX_OPTIONS);
}

export async function requestReactivation(userId: string, adminId: string, reason: string, ipAddress?: string) {
  const user = await prisma.user.findUnique({ where: { id: userId } });
  if (!user) throw new AppError('CUSTOMER_NOT_FOUND', 'Customer not found', 404);
  if (user.status !== 'SUSPENDED') throw new AppError('NO_CHANGE', 'Only a suspended account can be reactivated', 409);
  const open = await prisma.approvalRequest.findFirst({ where: { userId, type: 'USER_REACTIVATION', status: 'PENDING' }, select: { id: true } });
  if (open) throw new AppError('REQUEST_EXISTS', 'A reactivation request is already waiting for a second officer', 409);
  return prisma.$transaction(async (tx) => {
    const a = await tx.approvalRequest.create({ data: { type: 'USER_REACTIVATION', userId, reason, requestedById: adminId } });
    await audit(
      { actorId: adminId, action: 'USER_REACTIVATION_REQUESTED', entityType: 'User', entityId: userId, after: { approvalId: a.id, reason }, ipAddress },
      tx,
    );
    return { approvalId: a.id, status: 'PENDING' as const, message: 'Reactivation requested. A second officer must approve it.' };
  }, TX_OPTIONS);
}

async function loadPending(approvalId: string, adminId: string) {
  const a = await prisma.approvalRequest.findUnique({ where: { id: approvalId } });
  if (!a || a.type !== 'USER_REACTIVATION' || !a.userId) throw new AppError('APPROVAL_NOT_FOUND', 'Request not found', 404);
  if (a.status !== 'PENDING') throw new AppError('ALREADY_DECIDED', `Request is already ${a.status.toLowerCase()}`, 409);
  if (a.requestedById === adminId) {
    throw new AppError('SELF_APPROVAL', 'You cannot decide a request you raised. Another officer must review it.', 403);
  }
  return a as typeof a & { userId: string };
}

export async function decideReactivation(approvalId: string, adminId: string, decision: 'APPROVED' | 'REJECTED', note: string, ipAddress?: string) {
  const a = await loadPending(approvalId, adminId);
  return prisma.$transaction(async (tx) => {
    const { count } = await tx.approvalRequest.updateMany({
      where: { id: a.id, status: 'PENDING' },
      data: { status: decision, decidedById: adminId, decidedAt: new Date(), decisionNote: note },
    });
    if (count !== 1) throw new AppError('ALREADY_DECIDED', 'Request was decided by someone else', 409);
    if (decision === 'REJECTED') {
      await audit({ actorId: adminId, action: 'USER_REACTIVATION_DECLINED', entityType: 'User', entityId: a.userId, after: { approvalId: a.id, reason: note }, ipAddress }, tx);
      return { approvalId: a.id, status: 'REJECTED' as const };
    }
    const { count: updated } = await tx.user.updateMany({ where: { id: a.userId, status: 'SUSPENDED' }, data: { status: 'ACTIVE', suspendedAt: null } });
    if (updated !== 1) throw new AppError('NO_CHANGE', 'The account is no longer suspended', 409);
    await audit(
      {
        actorId: adminId,
        action: 'USER_REACTIVATED',
        entityType: 'User',
        entityId: a.userId,
        before: { status: 'SUSPENDED' },
        after: { status: 'ACTIVE', reason: a.reason, approvalId: a.id, requestedById: a.requestedById, approvalNote: note },
        ipAddress,
      },
      tx,
    );
    await tx.notification.create({
      data: { userId: a.userId, channel: 'IN_APP', title: 'Account reactivated', body: 'Your SurePesa account is active again.', data: { kind: 'ACCOUNT_STATUS' } },
    });
    return { approvalId: a.id, status: 'APPROVED' as const };
  }, TX_OPTIONS);
}
