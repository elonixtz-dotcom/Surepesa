import { Router } from 'express';
import { KycStatus } from '@prisma/client';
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

kycReviewRouter.get('/kyc', async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const status = z.nativeEnum(KycStatus).default('PENDING').parse(req.query.status || undefined);
  // While a customer is still taking their selfie the case is theirs, not the queue's.
  const where = status === 'PENDING' ? { status, stage: { in: ['IN_REVIEW', 'DETAILS'] as ('IN_REVIEW' | 'DETAILS')[] } } : { status };
  const [total, items] = await Promise.all([
    prisma.kycSubmission.count({ where }),
    prisma.kycSubmission.findMany({ relationLoadStrategy: 'join',
      where,
      skip,
      take,
      orderBy: { submittedAt: status === 'PENDING' ? 'asc' : 'desc' }, // oldest first while waiting
      include: { user: { select: userSelect }, business: { select: { id: true, tradingName: true, merchantCode: true } }, _count: { select: { documents: true } }, checks: { orderBy: { createdAt: 'asc' } } },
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
      customer: k.user ? { id: k.user.id, name: displayName(k.user), phoneNumber: k.user.phoneNumber } : null,
      business: k.business,
      submittedAt: k.submittedAt,
    })),
  });
});

kycReviewRouter.get('/kyc/:id', async (req, res) => {
  const k = await prisma.kycSubmission.findUnique({ relationLoadStrategy: 'join',
    where: { id: String(req.params.id) },
    include: {
      user: { select: { ...userSelect, kycTier: true } },
      business: { select: { id: true, tradingName: true, legalName: true, merchantCode: true } },
      documents: true,
      checks: { orderBy: { createdAt: 'asc' } },
      reviewedBy: { select: { fullName: true } },
    },
  });
  if (!k) throw new AppError('KYC_NOT_FOUND', 'Submission not found', 404);
  await audit({ actorId: req.admin!.id, action: 'KYC_VIEWED', entityType: 'KycSubmission', entityId: k.id, ipAddress: req.ip });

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
      ? { id: k.user.id, name: displayName(k.user), phoneNumber: k.user.phoneNumber, email: k.user.email, profileDateOfBirth: k.user.profile?.dateOfBirth, joinedAt: k.user.createdAt, kycTier: k.user.kycTier }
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

async function decide(id: string, adminId: string, decision: 'APPROVED' | 'REJECTED', reason?: string) {
  const result = await prisma.$transaction(async (tx) => {
    const before = await tx.kycSubmission.findUnique({ where: { id }, select: { status: true, userId: true, business: { select: { id: true, ownerId: true, tradingName: true } } } });
    const { tier } = await applyManualDecision(tx, id, adminId, decision, reason);
    await audit(
      {
        actorId: adminId,
        action: decision === 'APPROVED' ? 'KYC_APPROVED' : 'KYC_REJECTED',
        entityType: 'KycSubmission',
        entityId: id,
        before: { status: before?.status },
        after: { status: decision, reason, kycTier: tier },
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

kycReviewRouter.post('/kyc/:id/approve', async (req, res) => {
  res.json(await decide(String(req.params.id), req.admin!.id, 'APPROVED'));
});

kycReviewRouter.post('/kyc/:id/reject', async (req, res) => {
  const { reason } = z.object({ reason: z.string().trim().min(5).max(500) }).parse(req.body);
  res.json(await decide(String(req.params.id), req.admin!.id, 'REJECTED', reason));
});
