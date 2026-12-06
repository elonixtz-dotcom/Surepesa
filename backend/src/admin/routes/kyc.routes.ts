import { Router } from 'express';
import { KycStatus, Prisma } from '@prisma/client';
import { z } from 'zod';
import { env } from '../../config/env';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { presignGet } from '../../lib/storage';
import { audit } from '../audit';
import { requirePermission } from '../auth';
import { displayName, pageParams } from '../present';
import { applyManualDecision } from '../../modules/kyc/kyc.service';

/** KYC review queue for Compliance / System Controller. Document links are 5-minute presigned URLs. */
export const kycReviewRouter = Router();
kycReviewRouter.use('/kyc', requirePermission('kyc:review'));

const userSelect = {
  id: true,
  phoneNumber: true,
  email: true,
  createdAt: true,
  profile: { select: { firstName: true, lastName: true, dateOfBirth: true } },
} as const;

const listQuery = z.object({
  status: z.nativeEnum(KycStatus).default('PENDING'),
  /** AUTOMATED: decided by the engine; MANUAL: by an officer. */
  source: z.enum(['AUTOMATED', 'MANUAL']).optional(),
  /** Name, phone or ID number. */
  q: z.string().trim().max(80).optional(),
  /** Only customers whose account is currently suspended. */
  suspended: z.enum(['1', 'true']).optional(),
});

kycReviewRouter.get('/kyc', async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const f = listQuery.parse(Object.fromEntries(Object.entries(req.query).filter(([, v]) => v !== '')));
  const status = f.status;
  // While a customer is still taking their selfie the case is theirs, not the queue's.
  const where: Prisma.KycSubmissionWhereInput = status === 'PENDING' ? { status, stage: { in: ['IN_REVIEW', 'DETAILS'] } } : { status };
  // "Replaced by a newer attempt" closes an abandoned try; it is not a decision about the person.
  if (status === 'REJECTED') where.NOT = { rejectionReason: 'Replaced by a newer attempt', decisionSource: 'AUTOMATED' };
  if (f.source) where.decisionSource = f.source;
  if (f.suspended) where.user = { status: 'SUSPENDED' };
  if (f.q) {
    const digits = f.q.replace(/\D/g, '');
    where.OR = [
      { fullName: { contains: f.q, mode: 'insensitive' } },
      { idNumber: { contains: f.q } },
      ...(digits.length >= 4 ? [{ user: { phoneNumber: { contains: digits.replace(/^0/, '') } } }] : []),
    ];
  }
  const [total, items] = await Promise.all([
    prisma.kycSubmission.count({ where }),
    prisma.kycSubmission.findMany({ relationLoadStrategy: 'join',
      where,
      skip,
      take,
      orderBy: { submittedAt: status === 'PENDING' ? 'asc' : 'desc' }, // oldest first while waiting
      include: { user: { select: { ...userSelect, status: true, kycTier: true } }, business: { select: { id: true, tradingName: true, merchantCode: true } }, _count: { select: { documents: true } }, checks: { orderBy: { createdAt: 'asc' } } },
    }),
  ]);
  res.json({
    page,
    pageSize,
    total,
    items: items.map((k) => ({
      id: k.id,
      status: k.status,
      fullName: k.fullName,
      idType: k.idType,
      idNumber: k.idNumber,
      documents: k._count.documents,
      stage: k.stage,
      decisionSource: k.decisionSource,
      // Latest verdict per automated check, e.g. { NIDA_LOOKUP: 'PASSED', FACE_MATCH: 'REVIEW' }.
      checks: Object.fromEntries(k.checks.map((c) => [c.kind, c.status])),
      // Why the engine approved it or sent it to a person.
      autoOutcome: (k.autoDecision as { outcome?: string } | null)?.outcome ?? null,
      reasons: (k.autoDecision as { reasons?: { code: string; detail: string }[] } | null)?.reasons ?? [],
      reviewedAt: k.reviewedAt,
      rejectionReason: k.rejectionReason,
      customer: k.user ? { id: k.user.id, name: displayName(k.user), phoneNumber: k.user.phoneNumber, status: k.user.status, kycTier: k.user.kycTier } : null,
      business: k.business,
      submittedAt: k.submittedAt,
    })),
  });
});

