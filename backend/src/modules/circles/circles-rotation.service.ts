import { randomInt } from 'node:crypto';
import { CircleRotation, Prisma, Transaction } from '@prisma/client';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { newTransactionReference } from '../../lib/reference';
import { formatMoney } from '../../lib/money';
import { assertWithinKycLimits } from '../kyc/kyc-limits';
import { postLedgerLines } from '../../services/ledger.service';
import { verifyPin } from '../../services/pin.service';
import { getOrCreateUserWallet } from '../../services/wallet.service';
import { assertCanSend, transferLines } from '../../services/payment.service';

/**
 * Rotating savings in a Circle (vikoba / merry-go-round / upatu). SIMULATED custody.
 *
 * The organiser picks who takes part and the payout order. Every member in the order accepts the
 * rules (amount, frequency, order) before anything starts; nobody is enrolled without consent.
 * Each round, every member pays the same amount into the rotation's own pot, a CIRCLE_ROTATION
 * wallet reached by its pay number (the Circle's "lipa namba"). When the last payment of a round
 * lands, the engine pays the whole pot to that round's recipient in the same database
 * transaction and opens the next round. After the last round the rotation is COMPLETED and the
 * pot is empty again.
 *
 * Nobody, the organiser included, can take money out of the pot by hand: the only way out is the
 * automatic payout to the member whose turn it is. Real pooled funds need an NBC arrangement and
 * regulatory approval before production.
 */

type Db = Prisma.TransactionClient | typeof prisma;

export type RotationFrequency = 'WEEKLY' | 'MONTHLY';

export const MIN_ROTATION_MEMBERS = 2;
export const MAX_ROTATION_MEMBERS = 30;

const rotationWalletCode = (rotationId: string, currency: string) => `CIRCLE_ROTATION_${rotationId}_${currency}`;

// ─────────────────────── pure rules (unit-tested) ───────────────────────

/** Due date of round [n] (1-based): the start date, then one week or one calendar month per round. */
export function roundDueDate(start: Date, frequency: RotationFrequency, n: number): Date {
  const d = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth(), start.getUTCDate()));
  if (frequency === 'WEEKLY') {
    d.setUTCDate(d.getUTCDate() + 7 * (n - 1));
    return d;
  }
  // Monthly: keep the day of the month, clamped to the month's last day (31 Jan -> 28/29 Feb).
  const day = d.getUTCDate();
  const target = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + (n - 1), 1));
  const last = new Date(Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)).getUTCDate();
  target.setUTCDate(Math.min(day, last));
  return target;
}

/** What one round pays out: every member's contribution, the recipient's own included. */
export const potFor = (contribution: bigint, members: number): bigint => contribution * BigInt(members);

/** How long members have to agree before an unstarted rotation is called off automatically. */
export const ACCEPT_WINDOW_DAYS = 7;
/** The organiser can nudge members at most once in this window. */
export const REMIND_COOLDOWN_HOURS = 24;
/** Days after the due date on which a late member is reminded again (1 = the day after). */
export const OVERDUE_REMINDER_DAYS = [1, 3, 7] as const;

const DAY_MS = 86_400_000;
const utcDay = (d: Date) => new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
const isoDay = (d: Date) => d.toISOString().slice(0, 10);

/** The last moment members can agree to a rotation proposed at [createdAt]. */
export const acceptDeadline = (createdAt: Date): Date => new Date(createdAt.getTime() + ACCEPT_WINDOW_DAYS * DAY_MS);

/**
 * When a rotation starts after its proposed first due date (members took a while to agree), the
 * schedule moves so round 1 is due today and later rounds keep their spacing. Returns the new
 * start date, or null when the proposed one is still today or later.
 */
export function rescheduledStart(startDate: Date, now: Date): Date | null {
  const today = utcDay(now);
  return utcDay(startDate) < today ? today : null;
}

export type ReminderKind = 'DUE_TOMORROW' | 'DUE_TODAY' | 'OVERDUE';

/** Which reminder, if any, an unpaid member gets today for a round due on [dueDate]. */
export function reminderFor(dueDate: Date, now: Date): ReminderKind | null {
  const days = Math.round((utcDay(dueDate).getTime() - utcDay(now).getTime()) / DAY_MS);
  if (days === 1) return 'DUE_TOMORROW';
  if (days === 0) return 'DUE_TODAY';
  if (days < 0 && (OVERDUE_REMINDER_DAYS as readonly number[]).includes(-days)) return 'OVERDUE';
  return null;
}

/** Validates the payout order the organiser proposed. Returns it de-duplicated or throws. */
export function validateOrder(order: string[], activeMemberIds: Set<string>): string[] {
  if (new Set(order).size !== order.length) throw new AppError('INVALID_ORDER', 'Each member can appear only once in the order', 400);
  if (order.length < MIN_ROTATION_MEMBERS) throw new AppError('INVALID_ORDER', 'A rotation needs at least two members', 400);
  if (order.length > MAX_ROTATION_MEMBERS) throw new AppError('INVALID_ORDER', `A rotation can have at most ${MAX_ROTATION_MEMBERS} members`, 400);
  if (order.some(id => !activeMemberIds.has(id))) throw new AppError('INVALID_ORDER', 'Everyone in the order must be an active member of the Circle', 400);
  return order;
}

