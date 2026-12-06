import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { KycCheck, KycCheckKind, KycCheckStatus, KycSubmission, Prisma } from '@prisma/client';
import { env } from '../../config/env';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { putObject } from '../../lib/storage';
import { NidaAdapter, NidaLookupResult, simulatedNida } from '../../providers/simulated-nida';
import { BiometricAdapter, simulatedBiometrics } from '../../providers/simulated-biometrics';
import { sha256Hex, safeEqualHex } from '../../lib/secrets';
import { audit } from '../../admin/audit';
import {
  AutoDecision,
  CheckEvidence,
  ageOn,
  compareNames,
  decideAutomatically,
  faceMatchDecision,
  livenessDecision,
  LIVENESS_SESSION_SECONDS,
  MAX_NIDA_LOOKUPS_PER_DAY,
  MAX_SELFIE_ATTEMPTS,
  MINIMUM_AGE,
  ninDateOfBirth,
  normaliseNin,
  TIER_LIMITS,
} from './kyc.rules';

/**
 * Automated identity verification (architecture: simulation-first).
 *
 *   1. NIDA lookup: the NIN must exist, carry the declared date of birth and the declared
 *      first and last name. One NIDA identity per SurePesa account.
 *   2. Selfie: a fresh capture session (nonce, 5 minutes), liveness, and a face match against
 *      the registry photo. Replayed images are refused.
 *   3. Decision (`decideAutomatically`): every rule clearly met → approved automatically at
 *      TIER_2. Anything else (a failed, inconclusive or missing check, or KYC_AUTO_APPROVE off)
 *      → a compliance officer decides. The engine never rejects anyone.
 *
 * Every automatic decision is stored on the submission (`autoDecision`) and written to the
 * audit log with its reasons, thresholds and the provider evidence it relied on.
 *
 * Every check is stored (KycCheck) with its score and reason; registry fields are staff-only.
 */

let nida: NidaAdapter = simulatedNida;
let biometrics: BiometricAdapter = simulatedBiometrics;
/** Test hooks. */
export function setKycAdapters(a: { nida?: NidaAdapter; biometrics?: BiometricAdapter }): void {
  if (a.nida) nida = a.nida;
  if (a.biometrics) biometrics = a.biometrics;
}

export const ninHash = (nin: string) => sha256Hex(`surepesa-nin:${nin}`);

const autoConfig = () => ({
  enabled: env.KYC_AUTO_APPROVE === 'true',
  livenessPass: env.KYC_LIVENESS_PASS,
  faceMatchPass: env.KYC_FACE_MATCH_PASS,
});

function evidenceOf(c: KycCheck): CheckEvidence {
  const d = c.details as { providerRef?: string } | null;
  return { checkId: c.id, kind: c.kind, provider: c.provider, status: c.status, score: c.score, reasonCode: c.reasonCode, providerRef: d?.providerRef ?? null };
}

/** Stores the engine's verdict on the submission and in the audit log (actor: SYSTEM). */
async function recordAutoDecision(db: Prisma.TransactionClient, submissionId: string, userId: string, decision: AutoDecision, extra: Record<string, string> = {}) {
  await db.kycSubmission.update({ where: { id: submissionId }, data: { autoDecision: decision as unknown as Prisma.InputJsonValue } });
  await audit(
    {
      actorType: 'SYSTEM',
      action: decision.outcome === 'APPROVE' ? 'KYC_AUTO_APPROVED' : 'KYC_AUTO_REFERRED',
      entityType: 'KycSubmission',
      entityId: submissionId,
      after: { userId, ...extra, ...(decision as unknown as Record<string, Prisma.InputJsonValue>) },
    },
    db,
  );
}
const maskNin = (nin: string) => `${nin.slice(0, 4)}****${nin.slice(-2)}`;

const OPEN_STAGES = ['AWAITING_SELFIE', 'IN_REVIEW', 'DETAILS'] as const;