kycReviewRouter.get('/kyc/:id', async (req, res) => {
  const k = await prisma.kycSubmission.findUnique({ relationLoadStrategy: 'join',
    where: { id: String(req.params.id) },
    include: {
      user: { select: { ...userSelect, kycTier: true, status: true, suspendedAt: true } },
      business: { select: { id: true, tradingName: true, legalName: true, merchantCode: true } },
      documents: true,
      checks: { orderBy: { createdAt: 'asc' } },
      reviewedBy: { select: { fullName: true } },
    },
  });
  if (!k) throw new AppError('KYC_NOT_FOUND', 'Submission not found', 404);
  await audit({ actorId: req.admin!.id, action: 'KYC_VIEWED', entityType: 'KycSubmission', entityId: k.id, ipAddress: req.ip });

  // Decisions on this case and on the customer's account, newest first (views left out).
  const trail = await prisma.auditLog.findMany({
    where: {
      OR: [
        { entityType: 'KycSubmission', entityId: k.id, NOT: { action: 'KYC_VIEWED' } },
        ...(k.user ? [{ entityType: 'User', entityId: k.user.id, action: { in: ['USER_SUSPENDED', 'USER_REACTIVATED', 'USER_REACTIVATION_REQUESTED', 'USER_REACTIVATION_DECLINED'] } }] : []),
      ],
    },
    orderBy: { id: 'desc' },
    take: 50,
  });
  const actorIds = [...new Set(trail.filter((t) => t.actorType === 'ADMIN' && t.actorId).map((t) => t.actorId!))];
  const actors = new Map((await prisma.adminUser.findMany({ where: { id: { in: actorIds } }, select: { id: true, fullName: true } })).map((a) => [a.id, a.fullName]));

  res.json({
    id: k.id,
    status: k.status,
    fullName: k.fullName,
    dateOfBirth: k.dateOfBirth,
    idType: k.idType,
    idNumber: k.idNumber,
    submittedAt: k.submittedAt,
    reviewedAt: k.reviewedAt,
    reviewedBy: k.reviewedBy?.fullName ?? null,
    rejectionReason: k.rejectionReason,
    stage: k.stage,
    decisionSource: k.decisionSource,
    selfieAttempts: k.selfieAttempts,
    autoDecision: k.autoDecision,
    trail: trail.map((t) => ({
      id: t.id.toString(),
      at: t.createdAt,
      action: t.action,
      actor: t.actorType === 'SYSTEM' ? 'SurePesa automation' : t.actorId ? (actors.get(t.actorId) ?? t.actorId) : 'System',
      reason: (t.after as { reason?: string } | null)?.reason ?? null,
    })),
    checks: k.checks.map((c) => ({
      id: c.id,
      kind: c.kind,
      provider: c.provider,
      status: c.status,
      score: c.score,
      reasonCode: c.reasonCode,
      details: c.details,
      createdAt: c.createdAt,
    })),
    customer: k.user
      ? { id: k.user.id, name: displayName(k.user), phoneNumber: k.user.phoneNumber, email: k.user.email, profileDateOfBirth: k.user.profile?.dateOfBirth, joinedAt: k.user.createdAt, kycTier: k.user.kycTier, status: k.user.status, suspendedAt: k.user.suspendedAt }
      : null,
    business: k.business,
    documents: await Promise.all(
      k.documents.map(async (d) => ({
        id: d.id,
        type: d.type,
        mimeType: d.mimeType,
        sizeBytes: d.sizeBytes,
        sha256: d.sha256,
        url: await presignGet(env.KYC_BUCKET, d.storageKey),
      })),
    ),
  });
});

async function decide(id: string, adminId: string, decision: 'APPROVED' | 'REJECTED', reason: string, ipAddress?: string) {
  const result = await prisma.$transaction(async (tx) => {
    const before = await tx.kycSubmission.findUnique({
      where: { id },
      select: { status: true, decisionSource: true, autoDecision: true, userId: true, business: { select: { id: true, ownerId: true, tradingName: true } } },
    });
    const { tier, revoked } = await applyManualDecision(tx, id, adminId, decision, reason);
    await audit(
      {
        actorId: adminId,
        action: revoked ? 'KYC_APPROVAL_REVOKED' : decision === 'APPROVED' ? 'KYC_APPROVED' : 'KYC_REJECTED',
        entityType: 'KycSubmission',
        entityId: id,
        before: {
          status: before?.status,
          decisionSource: before?.decisionSource ?? null,
          autoReasons: ((before?.autoDecision as { reasons?: Prisma.InputJsonValue } | null)?.reasons ?? null) as Prisma.InputJsonValue,
        },
        after: { status: decision, reason, kycTier: revoked ? 'TIER_0' : tier, userId: before?.userId ?? null },
        ipAddress,
      },
      tx,
    );
    if (before?.business) {
      const b = before.business;
      await tx.notification.create({ data: { userId: b.ownerId, channel: 'IN_APP', title: decision === 'APPROVED' ? 'Business verified' : 'Business verification needs changes', body: decision === 'APPROVED' ? `${b.tradingName} has been verified.` : `${b.tradingName}: ${reason}`, data: { kind: 'KYB', businessId: b.id } } });
    }
    return { userId: before?.userId ?? null, tier };
  }, TX_OPTIONS);
  if (result.userId) {
    await prisma.notification.create({
      data: {
        userId: result.userId,
        channel: 'IN_APP',
        title: decision === 'APPROVED' ? 'Identity verified' : 'Verification not approved',
        body:
          decision === 'APPROVED'
            ? result.tier === 'TIER_2'
              ? 'You are fully verified. Higher limits are now active.'
              : 'Your identity is verified. You can now send money.'
            : `We could not verify your identity: ${reason}`,
        data: { kind: 'KYC' },
      },
    });
  }
  return prisma.kycSubmission.findUniqueOrThrow({ where: { id } });
}

const reasonBody = z.object({ reason: z.string().trim().min(5).max(500) });

/** Every officer decision carries a reason: it goes to the audit log. */
kycReviewRouter.post('/kyc/:id/approve', async (req, res) => {
  const { reason } = reasonBody.parse(req.body);
  res.json(await decide(String(req.params.id), req.admin!.id, 'APPROVED', reason, req.ip));
});

/** Rejects a pending case, or revokes one the engine approved automatically. */
kycReviewRouter.post('/kyc/:id/reject', async (req, res) => {
  const { reason } = reasonBody.parse(req.body);
  res.json(await decide(String(req.params.id), req.admin!.id, 'REJECTED', reason, req.ip));
});
