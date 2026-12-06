import { afterAll, describe, expect, it, vi } from 'vitest';
import { randomBytes, randomUUID } from 'node:crypto';

// Selfies go to object storage in production; tests keep them in memory.
vi.mock('../src/lib/storage', () => ({
  putObject: vi.fn(async () => undefined),
  presignGet: vi.fn(async () => 'https://storage.invalid/presigned'),
}));

import { prisma, TX_OPTIONS } from '../src/lib/prisma';
import { deposit, sendMoney } from '../src/services/payment.service';
import { setPin } from '../src/services/pin.service';
import {
  applyManualDecision,
  getKycStatus,
  startLivenessSession,
  startNidaVerification,
  submitSelfie,
} from '../src/modules/kyc/kyc.service';

/**
 * Automated KYC (NIDA + selfie liveness + face match) against a real database.
 * Point DATABASE_URL at a Neon test branch, never production.
 */
const hasDb = Boolean(process.env.DATABASE_URL);
const TZS = (major: number) => BigInt(major) * 100n;
const phone = () => `+2557${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;
const DOB = '1990-01-15';
/** A fresh NIN for this run; the last two digits pick the simulator's behaviour. */
const nin = (suffix: string) => `19900115${String(Math.floor(Math.random() * 1e10)).padStart(10, '0')}${suffix}`;
const selfie = () => randomBytes(20_000);
const person = { firstName: 'Amani', lastName: 'Kweka', dateOfBirth: DOB };

async function newUser(tier: 'TIER_0' | 'TIER_1' = 'TIER_0') {
  const user = await prisma.user.create({
    data: {
      phoneNumber: phone(),
      status: 'ACTIVE',
      kycStatus: tier === 'TIER_1' ? 'APPROVED' : 'NOT_STARTED',
      kycTier: tier,
      paymentMethods: {
        create: { type: 'MOBILE_MONEY', provider: 'SIMULATED', accountNumber: `07${randomUUID().slice(0, 8)}`, maskedNumber: '07** *** ***', status: 'VERIFIED' },
      },
    },
    include: { paymentMethods: true },
  });
  await setPin(user.id, '4839');
  return user;
}

async function selfieStep(userId: string, submissionId: string, image = selfie()) {
  const session = await startLivenessSession(userId, submissionId);
  return submitSelfie(userId, submissionId, session.nonce, image, 'image/jpeg');
}

async function admin() {
  return prisma.adminUser.create({
    data: { email: `kyc-${randomUUID()}@example.test`, fullName: 'Test Compliance', passwordHash: 'x', role: 'COMPLIANCE' },
  });
}

describe.skipIf(!hasDb)('automated KYC (database)', () => {
  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('verifies NIDA + selfie automatically and unlocks TIER_2', { timeout: 180_000 }, async () => {
    const user = await newUser();
    const other = await newUser();
    await deposit({ userId: user.id, paymentMethodId: user.paymentMethods[0]!.id, amount: TZS(50_000), idempotencyKey: randomUUID() });
    await expect(sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_000), idempotencyKey: randomUUID() }))
      .rejects.toMatchObject({ code: 'KYC_REQUIRED' });

    const id = nin('12');
    const step1 = await startNidaVerification(user.id, { ...person, nin: id });
    expect(step1).toMatchObject({ outcome: 'SELFIE_REQUIRED', nidaStatus: 'PASSED' });
    expect((await getKycStatus(user.id)).submission).toMatchObject({ stage: 'AWAITING_SELFIE', idNumber: `1990****12` });

    expect(await selfieStep(user.id, step1.submissionId)).toEqual({ outcome: 'APPROVED', kycTier: 'TIER_2' });
    const after = await prisma.user.findUniqueOrThrow({ where: { id: user.id } });
    expect(after).toMatchObject({ kycStatus: 'APPROVED', kycTier: 'TIER_2' });
    expect(after.nationalIdHash).toMatch(/^[0-9a-f]{64}$/);
    const submission = await prisma.kycSubmission.findUniqueOrThrow({ where: { id: step1.submissionId }, include: { checks: true } });
    expect(submission).toMatchObject({ status: 'APPROVED', stage: 'DECIDED', decisionSource: 'AUTOMATED' });
    expect(submission.checks.map((c) => c.kind).sort()).toEqual(['FACE_MATCH', 'LIVENESS', 'NIDA_LOOKUP']);

    const sent = await sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_000), idempotencyKey: randomUUID() });
    expect(sent.status).toBe('SUCCESS');
    await expect(startNidaVerification(user.id, { ...person, nin: id })).rejects.toMatchObject({ code: 'KYC_ALREADY_APPROVED' });
  });

  it('refers a name mismatch to an officer without revealing the registry record', { timeout: 120_000 }, async () => {
    const user = await newUser();
    const result = await startNidaVerification(user.id, { ...person, nin: nin('11') });
    expect(result.outcome).toBe('IN_REVIEW'); // never rejected automatically
    expect(JSON.stringify(result)).not.toContain('Rehema');
    expect((await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).kycStatus).toBe('PENDING');

    await expect(startNidaVerification(user.id, { ...person, dateOfBirth: '1991-01-15', nin: nin('12') }))
      .rejects.toMatchObject({ code: 'NIN_DOB_MISMATCH' });
    await expect(startNidaVerification(user.id, { ...person, nin: '123' })).rejects.toMatchObject({ code: 'INVALID_NIN' });
  });

  it('limits NIDA lookups to three a day', { timeout: 120_000 }, async () => {
    const user = await newUser();
    for (let i = 0; i < 3; i++) await startNidaVerification(user.id, { ...person, nin: nin('00') });
    await expect(startNidaVerification(user.id, { ...person, nin: nin('12') })).rejects.toMatchObject({ code: 'NIDA_LOOKUP_LIMIT' });
  });

  it('binds selfies to a fresh session, refuses replays, and hands repeated failures to a person', { timeout: 240_000 }, async () => {
    const user = await newUser();
    const { submissionId } = await startNidaVerification(user.id, { ...person, nin: nin('12') });

    await expect(submitSelfie(user.id, submissionId, 'f'.repeat(32), selfie(), 'image/jpeg')).rejects.toMatchObject({ code: 'LIVENESS_SESSION_EXPIRED' });
    const session = await startLivenessSession(user.id, submissionId);

    // A tiny image fails liveness: retry offered.
    const r1 = await submitSelfie(user.id, submissionId, session.nonce, Buffer.alloc(2_000, 3), 'image/jpeg');
    expect(r1).toMatchObject({ outcome: 'RETRY', attemptsLeft: 2 });
    await expect(submitSelfie(user.id, submissionId, session.nonce, selfie(), 'image/jpeg')).rejects.toMatchObject({ code: 'LIVENESS_SESSION_EXPIRED' });

    // The same picture twice is a replay.
    const image = selfie();
    const otherUser = await newUser();
    const o = await startNidaVerification(otherUser.id, { ...person, nin: nin('12') });
    expect((await selfieStep(otherUser.id, o.submissionId, image)).outcome).toBe('APPROVED');
    expect(await selfieStep(user.id, submissionId, image)).toMatchObject({ outcome: 'RETRY', attemptsLeft: 1, message: expect.stringMatching(/used before/) });

    expect((await selfieStep(user.id, submissionId, Buffer.alloc(3_000, 9))).outcome).toBe('IN_REVIEW');
    const status = await getKycStatus(user.id);
    expect(status.submission).toMatchObject({ stage: 'IN_REVIEW', selfieAttemptsLeft: 0 });

    // A compliance officer approves without a passed selfie: TIER_1 only.
    const officer = await admin();
    const { tier } = await prisma.$transaction((tx) => applyManualDecision(tx, submissionId, officer.id, 'APPROVED'), TX_OPTIONS);
    expect(tier).toBe('TIER_1');
    expect(await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).toMatchObject({ kycStatus: 'APPROVED', kycTier: 'TIER_1' });
  });

  it('sends inconclusive face matches and duplicate identities to review', { timeout: 240_000 }, async () => {
    const grey = await newUser();
    const g = await startNidaVerification(grey.id, { ...person, nin: nin('44') });
    expect((await selfieStep(grey.id, g.submissionId)).outcome).toBe('IN_REVIEW');

    const first = await newUser();
    const shared = nin('12');
    const f = await startNidaVerification(first.id, { ...person, nin: shared });
    expect((await selfieStep(first.id, f.submissionId)).outcome).toBe('APPROVED');

    const second = await newUser();
    const s = await startNidaVerification(second.id, { ...person, nin: shared });
    expect(s.outcome).toBe('SELFIE_REQUIRED');
    expect((await selfieStep(second.id, s.submissionId)).outcome).toBe('IN_REVIEW');
    const officer = await admin();
    await expect(prisma.$transaction((tx) => applyManualDecision(tx, s.submissionId, officer.id, 'APPROVED'), TX_OPTIONS))
      .rejects.toMatchObject({ code: 'NIN_ON_ANOTHER_ACCOUNT' });
  });

  it('enforces TIER_1 limits and lets a TIER_1 customer upgrade', { timeout: 180_000 }, async () => {
    const user = await newUser('TIER_1');
    const other = await newUser();
    await deposit({ userId: user.id, paymentMethodId: user.paymentMethods[0]!.id, amount: TZS(3_000_000), idempotencyKey: randomUUID() });
    await expect(sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_500_000), idempotencyKey: randomUUID() }))
      .rejects.toMatchObject({ code: 'KYC_TRANSACTION_LIMIT' });
    const key = randomUUID();
    const ok = await sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_000_000), idempotencyKey: key });
    expect(ok.status).toBe('SUCCESS');

    // Upgrade: the customer stays APPROVED while the NIDA + selfie run.
    const up = await startNidaVerification(user.id, { ...person, nin: nin('12') });
    expect((await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).kycStatus).toBe('APPROVED');
    expect((await selfieStep(user.id, up.submissionId)).outcome).toBe('APPROVED');
    const big = await sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_500_000), idempotencyKey: randomUUID() });
    expect(big.status).toBe('SUCCESS');
    // An idempotent replay is never blocked by limits.
    expect((await sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_000_000), idempotencyKey: key })).id).toBe(ok.id);
  });
});
