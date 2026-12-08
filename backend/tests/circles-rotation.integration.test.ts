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
  findRotationByPayNumber,
  getRotation,
  payRotation,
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
