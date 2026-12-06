import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { randomBytes, randomUUID } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import type { Server } from 'node:http';

// Selfies go to object storage in production; tests keep them in memory.
vi.mock('../src/lib/storage', () => ({
  putObject: vi.fn(async () => undefined),
  presignGet: vi.fn(async () => 'https://storage.invalid/presigned'),
}));

import { env } from '../src/config/env';
import { prisma } from '../src/lib/prisma';
import { hashPassword } from '../src/lib/password';
import { createApp } from '../src/app';
import { deposit, sendMoney } from '../src/services/payment.service';
import { setPin } from '../src/services/pin.service';
import { startLivenessSession, startNidaVerification, submitSelfie } from '../src/modules/kyc/kyc.service';
import { decideReactivation, requestReactivation, suspendUser } from '../src/admin/suspension';

/**
 * Automatic KYC decisions and admin oversight, against a real database.
 * Point DATABASE_URL at a Neon test branch (dev-mvp-v2), never the live one.
 */
const hasDb = Boolean(process.env.DATABASE_URL);
/** The switch is read on every decision, so a test can flip it. */
const mutableEnv = env as { KYC_AUTO_APPROVE: 'true' | 'false' };
const TZS = (major: number) => BigInt(major) * 100n;
const phone = () => `+2557${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;
const nin = (suffix: string) => `19900115${String(Math.floor(Math.random() * 1e10)).padStart(10, '0')}${suffix}`;
const person = { firstName: 'Neema', lastName: 'Mollel', dateOfBirth: '1990-01-15' };

async function newUser() {
  const user = await prisma.user.create({
    data: {
      phoneNumber: phone(),
      status: 'ACTIVE',
      paymentMethods: {
        create: { type: 'MOBILE_MONEY', provider: 'SIMULATED', accountNumber: `07${randomUUID().slice(0, 8)}`, maskedNumber: '07** *** ***', status: 'VERIFIED' },
      },
    },
    include: { paymentMethods: true },
  });
  await setPin(user.id, '4839');
  return user;
}

async function selfieStep(userId: string, submissionId: string) {
  const s = await startLivenessSession(userId, submissionId);
  return submitSelfie(userId, submissionId, s.nonce, randomBytes(20_000), 'image/jpeg');
}

const auditFor = (submissionId: string) =>
  prisma.auditLog.findMany({ where: { entityType: 'KycSubmission', entityId: submissionId }, orderBy: { id: 'asc' } });

describe.skipIf(!hasDb)('automatic KYC decisions and oversight (database)', () => {
  let server: Server;
  let base: string;
  const officers: { id: string; token: string }[] = [];

  async function officer() {
    const password = randomBytes(18).toString('base64url');
    const email = `kyc-oversight-${randomUUID()}@example.test`;
    const a = await prisma.adminUser.create({ data: { email, fullName: 'Test Compliance Officer', passwordHash: await hashPassword(password), role: 'COMPLIANCE' } });
    const res = await fetch(`${base}/admin/v1/auth/login`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email, password }) });
    const { token } = (await res.json()) as { token: string };
    officers.push({ id: a.id, token });
    return { id: a.id, token };
  }

  const call = (token: string, path: string, body?: unknown) =>
    fetch(`${base}/admin/v1${path}`, {
      method: body === undefined ? 'GET' : 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });

  beforeAll(() => {
    server = createApp().listen(0);
    base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  });

  afterAll(async () => {
    mutableEnv.KYC_AUTO_APPROVE = 'true';
    server?.close();
    await prisma.$disconnect();
  });

  it('auto-approves a clean case at TIER_2 and audits the reasons and evidence', { timeout: 180_000 }, async () => {
    const user = await newUser();
    const step1 = await startNidaVerification(user.id, { ...person, nin: nin('12') });
    expect(step1.outcome).toBe('SELFIE_REQUIRED');
    expect(await selfieStep(user.id, step1.submissionId)).toEqual({ outcome: 'APPROVED', kycTier: 'TIER_2' });

    const s = await prisma.kycSubmission.findUniqueOrThrow({ where: { id: step1.submissionId } });
    expect(s).toMatchObject({ status: 'APPROVED', decisionSource: 'AUTOMATED' });
    expect(s.autoDecision).toMatchObject({ outcome: 'APPROVE', tier: 'TIER_2', reasons: [], step: 'SELFIE', autoApproveEnabled: true });

    const logs = await auditFor(s.id);
    const entry = logs.find((l) => l.action === 'KYC_AUTO_APPROVED');
    expect(entry).toMatchObject({ actorType: 'SYSTEM', actorId: null });
    const after = entry!.after as { userId: string; evidence: { kind: string; providerRef: string | null; checkId: string }[]; thresholds: unknown; selfieDocumentId: string };
    expect(after.userId).toBe(user.id);
    expect(after.thresholds).toEqual({ livenessPass: 80, faceMatchPass: 85 });
    expect(after.evidence.map((e) => e.kind).sort()).toEqual(['FACE_MATCH', 'LIVENESS', 'NIDA_LOOKUP']);
    expect(after.evidence.find((e) => e.kind === 'NIDA_LOOKUP')!.providerRef).toMatch(/^NIDA-SIM-/);
    expect(after.selfieDocumentId).toMatch(/^[0-9a-f-]{36}$/);
  });

  it('sends borderline and failed cases to a person instead of rejecting them', { timeout: 240_000 }, async () => {
    // Inconclusive face match.
    const grey = await newUser();
    const g = await startNidaVerification(grey.id, { ...person, nin: nin('44') });
    expect((await selfieStep(grey.id, g.submissionId)).outcome).toBe('IN_REVIEW');
    const gs = await prisma.kycSubmission.findUniqueOrThrow({ where: { id: g.submissionId } });
    expect(gs).toMatchObject({ status: 'PENDING', stage: 'IN_REVIEW', decisionSource: null });
    expect((gs.autoDecision as { reasons: { code: string }[] }).reasons.map((r) => r.code)).toEqual(['FACE_MATCH_BELOW_THRESHOLD']);
    expect((await auditFor(gs.id)).map((l) => l.action)).toContain('KYC_AUTO_REFERRED');

    // A NIDA name mismatch is referred, not rejected; the customer may correct it and retry.
    const typo = await newUser();
    const t = await startNidaVerification(typo.id, { ...person, nin: nin('11') });
    expect(t.outcome).toBe('IN_REVIEW');
    expect(JSON.stringify(t)).not.toContain('Rehema'); // never the registry's data
    expect(await prisma.user.findUniqueOrThrow({ where: { id: typo.id } })).toMatchObject({ kycStatus: 'PENDING' });
    const ts = await prisma.kycSubmission.findUniqueOrThrow({ where: { id: t.submissionId } });
    expect(ts).toMatchObject({ status: 'PENDING', stage: 'IN_REVIEW' });
    expect((ts.autoDecision as { reasons: { code: string }[] }).reasons.map((r) => r.code)).toEqual(['NAME_MISMATCH', 'SELFIE_NOT_TAKEN']);
    const retry = await startNidaVerification(typo.id, { ...person, nin: nin('12') });
    expect(retry.outcome).toBe('SELFIE_REQUIRED');
    expect((await auditFor(t.submissionId)).map((l) => l.action)).toEqual(['KYC_AUTO_REFERRED', 'KYC_SUBMISSION_SUPERSEDED']);

    // With KYC_AUTO_APPROVE off, even a clean case waits for an officer.
    mutableEnv.KYC_AUTO_APPROVE = 'false';
    try {
      const clean = await newUser();
      const c = await startNidaVerification(clean.id, { ...person, nin: nin('12') });
      expect((await selfieStep(clean.id, c.submissionId)).outcome).toBe('IN_REVIEW');
      const cs = await prisma.kycSubmission.findUniqueOrThrow({ where: { id: c.submissionId } });
      expect((cs.autoDecision as { reasons: { code: string }[] }).reasons.map((r) => r.code)).toEqual(['AUTO_APPROVE_DISABLED']);
      expect(await prisma.user.findUniqueOrThrow({ where: { id: clean.id } })).toMatchObject({ kycStatus: 'PENDING', kycTier: 'TIER_0' });
    } finally {
      mutableEnv.KYC_AUTO_APPROVE = 'true';
    }
  });

  it('officer decisions need a reason, are audited, and can revoke an automatic approval', { timeout: 240_000 }, async () => {
    const o = await officer();
    const user = await newUser();
    const g = await startNidaVerification(user.id, { ...person, nin: nin('44') });
    await selfieStep(user.id, g.submissionId);

    expect((await call(o.token, `/kyc/${g.submissionId}/approve`, {})).status).toBe(400);
    const ok = await call(o.token, `/kyc/${g.submissionId}/approve`, { reason: 'Selfie compared by hand against the NIDA photo' });
    expect(ok.status).toBe(200);
    expect(await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).toMatchObject({ kycStatus: 'APPROVED', kycTier: 'TIER_1' });
    const approved = (await auditFor(g.submissionId)).find((l) => l.action === 'KYC_APPROVED')!;
    expect(approved).toMatchObject({ actorType: 'ADMIN', actorId: o.id });
    expect(approved.after).toMatchObject({ reason: 'Selfie compared by hand against the NIDA photo' });
    expect(approved.before).toMatchObject({ autoReasons: [{ code: 'FACE_MATCH_BELOW_THRESHOLD' }] });

    // Revoke an automatic approval.
    const auto = await newUser();
    const a = await startNidaVerification(auto.id, { ...person, nin: nin('12') });
    expect((await selfieStep(auto.id, a.submissionId)).outcome).toBe('APPROVED');
    const revoke = await call(o.token, `/kyc/${a.submissionId}/reject`, { reason: 'Document reported stolen by NIDA' });
    expect(revoke.status).toBe(200);
    expect(await prisma.user.findUniqueOrThrow({ where: { id: auto.id } })).toMatchObject({ kycStatus: 'REJECTED', kycTier: 'TIER_0', nationalIdHash: null });
    expect((await auditFor(a.submissionId)).map((l) => l.action)).toEqual(expect.arrayContaining(['KYC_AUTO_APPROVED', 'KYC_APPROVAL_REVOKED']));

    // The review list carries the engine's reasons and filters by who decided.
    const list = (await (await call(o.token, `/kyc?status=APPROVED&source=MANUAL&q=${encodeURIComponent(user.phoneNumber!)}`)).json()) as { items: { id: string; reasons: { code: string }[] }[] };
    expect(list.items.map((i) => i.id)).toContain(g.submissionId);
    expect(list.items.find((i) => i.id === g.submissionId)!.reasons[0]!.code).toBe('FACE_MATCH_BELOW_THRESHOLD');

    const report = (await (await call(o.token, '/kyc/reports?days=7')).json()) as { totals: Record<string, number>; series: unknown[] };
    expect(report.series).toHaveLength(7);
    expect(report.totals.autoApproved).toBeGreaterThanOrEqual(1);
    expect(report.totals.manualApproved).toBeGreaterThanOrEqual(1);
    expect(report.totals.revoked).toBeGreaterThanOrEqual(1);
  });

  it('a suspended customer cannot move money; reactivation needs a second officer', { timeout: 240_000 }, async () => {
    const maker = await officer();
    const checker = await officer();
    const user = await newUser();
    const other = await newUser();
    const step = await startNidaVerification(user.id, { ...person, nin: nin('12') });
    await selfieStep(user.id, step.submissionId);
    await deposit({ userId: user.id, paymentMethodId: user.paymentMethods[0]!.id, amount: TZS(20_000), idempotencyKey: randomUUID() });

    const res = await call(maker.token, `/customers/${user.id}/status`, { status: 'SUSPENDED', reason: 'Suspected account takeover' });
    expect(res.status).toBe(200);
    expect(await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).toMatchObject({ status: 'SUSPENDED', suspendedAt: expect.any(Date) });
    await expect(sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_000), idempotencyKey: randomUUID() }))
      .rejects.toMatchObject({ code: 'ACCOUNT_SUSPENDED', message: expect.stringMatching(/suspended/) });
    // Nothing moved: no successful outgoing transaction.
    expect(await prisma.transaction.count({ where: { initiatorUserId: user.id, type: 'P2P_TRANSFER', status: 'SUCCESS' } })).toBe(0);
    await expect(suspendUser(user.id, maker.id, 'Again')).rejects.toMatchObject({ code: 'NO_CHANGE' });

    // Reactivation: the maker files it; they cannot approve it; another officer can.
    const req = await call(maker.token, `/customers/${user.id}/status`, { status: 'ACTIVE', reason: 'Customer re-verified in branch' });
    expect(req.status).toBe(202);
    const { approvalId } = (await req.json()) as { approvalId: string };
    expect(await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).toMatchObject({ status: 'SUSPENDED' });
    await expect(requestReactivation(user.id, checker.id, 'Duplicate request')).rejects.toMatchObject({ code: 'REQUEST_EXISTS' });
    expect((await call(maker.token, `/reactivations/${approvalId}/approve`, { note: 'Looks fine to me' })).status).toBe(403);
    // Reactivations stay out of the money approvals queue.
    await expect(prisma.approvalRequest.findUniqueOrThrow({ where: { id: approvalId } })).resolves.toMatchObject({ type: 'USER_REACTIVATION', userId: user.id });

    expect((await call(checker.token, `/reactivations/${approvalId}/approve`, { note: 'Identity confirmed by call-back' })).status).toBe(200);
    expect(await prisma.user.findUniqueOrThrow({ where: { id: user.id } })).toMatchObject({ status: 'ACTIVE', suspendedAt: null });
    const sent = await sendMoney({ senderUserId: user.id, recipientUserId: other.id, amount: TZS(1_000), idempotencyKey: randomUUID() });
    expect(sent.status).toBe('SUCCESS');
    await expect(decideReactivation(approvalId, checker.id, 'APPROVED', 'Again please')).rejects.toMatchObject({ code: 'ALREADY_DECIDED' });

    const trail = await prisma.auditLog.findMany({ where: { entityType: 'User', entityId: user.id }, orderBy: { id: 'asc' } });
    expect(trail.map((l) => [l.action, l.actorId])).toEqual([
      ['USER_SUSPENDED', maker.id],
      ['USER_REACTIVATION_REQUESTED', maker.id],
      ['USER_REACTIVATED', checker.id],
    ]);
    expect(trail[0]!.after).toMatchObject({ reason: 'Suspected account takeover' });
    expect(trail[2]!.after).toMatchObject({ reason: 'Customer re-verified in branch', requestedById: maker.id, approvalNote: 'Identity confirmed by call-back' });
  });
});