async function openSubmission(userId: string) {
  return prisma.kycSubmission.findFirst({
    where: { userId, status: 'PENDING', stage: { in: [...OPEN_STAGES] } },
    orderBy: { submittedAt: 'desc' },
    include: { checks: { orderBy: { createdAt: 'asc' } } },
  });
}

/** Latest check of each kind: retries add rows, the newest one counts. */
function latestChecks(checks: KycCheck[]): Map<KycCheckKind, KycCheck> {
  const m = new Map<KycCheckKind, KycCheck>();
  for (const c of [...checks].sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime())) m.set(c.kind, c);
  return m;
}

const CUSTOMER_REASONS: Record<string, string> = {
  NIN_NOT_FOUND: 'NIDA has no record of this number. Check it against your ID card.',
  NAME_MISMATCH: 'The name does not match the NIDA record for this number. Enter it exactly as on your ID card.',
  DOB_MISMATCH: 'The date of birth does not match the NIDA record for this number.',
  LOW_QUALITY: 'The photo was too dark or blurry. Find good light and hold the phone at eye level.',
  NO_FACE: 'We could not see your face clearly. Remove glasses or a hat and look straight at the camera.',
  SPOOF_SUSPECTED: 'Take a live selfie, not a photo of a picture or a screen.',
  REPLAY_DETECTED: 'This photo was used before. Take a new selfie now.',
  LOW_SIMILARITY: 'Your selfie did not match your NIDA photo clearly. Try again in good light.',
};

/** What the customer sees: stage, limits and next step. Never registry data. */
export async function getKycStatus(userId: string) {
  const user = await prisma.user.findUniqueOrThrow({ where: { id: userId } });
  const latest = await prisma.kycSubmission.findFirst({
    where: { userId },
    orderBy: { submittedAt: 'desc' },
    include: { checks: true },
  });
  const limits = TIER_LIMITS[user.kycTier];
  return {
    kycStatus: user.kycStatus,
    kycTier: user.kycTier,
    limits: { perTransaction: limits.perTransaction.toString(), daily: limits.daily.toString(), currency: 'TZS' },
    canUpgrade: user.kycTier !== 'TIER_2',
    submission: latest
      ? {
          id: latest.id,
          status: latest.status,
          stage: latest.stage,
          idType: latest.idType,
          idNumber: latest.idType === 'NATIONAL_ID' ? maskNin(latest.idNumber) : latest.idNumber,
          selfieAttemptsLeft: Math.max(0, MAX_SELFIE_ATTEMPTS - latest.selfieAttempts),
          rejectionReason: latest.rejectionReason,
          checks: [...latestChecks(latest.checks).values()].map((c) => ({ kind: c.kind, status: c.status })),
          submittedAt: latest.submittedAt,
        }
      : null,
  };
}

/** Closes a submission the customer abandoned before the selfie, so they can start again. */
async function supersede(tx: Prisma.TransactionClient, id: string): Promise<void> {
  await tx.kycSubmission.update({
    where: { id },
    data: { status: 'REJECTED', stage: 'DECIDED', decisionSource: 'AUTOMATED', rejectionReason: 'Replaced by a newer attempt', livenessNonce: null },
  });
  await audit({ actorType: 'SYSTEM', action: 'KYC_SUBMISSION_SUPERSEDED', entityType: 'KycSubmission', entityId: id, after: { reason: 'Customer started a new attempt' } }, tx);
}

/** A case the customer may still replace: no selfie yet, or referred straight after a NIDA mismatch. */
function replaceable(s: KycSubmission): boolean {
  if (s.stage === 'AWAITING_SELFIE') return true;
  const d = s.autoDecision as { step?: string } | null;
  return s.stage === 'IN_REVIEW' && s.selfieAttempts === 0 && d?.step === 'NIDA';
}

export async function closeAbandonedSubmission(userId: string): Promise<void> {
  const open = await openSubmission(userId);
  if (open?.stage === 'AWAITING_SELFIE') await prisma.$transaction((tx) => supersede(tx, open.id), TX_OPTIONS);
}