// ─────────────────────── helpers ───────────────────────

async function event(db: Db, circleId: string, action: string, actorId: string | null, data?: Prisma.InputJsonValue) {
  await db.circleEvent.create({ data: { circleId, action, actorType: actorId ? 'USER' : 'SYSTEM', actorId, data } });
}

const money = (minor: bigint, currency: string) => formatMoney(minor, currency, 2);
const every = (f: string) => (f === 'WEEKLY' ? 'every week' : 'every month');

interface RotationNotice {
  title: string;
  body: string;
  data: Record<string, string | number>;
}

/**
 * In-app notification per user, plus a push job for each of their active devices, written in the
 * caller's transaction (same outbox pattern as PushBill). The cron /deliver job sends the pushes.
 */
async function notify(db: Db, userIds: string[], notice: RotationNotice): Promise<number> {
  const unique = [...new Set(userIds)];
  if (!unique.length) return 0;
  // Three round trips whatever the member count (up to 30): these run inside money transactions
  // with a fixed timeout, so a query per member is too slow over a remote database link.
  const created = await db.notification.createManyAndReturn({
    data: unique.map(userId => ({ userId, channel: 'IN_APP' as const, title: notice.title, body: notice.body, data: notice.data })),
    select: { id: true, userId: true },
  });
  const devices = await db.pushDevice.findMany({ where: { userId: { in: unique }, active: true }, select: { id: true, userId: true } });
  if (devices.length) {
    const byUser = new Map(created.map(n => [n.userId, n.id]));
    await db.pushNotificationDelivery.createMany({
      data: devices.map(d => ({ notificationId: byUser.get(d.userId)!, deviceId: d.id })), skipDuplicates: true,
    });
  }
  return unique.length;
}

async function displayName(db: Db, userId: string): Promise<string> {
  const u = await db.user.findUnique({ where: { id: userId }, select: { phoneNumber: true, profile: { select: { firstName: true, lastName: true } } } });
  return u?.profile ? `${u.profile.firstName} ${u.profile.lastName}` : u?.phoneNumber ?? 'A member';
}

// Same lock order as the rest of Circles: circle first, then the rotation.
async function lockCircleAndRotation(tx: Prisma.TransactionClient, circleId: string, rotationId: string) {
  await tx.$queryRawUnsafe('SELECT id FROM circles WHERE id = $1::uuid FOR UPDATE', circleId);
  const circle = await tx.circle.findUniqueOrThrow({ where: { id: circleId } });
  if (circle.status !== 'ACTIVE') throw new AppError('CIRCLE_ARCHIVED', 'This Circle is archived and read-only', 409);
  await tx.$queryRawUnsafe('SELECT id FROM circle_rotations WHERE id = $1::uuid FOR UPDATE', rotationId);
  return tx.circleRotation.findUniqueOrThrow({ where: { id: rotationId }, include: { slots: true, wallet: true } });
}

