import { afterAll, describe, expect, it } from 'vitest';
import { randomUUID } from 'node:crypto';
import { prisma } from '../src/lib/prisma';
import { deposit } from '../src/services/payment.service';
import { setPin } from '../src/services/pin.service';
import { getOrCreateUserWallet } from '../src/services/wallet.service';
import { createCircle, leaveCircle } from '../src/modules/circles/circles.service';
import {
  acceptRotation,
  cancelRotation,
  createRotation,
  expireStaleRotations,
  findRotationByPayNumber,
  getRotation,
  payRotation,
  remindRotation,
  sendRotationReminders,
} from '../src/modules/circles/circles-rotation.service';

/**
 * Rotating savings (vikoba) against a real PostgreSQL database. Point DATABASE_URL at a Neon
 * branch used only for tests (never production), then:
 *   npx prisma migrate deploy && npx vitest run tests/circles-rotation.integration.test.ts
 */
const hasDb = Boolean(process.env.DATABASE_URL);
const TZS = (major: number) => BigInt(major) * 100n;
const phone = () => `+2557${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;
const PIN = '4839';
const today = () => new Date(new Date().toISOString().slice(0, 10) + 'T00:00:00.000Z');

async function user(fundMajor = 0) {
  const u = await prisma.user.create({
    data: {
      phoneNumber: phone(), passwordHash: 'test', status: 'ACTIVE', kycStatus: 'APPROVED', kycTier: 'TIER_2',
      paymentMethods: { create: {
        type: 'MOBILE_MONEY', provider: 'SIMULATED', accountNumber: `07${randomUUID().slice(0, 8)}`, maskedNumber: '07** *** ***', status: 'VERIFIED',
      } },
    },
    include: { paymentMethods: true },
  });
  await setPin(u.id, PIN);
  if (fundMajor) {
    const t = await deposit({ userId: u.id, paymentMethodId: u.paymentMethods[0]!.id, amount: TZS(fundMajor), idempotencyKey: randomUUID() });
    expect(t.status).toBe('SUCCESS');
  }
  return u;
}

const balance = async (userId: string) => (await getOrCreateUserWallet(prisma, userId)).balance;

describe.skipIf(!hasDb)('circle rotations (database)', () => {
  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('collects every round and pays each member in the agreed order', { timeout: 300_000 }, async () => {
    const owner = await user(100_000);
    const a = await user(100_000);
    const b = await user(100_000);
    const circle = await createCircle({ ownerId: owner.id, name: 'Vikoba ya Jumamosi', type: 'VIKOBA' });
    for (const m of [a, b]) {
      await prisma.circleMember.create({ data: { circleId: circle.id, userId: m.id, role: 'MEMBER', status: 'ACTIVE' } });
    }

    // Only organisers propose; the order must be active members.
    await expect(createRotation(a.id, circle.id, { contributionAmount: TZS(10_000), frequency: 'MONTHLY', startDate: today(), order: [a.id, b.id] }))
      .rejects.toMatchObject({ code: 'CIRCLE_FORBIDDEN' });
    await expect(createRotation(owner.id, circle.id, { contributionAmount: TZS(10_000), frequency: 'MONTHLY', startDate: today(), order: [owner.id, randomUUID()] }))
      .rejects.toMatchObject({ code: 'INVALID_ORDER' });

    // Payout order: A first, then the owner, then B.
    const rotation = await createRotation(owner.id, circle.id, {
      contributionAmount: TZS(10_000), frequency: 'MONTHLY', startDate: today(), order: [a.id, owner.id, b.id],
    });
    expect(rotation.status).toBe('PENDING_ACCEPTANCE');
    expect(rotation.payNumber).toMatch(/^\d{8}$/);
    await expect(createRotation(owner.id, circle.id, { contributionAmount: TZS(1_000), frequency: 'WEEKLY', startDate: today(), order: [a.id, b.id] }))
      .rejects.toMatchObject({ code: 'ROTATION_ALREADY_OPEN' });

    // Nothing is taken before everyone has accepted.
    await expect(payRotation(owner.id, rotation.id, PIN, randomUUID())).rejects.toMatchObject({ code: 'ROTATION_NOT_ACTIVE' });
    await acceptRotation(a.id, rotation.id);
    expect((await acceptRotation(b.id, rotation.id)).status).toBe('ACTIVE');

    // Members in a running rotation cannot walk away.
    await expect(leaveCircle(b.id, circle.id)).rejects.toMatchObject({ code: 'ROTATION_IN_PROGRESS' });

    const start = { owner: await balance(owner.id), a: await balance(a.id), b: await balance(b.id) };

    // Round 1 → A. Paying twice is refused; a retried key returns the same payment.
    const key = randomUUID();
    const first = await payRotation(owner.id, rotation.id, PIN, key);
    expect(first.payout).toBeNull();
    expect((await payRotation(owner.id, rotation.id, PIN, key)).transaction.id).toBe(first.transaction.id);
    await expect(payRotation(owner.id, rotation.id, PIN, randomUUID())).rejects.toMatchObject({ code: 'ALREADY_PAID' });
    await payRotation(b.id, rotation.id, PIN, randomUUID());

    let view = await getRotation(owner.id, rotation.id);
    expect(view.heldMinor).toBe(TZS(20_000).toString());
    expect(view.rounds[0]!.outstanding.map(o => o.userId)).toEqual([a.id]);

    const last = await payRotation(a.id, rotation.id, PIN, randomUUID());
    expect(last.payout?.amount).toBe(TZS(30_000));
    view = await getRotation(a.id, rotation.id);
    expect(view.rounds[0]!.status).toBe('PAID_OUT');
    expect(view.rounds[0]!.payments).toHaveLength(3);
    expect(view.currentRound).toBe(2);
    expect(view.heldMinor).toBe('0');

    // Round 2 → owner, round 3 → B.
    for (const round of [2, 3]) {
      for (const m of [owner, a, b]) await payRotation(m.id, rotation.id, PIN, randomUUID());
      view = await getRotation(owner.id, rotation.id);
      expect(view.rounds[round - 1]!.status).toBe('PAID_OUT');
    }
    expect(view.status).toBe('COMPLETED');
    expect(view.heldMinor).toBe('0');

    // Everyone paid 3 × 10,000 and received 30,000 once: back where they started.
    expect(await balance(owner.id)).toBe(start.owner);
    expect(await balance(a.id)).toBe(start.a);
    expect(await balance(b.id)).toBe(start.b);

    // The pay number finds the pot for members only.
    expect((await findRotationByPayNumber(a.id, rotation.payNumber)).id).toBe(rotation.id);
    const stranger = await user();
    await expect(findRotationByPayNumber(stranger.id, rotation.payNumber)).rejects.toMatchObject({ code: 'CIRCLE_NOT_FOUND' });

    // Finished: B may leave now.
    await leaveCircle(b.id, circle.id);
  });

  it('refuses a payment the wallet cannot cover, and cancels only before the start', { timeout: 120_000 }, async () => {
    const owner = await user(100_000);
    const poor = await user(0);
    const circle = await createCircle({ ownerId: owner.id, name: 'Marafiki', type: 'FRIENDS' });
    await prisma.circleMember.create({ data: { circleId: circle.id, userId: poor.id, role: 'MEMBER', status: 'ACTIVE' } });

    const pending = await createRotation(owner.id, circle.id, {
      contributionAmount: TZS(5_000), frequency: 'WEEKLY', startDate: today(), order: [owner.id, poor.id],
    });
    expect((await cancelRotation(owner.id, pending.id)).status).toBe('CANCELLED');

    const rotation = await createRotation(owner.id, circle.id, {
      contributionAmount: TZS(5_000), frequency: 'WEEKLY', startDate: today(), order: [poor.id, owner.id],
    });
    await acceptRotation(poor.id, rotation.id);
    await expect(cancelRotation(owner.id, rotation.id)).rejects.toMatchObject({ code: 'ROTATION_STARTED' });
    await expect(payRotation(poor.id, rotation.id, PIN, randomUUID())).rejects.toMatchObject({ code: 'INSUFFICIENT_FUNDS' });
    const view = await getRotation(owner.id, rotation.id);
    expect(view.heldMinor).toBe('0');
    expect(view.rounds[0]!.payments).toHaveLength(0);
  });
});

describe.skipIf(!hasDb)('circle rotations: notifications, deadlines, reminders (database)', () => {
  afterAll(async () => {
    await prisma.$disconnect();
  });

  const DAY = 86_400_000;
  const notices = async (userId: string, rotationId: string, kind?: string) => (await prisma.notification.findMany({
    where: { userId, data: { path: ['rotationId'], equals: rotationId } }, orderBy: { createdAt: 'asc' },
  })).filter(n => !kind || (n.data as { kind?: string }).kind === kind);

  async function circleOf3() {
    const owner = await user(100_000);
    const a = await user(100_000);
    const b = await user(100_000);
    const circle = await createCircle({ ownerId: owner.id, name: 'Vikoba ya Ijumaa', type: 'VIKOBA' });
    for (const m of [a, b]) {
      await prisma.circleMember.create({ data: { circleId: circle.id, userId: m.id, role: 'MEMBER', status: 'ACTIVE' } });
    }
    return { owner, a, b, circle };
  }

  it('tells members, lets the organiser nudge once a day, and calls it off after the window', { timeout: 300_000 }, async () => {
    const { owner, a, b, circle } = await circleOf3();
    const rotation = await createRotation(owner.id, circle.id, {
      contributionAmount: TZS(10_000), frequency: 'WEEKLY', startDate: today(), order: [a.id, owner.id, b.id],
    });

    // Everyone asked to agree hears about it; the organiser, who proposed it, does not.
    expect(await notices(a.id, rotation.id, 'ROTATION_PROPOSED')).toHaveLength(1);
    expect(await notices(b.id, rotation.id, 'ROTATION_PROPOSED')).toHaveLength(1);
    expect(await notices(owner.id, rotation.id, 'ROTATION_PROPOSED')).toHaveLength(0);
    expect((await getRotation(owner.id, rotation.id)).acceptBy).not.toBeNull();

    // Only the organiser nudges, and only those who have not agreed, once a day.
    await acceptRotation(a.id, rotation.id);
    await expect(remindRotation(a.id, rotation.id)).rejects.toMatchObject({ code: 'CIRCLE_FORBIDDEN' });
    expect((await remindRotation(owner.id, rotation.id)).reminded).toBe(1);
    expect(await notices(b.id, rotation.id, 'ROTATION_REMINDER')).toHaveLength(1);
    expect(await notices(a.id, rotation.id, 'ROTATION_REMINDER')).toHaveLength(0);
    await expect(remindRotation(owner.id, rotation.id)).rejects.toMatchObject({ code: 'REMINDER_TOO_SOON' });
    expect((await getRotation(owner.id, rotation.id)).remindAgainAt).not.toBeNull();

    // Past the window: agreeing is refused and the sweep calls it off, telling everyone.
    await prisma.circleRotation.update({ where: { id: rotation.id }, data: { createdAt: new Date(Date.now() - 8 * DAY) } });
    await expect(acceptRotation(b.id, rotation.id)).rejects.toMatchObject({ code: 'ROTATION_EXPIRED' });
    expect(await expireStaleRotations()).toBeGreaterThanOrEqual(1);
    expect((await getRotation(owner.id, rotation.id)).status).toBe('CANCELLED');
    for (const m of [owner, a, b]) expect(await notices(m.id, rotation.id, 'ROTATION_EXPIRED')).toHaveLength(1);

    // The Circle is free for a new rotation.
    await createRotation(owner.id, circle.id, { contributionAmount: TZS(1_000), frequency: 'WEEKLY', startDate: today(), order: [owner.id, a.id] });
  });

  it('moves a schedule that slipped while members agreed, and reminds unpaid members', { timeout: 300_000 }, async () => {
    const { owner, a, b, circle } = await circleOf3();
    const rotation = await createRotation(owner.id, circle.id, {
      contributionAmount: TZS(10_000), frequency: 'WEEKLY', startDate: today(), order: [a.id, owner.id, b.id],
    });
    // Pretend it was proposed for three days ago and members only agree now.
    const slipped = new Date(today().getTime() - 3 * DAY);
    await prisma.circleRotation.update({ where: { id: rotation.id }, data: { startDate: slipped } });
    for (let n = 1; n <= 3; n++) {
      await prisma.circleRotationRound.update({
        where: { rotationId_number: { rotationId: rotation.id, number: n } }, data: { dueDate: new Date(slipped.getTime() + 7 * (n - 1) * DAY) },
      });
    }
    await acceptRotation(a.id, rotation.id);
    expect((await acceptRotation(b.id, rotation.id)).status).toBe('ACTIVE');

    let view = await getRotation(owner.id, rotation.id);
    const iso = (d: Date) => d.toISOString().slice(0, 10);
    expect(view.startDate).toBe(iso(today()));
    expect(view.rounds.map(r => r.dueDate)).toEqual([0, 7, 14].map(d => iso(new Date(today().getTime() + d * DAY))));
    for (const m of [owner, a, b]) expect(await notices(m.id, rotation.id, 'ROTATION_STARTED')).toHaveLength(1);

    // A pays; the other two are reminded on the due date, once however often the job runs.
    await payRotation(a.id, rotation.id, PIN, randomUUID());
    const now = new Date(today().getTime() + 8 * 3_600_000);
    await sendRotationReminders(now);
    await sendRotationReminders(now);
    expect(await notices(owner.id, rotation.id, 'ROTATION_DUE_TODAY')).toHaveLength(1);
    expect(await notices(b.id, rotation.id, 'ROTATION_DUE_TODAY')).toHaveLength(1);
    expect(await notices(a.id, rotation.id, 'ROTATION_DUE_TODAY')).toHaveLength(0);

    // The day after: late members get an overdue notice and the organiser a summary.
    await sendRotationReminders(new Date(now.getTime() + DAY));
    expect(await notices(b.id, rotation.id, 'ROTATION_OVERDUE')).toHaveLength(1);
    expect(await notices(owner.id, rotation.id, 'ROTATION_LATE_SUMMARY')).toHaveLength(1);

    // Once the round completes, the recipient is told the pot arrived.
    await payRotation(owner.id, rotation.id, PIN, randomUUID());
    await payRotation(b.id, rotation.id, PIN, randomUUID());
    expect(await notices(a.id, rotation.id, 'ROTATION_PAYOUT')).toHaveLength(1);
    view = await getRotation(owner.id, rotation.id);
    expect(view.currentRound).toBe(2);
  });
});