export interface NidaInput {
  firstName: string;
  middleName?: string;
  lastName: string;
  dateOfBirth: string; // YYYY-MM-DD
  nin: string;
}

/** Step 1: checks the NIN with NIDA and opens a submission that waits for the selfie. */
export async function startNidaVerification(userId: string, input: NidaInput) {
  const user = await prisma.user.findUniqueOrThrow({ where: { id: userId } });
  if (user.status !== 'ACTIVE') throw new AppError('ACCOUNT_NOT_ACTIVE', 'Your account is not active', 403);
  if (user.kycTier === 'TIER_2') throw new AppError('KYC_ALREADY_APPROVED', 'Your identity is already fully verified', 409);

  const nin = normaliseNin(input.nin);
  if (!nin) throw new AppError('INVALID_NIN', 'Enter the 20-digit NIDA number from your ID card', 400);
  const ninDob = ninDateOfBirth(nin);
  if (!ninDob) throw new AppError('INVALID_NIN', 'This is not a valid NIDA number', 400);
  if (ninDob !== input.dateOfBirth) {
    throw new AppError('NIN_DOB_MISMATCH', 'Your NIDA number does not match the date of birth you entered', 400);
  }
  if (ageOn(input.dateOfBirth, new Date()) < MINIMUM_AGE) {
    throw new AppError('UNDERAGE', `You must be at least ${MINIMUM_AGE} to verify an account`, 403);
  }

  const open = await openSubmission(userId);
  if (open && !replaceable(open)) {
    throw new AppError('KYC_ALREADY_PENDING', 'A verification is already being reviewed', 409);
  }
  const recentLookups = await prisma.kycCheck.count({
    where: { kind: 'NIDA_LOOKUP', createdAt: { gte: new Date(Date.now() - 24 * 3600_000) }, submission: { userId } },
  });
  if (recentLookups >= MAX_NIDA_LOOKUPS_PER_DAY) {
    throw new AppError('NIDA_LOOKUP_LIMIT', 'Too many NIDA checks today. Try again tomorrow or contact support.', 429);
  }

  let result: NidaLookupResult;
  try {
    result = await nida.lookup({ nin }, input);
  } catch (err) {
    result = { status: 'UNAVAILABLE', reason: err instanceof Error ? err.message : 'NIDA lookup failed' };
  }

  const checks: Array<{ kind: KycCheckKind; status: KycCheckStatus; score?: number; reasonCode?: string; details?: Prisma.InputJsonValue }> = [];
  if (result.status === 'FOUND') {
    const names = compareNames(input, result.record);
    const dobOk = result.record.dateOfBirth === input.dateOfBirth;
    checks.push({
      kind: 'NIDA_LOOKUP',
      status: dobOk ? names.status : 'FAILED',
      score: dobOk ? names.score : 0,
      reasonCode: dobOk ? names.reasonCode : 'DOB_MISMATCH',
      details: {
        providerRef: result.providerRef,
        photoRef: result.record.photoRef,
        registry: {
          firstName: result.record.firstName,
          middleName: result.record.middleName ?? null,
          lastName: result.record.lastName,
          dateOfBirth: result.record.dateOfBirth,
          sex: result.record.sex,
        },
      },
    });
  } else if (result.status === 'NOT_FOUND') {
    checks.push({ kind: 'NIDA_LOOKUP', status: 'FAILED', score: 0, reasonCode: 'NIN_NOT_FOUND', details: { providerRef: result.providerRef } });
  } else {
    checks.push({ kind: 'NIDA_LOOKUP', status: 'ERROR', reasonCode: 'PROVIDER_UNAVAILABLE', details: { reason: result.reason } });
  }

  // One NIDA identity per account: a second account with the same NIN goes to a person.
  const holder = await prisma.user.findUnique({ where: { nationalIdHash: ninHash(nin) }, select: { id: true } });
  if (holder && holder.id !== userId) {
    checks.push({ kind: 'DUPLICATE_IDENTITY', status: 'REVIEW', reasonCode: 'NIN_ON_ANOTHER_ACCOUNT', details: { otherUserId: holder.id } });
  }

  const nidaCheck = checks[0]!;
  // A clear NIDA mismatch is never rejected automatically: the case goes to an officer, and the
  // customer may correct a typing mistake and try again (within the daily lookup limit).
  const failed = nidaCheck.status === 'FAILED';
  const alreadyApproved = user.kycStatus === 'APPROVED'; // TIER_1 upgrading to TIER_2
  const fullName = [input.firstName, input.middleName, input.lastName].filter(Boolean).join(' ');

  const submission = await prisma.$transaction(async (tx) => {
    if (open) await supersede(tx, open.id);
    const created = await tx.kycSubmission.create({
      data: {
        userId,
        fullName,
        dateOfBirth: new Date(`${input.dateOfBirth}T00:00:00Z`),
        idType: 'NATIONAL_ID',
        idNumber: nin,
        declaredData: { firstName: input.firstName, middleName: input.middleName ?? null, lastName: input.lastName },
        status: 'PENDING',
        stage: failed ? 'IN_REVIEW' : 'AWAITING_SELFIE',
        checks: { create: checks.map((c) => ({ ...c, provider: c.kind === 'DUPLICATE_IDENTITY' ? 'SUREPESA' : nida.name })) },
      },
      include: { checks: true },
    });
    if (failed) {
      const decision = decideAutomatically('NIDA', [...latestChecks(created.checks).values()].map(evidenceOf), autoConfig());
      await recordAutoDecision(tx, created.id, userId, decision);
    }
    if (!alreadyApproved) await tx.user.update({ where: { id: userId }, data: { kycStatus: 'PENDING' } });
    return created;
  }, TX_OPTIONS);

  if (failed) {
    const hint = CUSTOMER_REASONS[nidaCheck.reasonCode!] ?? 'We could not confirm this NIDA number automatically.';
    await notify(userId, 'Verification in review', 'A SurePesa officer is checking your details. This usually takes less than one working day.');
    return {
      submissionId: submission.id,
      outcome: 'IN_REVIEW' as const,
      nidaStatus: nidaCheck.status, // PASSED / REVIEW / ERROR / FAILED; never the registry's data
      message: `${hint} If you made a typing mistake, correct it and try again. Otherwise a SurePesa officer will review your details.`,
    };
  }
  return {
    submissionId: submission.id,
    outcome: 'SELFIE_REQUIRED' as const,
    nidaStatus: nidaCheck.status,
    message: 'Your NIDA number checks out. Now take a selfie so we can confirm it is you.',
  };
}