async function activeMember(circleId: string, userId: string, db: Db = prisma) {
  const m = await db.circleMember.findUnique({ where: { circleId_userId: { circleId, userId } } });
  if (!m || m.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
  return m;
}

async function loadRotation(rotationId: string) {
  const r = await prisma.circleRotation.findUnique({ where: { id: rotationId } });
  if (!r) throw new AppError('ROTATION_NOT_FOUND', 'Rotation not found', 404);
  return r;
}

async function newPayNumber(db: Db): Promise<string> {
  for (let i = 0; i < 8; i++) {
    const n = String(randomInt(10_000_000, 100_000_000)); // 8 digits, never a leading zero
    if (!(await db.circleRotation.findUnique({ where: { payNumber: n } }))) return n;
  }
  throw new AppError('PAY_NUMBER_UNAVAILABLE', 'Could not assign a pay number. Try again.', 503);
}

/**
 * Members in a rotation that has not finished cannot leave or be removed: the others are
 * counting on their payments, and those who already received owe the rest of the rounds.
 * Called by the Circle lifecycle (leave, remove, exit requests).
 */
export async function assertNotInOpenRotation(db: Db, circleId: string, userId: string): Promise<void> {
  const open = await db.circleRotationSlot.count({
    where: { userId, rotation: { circleId, status: { in: ['PENDING_ACCEPTANCE', 'ACTIVE'] } } },
  });
  if (open) {
    throw new AppError('ROTATION_IN_PROGRESS', 'This member is in a rotation that has not finished. Finish or cancel it first.', 409);
  }
}

// ─────────────────────── create, accept, cancel ───────────────────────

export interface CreateRotationInput {
  contributionAmount: bigint;
  frequency: RotationFrequency;
  startDate: Date;
  /** User ids in payout order: the first receives round 1. */
  order: string[];
}

export async function createRotation(userId: string, circleId: string, input: CreateRotationInput): Promise<CircleRotation> {
  if (input.contributionAmount <= 0n || input.contributionAmount % 100n !== 0n) {
    throw new AppError('INVALID_AMOUNT', 'The contribution must be a whole amount greater than zero', 400);
  }
  const today = new Date(new Date().toISOString().slice(0, 10));
  if (!(input.startDate >= today)) throw new AppError('INVALID_START', 'Choose today or a future date for the first round', 400);

  return prisma.$transaction(async (tx) => {
    await tx.$queryRawUnsafe('SELECT id FROM circles WHERE id = $1::uuid FOR UPDATE', circleId);
    const circle = await tx.circle.findUnique({ where: { id: circleId } });
    if (!circle) throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
    if (circle.status !== 'ACTIVE') throw new AppError('CIRCLE_ARCHIVED', 'This Circle is archived and read-only', 409);
    const actor = await activeMember(circleId, userId, tx);
    if (actor.role === 'MEMBER') throw new AppError('CIRCLE_FORBIDDEN', 'Only the Circle owner or an admin can start a rotation', 403);
    const open = await tx.circleRotation.count({ where: { circleId, status: { in: ['PENDING_ACCEPTANCE', 'ACTIVE'] } } });
    if (open) throw new AppError('ROTATION_ALREADY_OPEN', 'This Circle already has a rotation. Finish or cancel it first.', 409);
    const active = await tx.circleMember.findMany({ where: { circleId, status: 'ACTIVE' }, select: { userId: true } });
    const order = validateOrder(input.order, new Set(active.map(m => m.userId)));

    const rotation = await tx.circleRotation.create({
      data: {
        circleId,
        payNumber: await newPayNumber(tx),
        createdById: userId,
        contributionAmount: input.contributionAmount,
        currencyCode: circle.currencyCode,
        frequency: input.frequency,
        startDate: input.startDate,
        // Proposing the order is the organiser's own acceptance, if they take part.
        slots: { create: order.map((id, i) => ({ position: i + 1, userId: id, acceptedAt: id === userId ? new Date() : null })) },
        rounds: {
          create: order.map((id, i) => ({
            number: i + 1,
            recipientUserId: id,
            dueDate: roundDueDate(input.startDate, input.frequency, i + 1),
          })),
        },
      },
    });
    const wallet = await tx.wallet.create({
      data: { kind: 'CIRCLE_ROTATION', systemCode: rotationWalletCode(rotation.id, circle.currencyCode), currencyCode: circle.currencyCode },
    });
    await event(tx, circleId, 'ROTATION_CREATED', userId, {
      rotationId: rotation.id, members: order.length, contributionMinor: input.contributionAmount.toString(), frequency: input.frequency,
    });
    const updated = await tx.circleRotation.update({ where: { id: rotation.id }, data: { walletId: wallet.id } });
    const others = order.filter(id => id !== userId);
    if (others.length) {
      await notify(tx, others, {
        title: 'Rotating savings: please agree',
        body: `${await displayName(tx, userId)} set up rotating savings in "${circle.name}": `
          + `${money(input.contributionAmount, circle.currencyCode)} ${every(input.frequency)}, ${order.length} members. `
          + `Open SurePesa to see your turn and agree by ${isoDay(acceptDeadline(rotation.createdAt))}.`,
        data: { kind: 'ROTATION_PROPOSED', circleId, rotationId: rotation.id },
      });
    }
    return startIfEveryoneAccepted(tx, updated.id, userId);
  }, TX_OPTIONS);
}

async function startIfEveryoneAccepted(tx: Prisma.TransactionClient, rotationId: string, actorId: string, now = new Date()): Promise<CircleRotation> {
  const r = await tx.circleRotation.findUniqueOrThrow({ where: { id: rotationId }, include: { slots: true, circle: { select: { name: true } } } });
  if (r.status !== 'PENDING_ACCEPTANCE' || r.slots.some(s => !s.acceptedAt)) return r;

  // Agreeing took longer than planned: round 1 is due today and the others keep their spacing,
  // so nobody opens the app to find a round already overdue.
  const newStart = rescheduledStart(r.startDate, now);
  if (newStart) {
    // One statement for all rounds (up to 30): this runs inside the start transaction.
    const numbers = r.slots.map((_, i) => i + 1);
    const dates = numbers.map(n => isoDay(roundDueDate(newStart, r.frequency as RotationFrequency, n)));
    await tx.$executeRaw`
      UPDATE circle_rotation_rounds AS c SET due_date = v.due_date
      FROM unnest(${numbers}::int[], ${dates}::date[]) AS v(number, due_date)
      WHERE c.rotation_id = ${rotationId}::uuid AND c.number = v.number`;
    await event(tx, r.circleId, 'ROTATION_RESCHEDULED', null, { rotationId, from: isoDay(r.startDate), to: isoDay(newStart) });
  }
  const start = newStart ?? r.startDate;

  await tx.circleRotationRound.update({ where: { rotationId_number: { rotationId, number: 1 } }, data: { status: 'COLLECTING' } });
  await event(tx, r.circleId, 'ROTATION_STARTED', actorId, { rotationId });
  const first = r.slots.find(s => s.position === 1)!;
  await notify(tx, r.slots.map(s => s.userId), {
    title: 'Rotating savings has started',
    body: `Everyone agreed in "${r.circle.name}". Round 1 is due ${isoDay(start)}: pay `
      + `${money(r.contributionAmount, r.currencyCode)}. ${await displayName(tx, first.userId)} receives first.`,
    data: { kind: 'ROTATION_STARTED', circleId: r.circleId, rotationId },
  });
  return tx.circleRotation.update({
    where: { id: rotationId },
    data: { status: 'ACTIVE', currentRound: 1, startedAt: now, ...(newStart ? { startDate: newStart } : {}) },
  });
}

/** A member in the order accepts the rules. The rotation starts once everyone has. */
export async function acceptRotation(userId: string, rotationId: string): Promise<CircleRotation> {
  const r = await loadRotation(rotationId);
  return prisma.$transaction(async (tx) => {
    const current = await lockCircleAndRotation(tx, r.circleId, rotationId);
    await activeMember(r.circleId, userId, tx);
    const slot = current.slots.find(s => s.userId === userId);
    if (!slot) throw new AppError('NOT_IN_ROTATION', 'You are not part of this rotation', 403);
    if (current.status !== 'PENDING_ACCEPTANCE') {
      if (slot.acceptedAt) return current;
      throw new AppError('ROTATION_CLOSED', 'This rotation is no longer waiting for members', 409);
    }
    if (!slot.acceptedAt && new Date() > acceptDeadline(current.createdAt)) {
      // The expiry sweep cancels it; until then nobody can tip it into starting late.
      throw new AppError('ROTATION_EXPIRED', 'The time to agree to this rotation has passed. Ask the organiser to set it up again.', 409);
    }
    if (!slot.acceptedAt) {
      await tx.circleRotationSlot.update({ where: { id: slot.id }, data: { acceptedAt: new Date() } });
      await event(tx, r.circleId, 'ROTATION_ACCEPTED', userId, { rotationId });
    }
    return startIfEveryoneAccepted(tx, rotationId, userId);
  }, TX_OPTIONS);
}

/** The organiser (owner/admin) calls a rotation off, only before it starts: no money is held yet. */
export async function cancelRotation(userId: string, rotationId: string): Promise<CircleRotation> {
  const r = await loadRotation(rotationId);
  return prisma.$transaction(async (tx) => {
    const current = await lockCircleAndRotation(tx, r.circleId, rotationId);
    const actor = await activeMember(r.circleId, userId, tx);
    if (actor.role === 'MEMBER' && current.createdById !== userId) {
      throw new AppError('CIRCLE_FORBIDDEN', 'Only the organiser can cancel a rotation', 403);
    }
    if (current.status !== 'PENDING_ACCEPTANCE') {
      throw new AppError('ROTATION_STARTED', 'A rotation that has started runs until everyone has received', 409);
    }
    await event(tx, r.circleId, 'ROTATION_CANCELLED', userId, { rotationId });
    return tx.circleRotation.update({ where: { id: rotationId }, data: { status: 'CANCELLED' } });
  }, TX_OPTIONS);
}

/**
 * The organiser nudges the members holding things up: before the start, those who have not agreed;
 * once running, those who have not paid the current round. At most once per REMIND_COOLDOWN_HOURS.
 */
export async function remindRotation(userId: string, rotationId: string, now = new Date()): Promise<{ reminded: number; nextAllowedAt: string }> {
  const r = await loadRotation(rotationId);
  return prisma.$transaction(async (tx) => {
    const current = await lockCircleAndRotation(tx, r.circleId, rotationId);
    const actor = await activeMember(r.circleId, userId, tx);
    if (actor.role === 'MEMBER' && current.createdById !== userId) {
      throw new AppError('CIRCLE_FORBIDDEN', 'Only the organiser can send reminders', 403);
    }
    const since = new Date(now.getTime() - REMIND_COOLDOWN_HOURS * 3_600_000);
    const last = await tx.circleEvent.findFirst({
      where: { circleId: r.circleId, action: 'ROTATION_REMINDED', createdAt: { gte: since }, data: { path: ['rotationId'], equals: rotationId } },
      orderBy: { createdAt: 'desc' },
    });
    if (last) {
      const nextAllowedAt = new Date(last.createdAt.getTime() + REMIND_COOLDOWN_HOURS * 3_600_000).toISOString();
      throw new AppError('REMINDER_TOO_SOON', `You can remind members again after ${nextAllowedAt.slice(0, 16).replace('T', ' ')} UTC`, 429);
    }
    const circle = await tx.circle.findUniqueOrThrow({ where: { id: r.circleId }, select: { name: true } });
    const organiser = await displayName(tx, userId);
    let targets: string[] = [];
    let notice: RotationNotice;
    if (current.status === 'PENDING_ACCEPTANCE') {
      targets = current.slots.filter(s => !s.acceptedAt).map(s => s.userId);
      notice = {
        title: 'Reminder: agree to rotating savings',
        body: `${organiser} is waiting for you to agree to rotating savings in "${circle.name}". `
          + `Agree by ${isoDay(acceptDeadline(current.createdAt))} or it is called off.`,
        data: { kind: 'ROTATION_REMINDER', circleId: r.circleId, rotationId },
      };
    } else if (current.status === 'ACTIVE') {
      const round = await tx.circleRotationRound.findUniqueOrThrow({
        where: { rotationId_number: { rotationId, number: current.currentRound } }, include: { payments: true },
      });
      const paid = new Set(round.payments.map(p => p.userId));
      targets = current.slots.filter(s => !paid.has(s.userId)).map(s => s.userId);
      notice = {
        title: `Reminder: round ${round.number} contribution`,
        body: `${organiser} reminds you to pay ${money(current.contributionAmount, current.currencyCode)} for round ${round.number} `
          + `of "${circle.name}", due ${isoDay(round.dueDate)}. The pot goes out once everyone has paid.`,
        data: { kind: 'ROTATION_REMINDER', circleId: r.circleId, rotationId, round: round.number },
      };
    } else {
      throw new AppError('ROTATION_CLOSED', 'This rotation has finished', 409);
    }
    targets = targets.filter(id => id !== userId);
    if (!targets.length) throw new AppError('NOTHING_TO_REMIND', 'Nobody is holding this rotation up right now', 409);
    const reminded = await notify(tx, targets, notice);
    await event(tx, r.circleId, 'ROTATION_REMINDED', userId, { rotationId, members: reminded });
    return { reminded, nextAllowedAt: new Date(now.getTime() + REMIND_COOLDOWN_HOURS * 3_600_000).toISOString() };
  }, TX_OPTIONS);
}

// ─────────────────────── scheduled jobs (cron) ───────────────────────

/** Calls off rotations still waiting for agreement after ACCEPT_WINDOW_DAYS. No money is held yet. */
export async function expireStaleRotations(now = new Date()): Promise<number> {
  const cutoff = new Date(now.getTime() - ACCEPT_WINDOW_DAYS * DAY_MS);
  const stale = await prisma.circleRotation.findMany({
    where: { status: 'PENDING_ACCEPTANCE', createdAt: { lt: cutoff } }, select: { id: true, circleId: true }, take: 200,
  });
  let expired = 0;
  for (const s of stale) {
    try {
      const done = await prisma.$transaction(async (tx) => {
        await tx.$queryRawUnsafe('SELECT id FROM circles WHERE id = $1::uuid FOR UPDATE', s.circleId);
        await tx.$queryRawUnsafe('SELECT id FROM circle_rotations WHERE id = $1::uuid FOR UPDATE', s.id);
        const r = await tx.circleRotation.findUniqueOrThrow({ where: { id: s.id }, include: { slots: true, circle: { select: { name: true } } } });
        if (r.status !== 'PENDING_ACCEPTANCE') return false; // started or cancelled meanwhile
        await tx.circleRotation.update({ where: { id: r.id }, data: { status: 'CANCELLED' } });
        const waiting = r.slots.filter(x => !x.acceptedAt).length;
        await event(tx, r.circleId, 'ROTATION_EXPIRED', null, { rotationId: r.id, notAgreed: waiting });
        await notify(tx, [r.createdById, ...r.slots.map(x => x.userId)], {
          title: 'Rotating savings called off',
          body: `The rotating savings in "${r.circle.name}" did not start: ${waiting} member${waiting === 1 ? '' : 's'} `
            + `had not agreed within ${ACCEPT_WINDOW_DAYS} days. No money was collected. The organiser can set it up again.`,
          data: { kind: 'ROTATION_EXPIRED', circleId: r.circleId, rotationId: r.id },
        });
        return true;
      }, TX_OPTIONS);
      if (done) expired++;
    } catch (err) {
      console.error('[rotations] expiry failed', s.id, err);
    }
  }
  return expired;
}

/**
 * Daily contribution reminders for the open round of every active rotation: the day before, on the
 * due date, and on OVERDUE_REMINDER_DAYS after it. Organisers hear about late members the day after
 * the due date. Safe to run more than once a day: each reminder is sent once per member per day.
 */
export async function sendRotationReminders(now = new Date()): Promise<number> {
  const startOfDay = utcDay(now);
  const rounds = await prisma.circleRotationRound.findMany({
    where: { status: 'COLLECTING', rotation: { status: 'ACTIVE' } },
    include: {
      payments: { select: { userId: true } },
      rotation: { include: { slots: { select: { userId: true } }, circle: { select: { name: true } } } },
    },
    take: 500,
  });
  let sent = 0;
  for (const round of rounds) {
    const kind = reminderFor(round.dueDate, now);
    if (!kind) continue;
    const r = round.rotation;
    const paid = new Set(round.payments.map(p => p.userId));
    const late = r.slots.map(s => s.userId).filter(id => !paid.has(id));
    if (!late.length) continue;
    const already = await prisma.notification.findMany({
      where: { userId: { in: [...late, r.createdById] }, createdAt: { gte: startOfDay }, data: { path: ['roundId'], equals: round.id } },
      select: { userId: true },
    });
    const done = new Set(already.map(n => n.userId));
    const due = isoDay(round.dueDate);
    const amount = money(r.contributionAmount, r.currencyCode);
    const text: Record<ReminderKind, { title: string; body: string }> = {
      DUE_TOMORROW: { title: `Round ${round.number} is due tomorrow`, body: `Pay ${amount} into "${r.circle.name}" by ${due}.` },
      DUE_TODAY: { title: `Round ${round.number} is due today`, body: `Pay ${amount} into "${r.circle.name}" today. The pot goes out once everyone has paid.` },
      OVERDUE: { title: `Round ${round.number} is overdue`, body: `Your ${amount} for "${r.circle.name}" was due ${due}. The others are waiting for the payout.` },
    };
    const toRemind = late.filter(id => !done.has(id));
    if (toRemind.length) {
      sent += await notify(prisma, toRemind, {
        ...text[kind], data: { kind: `ROTATION_${kind}`, circleId: r.circleId, rotationId: r.id, roundId: round.id, round: round.number },
      });
    }
    const daysLate = Math.round((startOfDay.getTime() - utcDay(round.dueDate).getTime()) / DAY_MS);
    if (daysLate === 1 && !done.has(r.createdById)) {
      sent += await notify(prisma, [r.createdById], {
        title: `Round ${round.number}: ${late.length} member${late.length === 1 ? '' : 's'} late`,
        body: `${late.length} of ${r.slots.length} members have not paid round ${round.number} of "${r.circle.name}" (due ${due}). `
          + 'They have been reminded. You can remind them again from the rotation screen.',
        data: { kind: 'ROTATION_LATE_SUMMARY', circleId: r.circleId, rotationId: r.id, roundId: round.id, round: round.number },
      });
    }
  }
  return sent;
}

// ─────────────────────── pay in, and the auto payout ───────────────────────

export interface RotationPaymentResult {
  transaction: Transaction;
  /** Set when this payment completed the round and the pot was paid out. */
  payout: Transaction | null;
}

/**
 * The member pays this round's contribution into the pot with their PIN. If that was the last
 * payment the round was waiting for, the pot goes to the round's recipient in the same database
 * transaction, and the next round opens.
 */
export async function payRotation(userId: string, rotationId: string, pin: string, idempotencyKey: string): Promise<RotationPaymentResult> {
  const r = await loadRotation(rotationId);
  await activeMember(r.circleId, userId);
  await verifyPin(userId, pin);
  const user = await prisma.user.findUniqueOrThrow({ where: { id: userId } });
  assertCanSend(user);
  const key = `circle-rotation:${rotationId}:${idempotencyKey}`;
  await assertWithinKycLimits(user, r.contributionAmount, key);
  const source = await getOrCreateUserWallet(prisma, userId, r.currencyCode);

  return prisma.$transaction(async (tx) => {
    const current = await lockCircleAndRotation(tx, r.circleId, rotationId);
    const existing = await tx.transaction.findUnique({
      where: { initiatorUserId_idempotencyKey: { initiatorUserId: userId, idempotencyKey: key } },
    });
    if (existing) {
      if (existing.type !== 'CIRCLE_CONTRIBUTION' || existing.sourceWalletId !== source.id ||
          existing.destinationWalletId !== current.walletId || existing.amount !== current.contributionAmount) {
        throw new AppError('IDEMPOTENCY_KEY_REUSED', 'This payment key was used for different details', 409);
      }
      const payment = await tx.circleRotationPayment.findUnique({ where: { transactionId: existing.id }, include: { round: true } });
      return { transaction: existing, payout: payment?.round.payoutTransactionId
        ? await tx.transaction.findUnique({ where: { id: payment.round.payoutTransactionId } }) : null };
    }
    if (current.status !== 'ACTIVE' || !current.wallet) {
      throw new AppError('ROTATION_NOT_ACTIVE', current.status === 'PENDING_ACCEPTANCE'
        ? 'This rotation starts once every member has accepted it' : 'This rotation is not taking payments', 409);
    }
    if (!current.slots.some(s => s.userId === userId)) throw new AppError('NOT_IN_ROTATION', 'You are not part of this rotation', 403);
    const membership = await tx.circleMember.findUnique({ where: { circleId_userId: { circleId: r.circleId, userId } } });
    if (membership?.status !== 'ACTIVE') throw new AppError('CIRCLE_NOT_FOUND', 'Circle not found', 404);
    const round = await tx.circleRotationRound.findUniqueOrThrow({
      where: { rotationId_number: { rotationId, number: current.currentRound } }, include: { payments: true },
    });
    if (round.payments.some(p => p.userId === userId)) {
      throw new AppError('ALREADY_PAID', `You have already paid round ${round.number}`, 409);
    }

    const circle = await tx.circle.findUniqueOrThrow({ where: { id: r.circleId } });
    const txn = await tx.transaction.create({ data: {
      reference: newTransactionReference(), type: 'CIRCLE_CONTRIBUTION', status: 'PROCESSING',
      initiatorUserId: userId, idempotencyKey: key, sourceWalletId: source.id,
      destinationWalletId: current.wallet.id, amount: current.contributionAmount, currencyCode: current.currencyCode, fee: 0n,
      description: `${circle.name}: round ${round.number}`,
      metadata: { circleId: r.circleId, rotationId, round: round.number, payNumber: current.payNumber },
      events: { create: { fromStatus: null, toStatus: 'PROCESSING', actorType: 'USER', actorId: userId } },
    } });
    // The ledger refuses the posting if the member's balance is short (INSUFFICIENT_FUNDS).
    await postLedgerLines(tx, txn.id, transferLines(source.id, current.wallet.id, current.contributionAmount, 0n, current.wallet.id));
    const paid = await tx.transaction.update({ where: { id: txn.id }, data: {
      status: 'SUCCESS', completedAt: new Date(),
      events: { create: { fromStatus: 'PROCESSING', toStatus: 'SUCCESS', actorType: 'USER', actorId: userId } },
    } });
    await tx.circleRotationPayment.create({ data: { roundId: round.id, userId, amount: current.contributionAmount, transactionId: txn.id } });
    await event(tx, r.circleId, 'ROTATION_PAYMENT', userId, { rotationId, round: round.number, transactionId: txn.id });

    const payout = round.payments.length + 1 === current.slots.length
      ? await payOutRound(tx, current, round.id, circle.name)
      : null;
    return { transaction: paid, payout };
  }, TX_OPTIONS);
}

// Caller holds the circle and rotation locks, and has just recorded the round's last payment.
async function payOutRound(
  tx: Prisma.TransactionClient,
  rotation: CircleRotation & { slots: { userId: string }[] },
  roundId: string,
  circleName: string,
): Promise<Transaction> {
  const round = await tx.circleRotationRound.findUniqueOrThrow({ where: { id: roundId }, include: { payments: true } });
  const pot = potFor(rotation.contributionAmount, rotation.slots.length);
  const collected = round.payments.reduce((sum, p) => sum + p.amount, 0n);
  const wallet = await tx.wallet.findUniqueOrThrow({ where: { id: rotation.walletId! } });
  if (round.status !== 'COLLECTING' || round.payoutTransactionId || collected !== pot || wallet.balance < pot) {
    throw new AppError('ROTATION_REVIEW_REQUIRED', 'This round needs reconciliation before it can pay out', 409);
  }
  const destination = await getOrCreateUserWallet(tx, round.recipientUserId, rotation.currencyCode);
  const txn = await tx.transaction.create({ data: {
    reference: newTransactionReference(), type: 'CIRCLE_RELEASE', status: 'PROCESSING',
    sourceWalletId: wallet.id, destinationWalletId: destination.id, amount: pot, currencyCode: rotation.currencyCode, fee: 0n,
    description: `${circleName}: your turn, round ${round.number}`,
    metadata: { circleId: rotation.circleId, rotationId: rotation.id, round: round.number, payNumber: rotation.payNumber },
    events: { create: { fromStatus: null, toStatus: 'PROCESSING', actorType: 'SYSTEM' } },
  } });
  await postLedgerLines(tx, txn.id, transferLines(wallet.id, destination.id, pot, 0n, destination.id));
  const done = await tx.transaction.update({ where: { id: txn.id }, data: {
    status: 'SUCCESS', completedAt: new Date(),
    events: { create: { fromStatus: 'PROCESSING', toStatus: 'SUCCESS', actorType: 'SYSTEM' } },
  } });
  await tx.circleRotationRound.update({ where: { id: round.id }, data: { status: 'PAID_OUT', payoutTransactionId: txn.id, paidOutAt: new Date() } });
  await event(tx, rotation.circleId, 'ROTATION_PAYOUT', null, {
    rotationId: rotation.id, round: round.number, recipientUserId: round.recipientUserId, amountMinor: pot.toString(), transactionId: txn.id,
  });

  await notify(tx, [round.recipientUserId], {
    title: 'Your turn: pot received',
    body: `You received ${money(pot, rotation.currencyCode)} from "${circleName}", round ${round.number}. It is in your SurePesa wallet.`,
    data: { kind: 'ROTATION_PAYOUT', circleId: rotation.circleId, rotationId: rotation.id, round: round.number },
  });

  const next = round.number + 1;
  if (next > rotation.slots.length) {
    await tx.circleRotation.update({ where: { id: rotation.id }, data: { status: 'COMPLETED', completedAt: new Date() } });
    await event(tx, rotation.circleId, 'ROTATION_COMPLETED', null, { rotationId: rotation.id });
  } else {
    await tx.circleRotationRound.update({ where: { rotationId_number: { rotationId: rotation.id, number: next } }, data: { status: 'COLLECTING' } });
    await tx.circleRotation.update({ where: { id: rotation.id }, data: { currentRound: next } });
  }
  return done;
}

// ─────────────────────── views ───────────────────────

const name = (u: { phoneNumber: string | null; profile: { firstName: string; lastName: string } | null }) =>
  u.profile ? `${u.profile.firstName} ${u.profile.lastName}` : null;

/** Everything the rotation screen shows: the pot, the order, each round and who has paid it. */
export async function getRotation(userId: string, rotationId: string, now = new Date()) {
  const r = await loadRotation(rotationId);
  await activeMember(r.circleId, userId);
  const full = await prisma.circleRotation.findUniqueOrThrow({
    where: { id: rotationId },
    include: {
      circle: { select: { id: true, name: true, reference: true } },
      wallet: { select: { balance: true } },
      slots: { orderBy: { position: 'asc' }, include: { user: { select: { phoneNumber: true, profile: { select: { firstName: true, lastName: true } } } } } },
      rounds: {
        orderBy: { number: 'asc' },
        include: {
          payments: { orderBy: { paidAt: 'asc' }, include: { transaction: { select: { reference: true } } } },
          payoutTransaction: { select: { reference: true } },
        },
      },
    },
  });
  const today = now.toISOString().slice(0, 10);
  const people = new Map(full.slots.map(s => [s.userId, { name: name(s.user), phone: s.user.phoneNumber }]));
  const pot = potFor(full.contributionAmount, full.slots.length);
  const lastReminder = await prisma.circleEvent.findFirst({
    where: { circleId: full.circleId, action: 'ROTATION_REMINDED', data: { path: ['rotationId'], equals: full.id } },
    orderBy: { createdAt: 'desc' }, select: { createdAt: true },
  });
  const remindAgainAt = lastReminder ? new Date(lastReminder.createdAt.getTime() + REMIND_COOLDOWN_HOURS * 3_600_000) : null;
  return {
    /** Last moment to agree, while it is still waiting for members. */
    acceptBy: full.status === 'PENDING_ACCEPTANCE' ? acceptDeadline(full.createdAt).toISOString() : null,
    /** When the organiser can send the next reminder; null = now. */
    remindAgainAt: remindAgainAt && remindAgainAt > now ? remindAgainAt.toISOString() : null,
    id: full.id,
    circle: full.circle,
    payNumber: full.payNumber,
    status: full.status,
    contributionMinor: full.contributionAmount.toString(),
    potMinor: pot.toString(),
    currencyCode: full.currencyCode,
    frequency: full.frequency,
    startDate: full.startDate.toISOString().slice(0, 10),
    currentRound: full.currentRound,
    heldMinor: (full.wallet?.balance ?? 0n).toString(),
    createdById: full.createdById,
    me: {
      userId,
      position: full.slots.find(s => s.userId === userId)?.position ?? null,
      accepted: Boolean(full.slots.find(s => s.userId === userId)?.acceptedAt),
      paidCurrentRound: full.rounds.find(x => x.number === full.currentRound)?.payments.some(p => p.userId === userId) ?? false,
    },
    order: full.slots.map(s => ({
      position: s.position, userId: s.userId, ...people.get(s.userId)!, accepted: Boolean(s.acceptedAt),
    })),
    rounds: full.rounds.map(round => {
      const paidBy = new Set(round.payments.map(p => p.userId));
      const dueDate = round.dueDate.toISOString().slice(0, 10);
      return {
        number: round.number,
        status: round.status,
        dueDate,
        recipient: { userId: round.recipientUserId, ...people.get(round.recipientUserId)! },
        collectedMinor: round.payments.reduce((sum, p) => sum + p.amount, 0n).toString(),
        payoutReference: round.payoutTransaction?.reference ?? null,
        paidOutAt: round.paidOutAt?.toISOString() ?? null,
        payments: round.payments.map(p => ({
          userId: p.userId, name: people.get(p.userId)?.name ?? null, amountMinor: p.amount.toString(),
          paidAt: p.paidAt.toISOString(), reference: p.transaction.reference, method: 'SUREPESA_WALLET',
        })),
        // Who still owes this round, and whether they are past the due date.
        outstanding: round.status === 'COLLECTING'
          ? full.slots.filter(s => !paidBy.has(s.userId)).map(s => ({
            userId: s.userId, name: people.get(s.userId)?.name ?? null, late: today > dueDate,
          }))
          : [],
      };
    }),
  };
}

export async function listRotations(userId: string, circleId: string) {
  await activeMember(circleId, userId);
  const rows = await prisma.circleRotation.findMany({
    where: { circleId }, orderBy: { createdAt: 'desc' }, include: { _count: { select: { slots: true } }, wallet: { select: { balance: true } } },
  });
  return rows.map(r => ({
    id: r.id,
    payNumber: r.payNumber,
    status: r.status,
    contributionMinor: r.contributionAmount.toString(),
    potMinor: potFor(r.contributionAmount, r._count.slots).toString(),
    currencyCode: r.currencyCode,
    frequency: r.frequency,
    members: r._count.slots,
    currentRound: r.currentRound,
    heldMinor: (r.wallet?.balance ?? 0n).toString(),
  }));
}

/** Finds a rotation by its pay number, for paying "to the Circle's lipa namba". Members only. */
export async function findRotationByPayNumber(userId: string, payNumber: string) {
  const r = await prisma.circleRotation.findUnique({ where: { payNumber } });
  if (!r) throw new AppError('ROTATION_NOT_FOUND', 'No Circle uses this pay number', 404);
  await activeMember(r.circleId, userId);
  return getRotation(userId, r.id);
}
