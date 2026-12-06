import express, { Router } from 'express';
import { createHash, randomUUID } from 'node:crypto';
import { z } from 'zod';
import { KycDocumentType } from '@prisma/client';
import { env } from '../config/env';
import { prisma, TX_OPTIONS } from '../lib/prisma';
import { AppError } from '../lib/errors';
import { presignGet, putObject } from '../lib/storage';
import { requireAuth } from '../middleware/auth';
import { closeAbandonedSubmission, getKycStatus, startLivenessSession, startNidaVerification, submitSelfie } from '../modules/kyc/kyc.service';

export const kycRouter = Router();
kycRouter.use(requireAuth);

const MAX_DOCUMENT_BYTES = 5 * 1024 * 1024;
const ALLOWED_TYPES: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'application/pdf': 'pdf',
};

const submissionSchema = z.object({
  fullName: z.string().trim().min(3).max(120),
  dateOfBirth: z.coerce.date().optional(),
  idType: z.enum(['NATIONAL_ID', 'PASSPORT', 'DRIVING_LICENSE', 'VOTER_ID']),
  idNumber: z.string().trim().min(4).max(40),
});

async function loadOwnSubmission(userId: string, id: string) {
  const submission = await prisma.kycSubmission.findUnique({ where: { id }, include: { documents: true } });
  if (!submission || submission.userId !== userId) {
    throw new AppError('KYC_SUBMISSION_NOT_FOUND', 'KYC submission not found', 404);
  }
  return submission;
}

// ─────────────── automated NIDA + biometric verification ───────────────

/** Where the customer stands: status, tier, limits and the next step. */
kycRouter.get('/status', async (req, res) => {
  res.json(await getKycStatus(req.user!.id));
});

const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use YYYY-MM-DD');
const nidaSchema = z.object({
  firstName: z.string().trim().min(2).max(40),
  middleName: z.string().trim().max(40).optional().transform((v) => v || undefined),
  lastName: z.string().trim().min(2).max(40),
  dateOfBirth: isoDate,
  nin: z.string().trim().min(20).max(26),
});

/** Step 1: NIDA lookup. On success the submission waits for a selfie; a mismatch goes to an officer (IN_REVIEW). */
kycRouter.post('/nida', async (req, res) => {
  const result = await startNidaVerification(req.user!.id, nidaSchema.parse(req.body));
  res.status(201).json(result);
});

/** Step 2a: a 5-minute capture session; the selfie upload must quote its nonce. */
kycRouter.post('/submissions/:id/liveness-session', async (req, res) => {
  res.status(201).json(await startLivenessSession(req.user!.id, String(req.params.id)));
});

/** Step 2b: the selfie as the raw body (image/jpeg or image/png), `?nonce=` from step 2a. */
kycRouter.put(
  '/submissions/:id/selfie',
  express.raw({ type: ['image/jpeg', 'image/png'], limit: MAX_DOCUMENT_BYTES }),
  async (req, res) => {
    const mimeType = req.headers['content-type']?.split(';')[0] ?? '';
    if (!['image/jpeg', 'image/png'].includes(mimeType) || !Buffer.isBuffer(req.body) || req.body.length === 0) {
      throw new AppError('INVALID_SELFIE', 'Upload a JPEG or PNG selfie up to 5 MB');
    }
    const nonce = z.string().min(1).parse(req.query.nonce);
    res.json(await submitSelfie(req.user!.id, String(req.params.id), nonce, req.body, mimeType));
  },
);

// ─────────────── document upload + staff review (passport, licence, voter ID) ───────────────

/** Starts a KYC submission; documents are uploaded to it afterwards. */
kycRouter.post('/submissions', async (req, res) => {
  const input = submissionSchema.parse(req.body);
  const user = req.user!;
  if (user.kycStatus === 'APPROVED') throw new AppError('KYC_ALREADY_APPROVED', 'Your identity is already verified', 409);
  await closeAbandonedSubmission(user.id); // a NIDA attempt left waiting for a selfie
  const open = await prisma.kycSubmission.findFirst({ where: { userId: user.id, status: 'PENDING' }, select: { id: true } });
  if (open) throw new AppError('KYC_ALREADY_PENDING', 'A verification is already under review', 409);

  const submission = await prisma.$transaction(async (tx) => {
    const created = await tx.kycSubmission.create({ data: { ...input, userId: user.id, status: 'PENDING', stage: 'IN_REVIEW' } });
    await tx.user.update({ where: { id: user.id }, data: { kycStatus: 'PENDING' } });
    return created;
  }, TX_OPTIONS);
  res.status(201).json(submission);
});

/**
 * Uploads one document as the raw request body, e.g.
 *   PUT /v1/kyc/submissions/:id/documents/NATIONAL_ID   (Content-Type: image/jpeg)
 * The file goes to the private bucket; only its key and checksum are stored in Postgres.
 */
kycRouter.put(
  '/submissions/:id/documents/:type',
  express.raw({ type: Object.keys(ALLOWED_TYPES), limit: MAX_DOCUMENT_BYTES }),
  async (req, res) => {
    const type = z.nativeEnum(KycDocumentType).parse(req.params.type);
    const submission = await loadOwnSubmission(req.user!.id, String(req.params.id));
    if (submission.status !== 'PENDING') {
      throw new AppError('KYC_SUBMISSION_CLOSED', 'This submission has already been reviewed', 409);
    }
    const mimeType = req.headers['content-type']?.split(';')[0] ?? '';
    const extension = ALLOWED_TYPES[mimeType];
    if (!extension || !Buffer.isBuffer(req.body) || req.body.length === 0) {
      throw new AppError('INVALID_DOCUMENT', 'Upload a JPEG, PNG or PDF file up to 5 MB');
    }

    const body: Buffer = req.body;
    const storageKey = `users/${req.user!.id}/kyc/${submission.id}/${type.toLowerCase()}-${randomUUID()}.${extension}`;
    await putObject(env.KYC_BUCKET, storageKey, body, mimeType);

    const document = await prisma.kycDocument.create({
      data: {
        submissionId: submission.id,
        type,
        storageKey,
        mimeType,
        sizeBytes: body.length,
        sha256: createHash('sha256').update(body).digest('hex'),
      },
    });
    res.status(201).json({ id: document.id, type: document.type, sizeBytes: document.sizeBytes, sha256: document.sha256 });
  },
);

/** The user's own submission, with 5-minute presigned links to their documents. */
kycRouter.get('/submissions/:id', async (req, res) => {
  const submission = await loadOwnSubmission(req.user!.id, String(req.params.id));
  const documents = await Promise.all(
    submission.documents.map(async (d) => ({
      id: d.id,
      type: d.type,
      mimeType: d.mimeType,
      sizeBytes: d.sizeBytes,
      url: await presignGet(env.KYC_BUCKET, d.storageKey),
    })),
  );
  res.json({ ...submission, documents });
});