async function loadOwn(userId: string, submissionId: string): Promise<KycSubmission & { checks: KycCheck[] }> {
  const s = await prisma.kycSubmission.findUnique({ where: { id: submissionId }, include: { checks: true } });
  if (!s || s.userId !== userId) throw new AppError('KYC_SUBMISSION_NOT_FOUND', 'Verification not found', 404);
  return s;
}

/** Step 2a: a short-lived session the selfie must be bound to (stops pre-recorded uploads). */
export async function startLivenessSession(userId: string, submissionId: string) {
  const s = await loadOwn(userId, submissionId);
  if (s.stage !== 'AWAITING_SELFIE') throw new AppError('KYC_NOT_AWAITING_SELFIE', 'This verification is not waiting for a selfie', 409);
  const nonce = randomBytes(16).toString('hex');
  const expiresAt = new Date(Date.now() + LIVENESS_SESSION_SECONDS * 1000);
  await prisma.kycSubmission.update({ where: { id: s.id }, data: { livenessNonce: nonce, livenessNonceExpiresAt: expiresAt } });
  return {
    nonce,
    expiresAt,
    instructions: [
      'Find good light, with nothing bright behind you',
      'Hold the phone at eye level and look straight at the camera',
      'Remove sunglasses, hats and masks',
    ],
  };
}

export type SelfieOutcome =
  | { outcome: 'APPROVED'; kycTier: 'TIER_2' }
  | { outcome: 'IN_REVIEW'; message: string }
  | { outcome: 'RETRY'; attemptsLeft: number; message: string };

/** Step 2b: liveness + face match on a fresh selfie, then the decision. */
export async function submitSelfie(userId: string, submissionId: string, nonce: string, image: Buffer, mimeType: string): Promise<SelfieOutcome> {
  const s = await loadOwn(userId, submissionId);
  if (s.stage !== 'AWAITING_SELFIE') throw new AppError('KYC_NOT_AWAITING_SELFIE', 'This verification is not waiting for a selfie', 409);
  const valid =
    s.livenessNonce && s.livenessNonceExpiresAt && s.livenessNonceExpiresAt > new Date() && /^[0-9a-f]{32}$/.test(nonce) && safeEqualHex(s.livenessNonce, nonce);
  if (!valid) throw new AppError('LIVENESS_SESSION_EXPIRED', 'The selfie session expired. Start the camera again.', 409);
  // Consume the nonce: one selfie per session, even under concurrent uploads.
  const claimed = await prisma.kycSubmission.updateMany({
    where: { id: s.id, livenessNonce: nonce, stage: 'AWAITING_SELFIE' },
    data: { livenessNonce: null, livenessNonceExpiresAt: null, selfieAttempts: { increment: 1 } },
  });
  if (!claimed.count) throw new AppError('LIVENESS_SESSION_EXPIRED', 'The selfie session expired. Start the camera again.', 409);
  const attempts = s.selfieAttempts + 1;

  const digest = createHash('sha256').update(image).digest('hex');
  const replay = await prisma.kycDocument.findFirst({ where: { type: 'SELFIE', sha256: digest }, select: { id: true } });

  const extension = mimeType === 'image/png' ? 'png' : 'jpg';
  const storageKey = `users/${userId}/kyc/${s.id}/selfie-${randomUUID()}.${extension}`;
  await putObject(env.KYC_BUCKET, storageKey, image, mimeType);
  const selfieDoc = await prisma.kycDocument.create({ data: { submissionId: s.id, type: 'SELFIE', storageKey, mimeType, sizeBytes: image.length, sha256: digest } });

  const nidaCheck = s.checks.filter((c) => c.kind === 'NIDA_LOOKUP').at(-1);
  const photoRef = (nidaCheck?.details as { photoRef?: string } | null)?.photoRef;

  const cfg = autoConfig();
  const live = replay ? { score: 0, reasonCode: 'REPLAY_DETECTED' as const } : await biometrics.liveness(image, mimeType);
  const liveStatus: KycCheckStatus = replay ? 'FAILED' : live.reasonCode && live.reasonCode !== 'LOW_QUALITY' ? 'FAILED' : livenessDecision(live.score, cfg.livenessPass);
  const face = photoRef ? await biometrics.faceMatch(image, photoRef) : null;
  const faceStatus: KycCheckStatus = face ? faceMatchDecision(face.score, cfg.faceMatchPass) : 'ERROR';

  await prisma.kycCheck.createMany({
    data: [
      { submissionId: s.id, kind: 'LIVENESS', provider: biometrics.name, status: liveStatus, score: live.score, reasonCode: live.reasonCode ?? null },
      {
        submissionId: s.id,
        kind: 'FACE_MATCH',
        provider: biometrics.name,
        status: faceStatus,
        score: face?.score ?? null,
        reasonCode: face ? face.reasonCode ?? null : 'NO_REFERENCE',
      },
    ],
  });

  const selfieFailed = liveStatus === 'FAILED' || faceStatus === 'FAILED';
  if (selfieFailed && attempts < MAX_SELFIE_ATTEMPTS) {
    const reason = liveStatus === 'FAILED' ? live.reasonCode : face?.reasonCode;
    return {
      outcome: 'RETRY',
      attemptsLeft: MAX_SELFIE_ATTEMPTS - attempts,
      message: CUSTOMER_REASONS[reason ?? ''] ?? 'We could not confirm your selfie. Please try again.',
    };
  }

  const all = await prisma.kycCheck.findMany({ where: { submissionId: s.id } });
  let decision = decideAutomatically('SELFIE', [...latestChecks(all).values()].map(evidenceOf), cfg);
  const selfieRef = { selfieDocumentId: selfieDoc.id, selfieSha256: digest };
  if (decision.outcome === 'APPROVE') {
    try {
      const approved = decision;
      await prisma.$transaction(async (tx) => {
        await approve(s.id, userId, 'TIER_2', 'AUTOMATED', null, tx);
        await recordAutoDecision(tx, s.id, userId, approved, selfieRef);
      }, TX_OPTIONS);
      await notify(userId, 'Identity verified', 'You are fully verified. Higher limits are now active.');
      return { outcome: 'APPROVED', kycTier: 'TIER_2' };
    } catch (err) {
      // Another account claimed this NIN in the meantime: let a person look at it.
      if (!(err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002')) throw err;
      decision = { ...decision, outcome: 'REVIEW', tier: null, reasons: [{ code: 'NIN_ON_ANOTHER_ACCOUNT', detail: 'This NIN was verified on another account while this one was being checked' }] };
    }
  }
  const referred = decision;
  await prisma.$transaction(async (tx) => {
    await tx.kycSubmission.update({ where: { id: s.id }, data: { stage: 'IN_REVIEW' } });
    await recordAutoDecision(tx, s.id, userId, referred, selfieRef);
  }, TX_OPTIONS);
  await notify(userId, 'Verification in review', 'Thanks! A SurePesa officer is checking your details. This usually takes less than one working day.');
  return { outcome: 'IN_REVIEW', message: 'A SurePesa officer will finish checking your details, usually within one working day.' };
}

async function notify(userId: string, title: string, body: string): Promise<void> {
  await prisma.notification.create({ data: { userId, channel: 'IN_APP', title, body, data: { kind: 'KYC' } } });
}

/** Tier a manual approval grants: TIER_2 only if a selfie passed liveness and face match. */
export function tierForApproval(checks: KycCheck[]): 'TIER_1' | 'TIER_2' {
  const l = latestChecks(checks);
  return l.get('LIVENESS')?.status === 'PASSED' && l.get('FACE_MATCH')?.status === 'PASSED' && l.get('NIDA_LOOKUP')?.status === 'PASSED'
    ? 'TIER_2'
    : 'TIER_1';
}

async function approve(
  submissionId: string,
  userId: string,
  tier: 'TIER_1' | 'TIER_2',
  source: 'AUTOMATED' | 'MANUAL',
  adminId: string | null,
  tx?: Prisma.TransactionClient,
): Promise<void> {
  const work = async (db: Prisma.TransactionClient) => {
    const s = await db.kycSubmission.findUniqueOrThrow({ where: { id: submissionId } });
    await db.kycSubmission.update({
      where: { id: submissionId },
      data: { status: 'APPROVED', stage: 'DECIDED', decisionSource: source, reviewedById: adminId, reviewedAt: new Date(), rejectionReason: null },
    });
    const current = await db.user.findUniqueOrThrow({ where: { id: userId }, select: { kycTier: true } });
    const keep = current.kycTier === 'TIER_2' ? 'TIER_2' : tier; // never downgrade
    await db.user.update({
      where: { id: userId },
      data: {
        kycStatus: 'APPROVED',
        kycTier: keep,
        ...(s.idType === 'NATIONAL_ID' && normaliseNin(s.idNumber) ? { nationalIdHash: ninHash(normaliseNin(s.idNumber)!) } : {}),
      },
    });
  };
  if (tx) await work(tx);
  else await prisma.$transaction(work, TX_OPTIONS);
  if (!tx) {
    await notify(userId, 'Identity verified', tier === 'TIER_2' ? 'You are fully verified. Higher limits are now active.' : 'Your identity is verified. You can now send money.');
  }
}

/**
 * Compliance officer's decision (admin route). Returns the tier granted, if approved.
 *
 * An officer may also reject a case the engine approved automatically (`revoked`): the
 * customer loses their verification (TIER_0) and the NIN is released from the account.
 */
export async function applyManualDecision(
  tx: Prisma.TransactionClient,
  submissionId: string,
  adminId: string,
  decision: 'APPROVED' | 'REJECTED',
  reason?: string,
): Promise<{ tier: 'TIER_1' | 'TIER_2' | null; revoked?: boolean }> {
  await tx.$queryRaw`SELECT id FROM kyc_submissions WHERE id = ${submissionId}::uuid FOR UPDATE`;
  const s = await tx.kycSubmission.findUnique({ where: { id: submissionId }, include: { checks: true, documents: { select: { type: true } } } });
  if (!s) throw new AppError('KYC_NOT_FOUND', 'Submission not found', 404);
  if (decision === 'REJECTED' && s.status === 'APPROVED' && s.decisionSource === 'AUTOMATED' && s.userId) {
    await tx.kycSubmission.update({
      where: { id: s.id },
      data: { status: 'REJECTED', decisionSource: 'MANUAL', reviewedById: adminId, reviewedAt: new Date(), rejectionReason: reason ?? null },
    });
    await tx.user.update({ where: { id: s.userId }, data: { kycStatus: 'REJECTED', kycTier: 'TIER_0', nationalIdHash: null } });
    return { tier: null, revoked: true };
  }
  if (s.status !== 'PENDING') throw new AppError('ALREADY_REVIEWED', `Submission is already ${s.status.toLowerCase()}`, 409);
  if (decision === 'APPROVED') {
    if (s.businessId && (s.stage !== 'IN_REVIEW' || !s.documents.some(d => d.type === 'BUSINESS_REGISTRATION' || d.type === 'TIN_CERTIFICATE'))) {
      throw new AppError('KYB_DOCUMENT_REQUIRED', 'A submitted business registration or TIN certificate is required', 409);
    }
    if (!s.businessId && s.idType === 'NATIONAL_ID') {
      const n = normaliseNin(s.idNumber);
      const holder = n ? await tx.user.findUnique({ where: { nationalIdHash: ninHash(n) }, select: { id: true } }) : null;
      if (holder && holder.id !== s.userId) {
        throw new AppError('NIN_ON_ANOTHER_ACCOUNT', 'This NIDA number is already verified on another account. Close or merge that account first.', 409);
      }
    }
    const tier = tierForApproval(s.checks);
    if (s.userId) await approve(s.id, s.userId, tier, 'MANUAL', adminId, tx);
    else {
      await tx.kycSubmission.update({
        where: { id: s.id },
        data: { status: 'APPROVED', stage: 'DECIDED', decisionSource: 'MANUAL', reviewedById: adminId, reviewedAt: new Date() },
      });
    }
    if (s.businessId) await tx.business.update({ where: { id: s.businessId }, data: { kycStatus: 'APPROVED' } });
    return { tier: s.userId ? tier : null };
  }
  await tx.kycSubmission.update({
    where: { id: s.id },
    data: { status: 'REJECTED', stage: 'DECIDED', decisionSource: 'MANUAL', reviewedById: adminId, reviewedAt: new Date(), rejectionReason: reason ?? null, livenessNonce: null },
  });
  if (s.userId) {
    const u = await tx.user.findUniqueOrThrow({ where: { id: s.userId }, select: { kycStatus: true } });
    // A TIER_1 customer whose upgrade is rejected keeps their existing verification.
    if (u.kycStatus !== 'APPROVED') await tx.user.update({ where: { id: s.userId }, data: { kycStatus: 'REJECTED' } });
  }
  if (s.businessId) await tx.business.update({ where: { id: s.businessId }, data: { kycStatus: 'REJECTED' } });
  return { tier: null };
}
