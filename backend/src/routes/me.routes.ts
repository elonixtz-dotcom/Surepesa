import { Router } from 'express';
import { createHash } from 'node:crypto';
import { encryptPushDeviceToken } from '../services/push-device-crypto';
import { z } from 'zod';
import { env } from '../config/env';
import { prisma } from '../lib/prisma';
import { AppError } from '../lib/errors';
import { fromMinorUnits } from '../lib/money';
import { requireAuth } from '../middleware/auth';
import { requireDeviceIntegrity } from '../middleware/device-integrity';
import { getOrCreateUserWallet } from '../services/wallet.service';
import { setPin, verifyPin } from '../services/pin.service';

export const meRouter = Router();
meRouter.use(requireAuth);
// First authenticated call of a session is the login gate for Play Integrity (no-op until
// configured). A short-lived pass is cached so routine /v1/me polls are not re-checked each time.
meRouter.use(requireDeviceIntegrity('login'));

/** Public view of the current user. Never includes password/PIN hashes or auth internals. */
async function loadMe(userId: string) {
  const user = await prisma.user.findUniqueOrThrow({
    where: { id: userId },
    include: { profile: true, wallets: { include: { currency: true } } },
  });
  return {
    id: user.id,
    email: user.email,
    phoneNumber: user.phoneNumber,
    accountType: user.accountType,
    status: user.status,
    kycStatus: user.kycStatus,
    kycTier: user.kycTier,
    hasPin: Boolean(user.pinHash),
    profile: user.profile,
    wallets: user.wallets.map((w) => ({
      id: w.id,
      currency: w.currencyCode,
      balance: fromMinorUnits(w.balance, w.currency.minorUnits),
      status: w.status,
    })),
    // Optional modules this API serves (FEATURE_* variables), so the app shows exactly those.
    features: {
      cards: env.FEATURE_CARDS === 'true',
      escrow: env.FEATURE_ESCROW === 'true',
      borderless: env.FEATURE_BORDERLESS === 'true',
    },
  };
}

/** Current user, profile and wallets (balances as decimal strings). */
meRouter.get('/', async (req, res) => {
  res.json(await loadMe(req.user!.id));
});

const onboardingSchema = z.object({
  firstName: z.string().trim().min(1).max(60),
  middleName: z.string().trim().max(60).optional(),
  lastName: z.string().trim().min(1).max(60),
  // Tanzanian mobile numbers in E.164: +255 followed by 9 digits starting 6 or 7.
  phoneNumber: z.string().regex(/^\+255[67]\d{8}$/, 'Use the format +2557XXXXXXXX'),
});

/** Completes registration after sign-in: profile, phone number and the TZS wallet. */
meRouter.post('/onboarding', async (req, res) => {
  const input = onboardingSchema.parse(req.body);
  const owner = await prisma.user.findUnique({ where: { phoneNumber: input.phoneNumber } });
  if (owner && owner.id !== req.user!.id) {
    throw new AppError('PHONE_IN_USE', 'This phone number is already registered', 409);
  }

  const { phoneNumber, ...profile } = input;
  await prisma.user.update({
    where: { id: req.user!.id },
    data: {
      phoneNumber,
      // TODO(milestone 2): require OTP verification of the phone before activating.
      status: req.user!.status === 'PENDING_VERIFICATION' ? 'ACTIVE' : undefined,
      profile: { upsert: { create: profile, update: profile } },
    },
  });
  await getOrCreateUserWallet(prisma, req.user!.id, 'TZS');
  res.status(201).json(await loadMe(req.user!.id));
});

const pinSchema = z.object({
  pin: z.string().regex(/^\d{4,6}$/, 'Your PIN must be 4 to 6 digits'),
  currentPin: z.string().regex(/^\d{4,6}$/).optional(),
});

/** Set the transaction PIN, or change it (needs the current PIN). */
meRouter.put('/pin', async (req, res) => {
  const { pin, currentPin } = pinSchema.parse(req.body);
  await setPin(req.user!.id, pin, currentPin);
  res.status(204).end();
});

/**
 * Check the PIN to unlock the app on open. Same lockout as payments: wrong attempts count
 * towards PIN_LOCKED, so this cannot be used to guess a PIN faster than paying would.
 */
meRouter.post('/pin/verify', async (req, res) => {
  const { pin } = pinSchema.pick({ pin: true }).parse(req.body);
  await verifyPin(req.user!.id, pin);
  res.status(204).end();
});

const pushDeviceSchema = z.object({
  token: z.string().trim().min(32).max(4096),
  platform: z.enum(['ANDROID', 'IOS', 'WEB']),
  deviceId: z.string().trim().min(1).max(200).optional(),
});

/** Register/update this signed-in user's FCM device. Raw tokens are never stored in plaintext. */
meRouter.post('/devices/push', async (req, res) => {
  const input = pushDeviceSchema.parse(req.body);
  const tokenHash = createHash('sha256').update(input.token).digest('hex');
  const encryptedToken = encryptPushDeviceToken(input.token);
  const device = await prisma.$transaction(async tx => {
    const previous = await tx.pushDevice.findUnique({ where: { tokenHash }, select: { id: true, userId: true } });
    if (previous && previous.userId !== req.user!.id) {
      // A physical device changing accounts must never inherit the prior account's queued alerts.
      await tx.pushNotificationDelivery.updateMany({
        where: { deviceId: previous.id, status: { in: ['PENDING', 'RETRY', 'SENDING'] } },
        data: { status: 'DEAD', lastError: 'Device account changed' },
      });
    }
    return tx.pushDevice.upsert({
      where: { tokenHash },
      create: { userId: req.user!.id, tokenHash, encryptedToken, platform: input.platform, deviceId: input.deviceId, active: true, lastSeenAt: new Date() },
      update: { userId: req.user!.id, encryptedToken, platform: input.platform, deviceId: input.deviceId, active: true, lastSeenAt: new Date() },
      select: { id: true, platform: true, active: true, lastSeenAt: true },
    });
  });
  res.status(200).json(device);
});

/** Remove only this user's device registration. */
meRouter.delete('/devices/push', async (req, res) => {
  const { token } = z.object({ token: z.string().trim().min(32).max(4096) }).parse(req.body);
  const tokenHash = createHash('sha256').update(token).digest('hex');
  await prisma.pushDevice.updateMany({ where: { userId: req.user!.id, tokenHash }, data: { active: false } });
  res.status(204).end();
});

/** Latest in-app notifications for the bell, newest first. */
meRouter.get('/notifications', async (req, res) => {
  const notifications = await prisma.notification.findMany({
    where: { userId: req.user!.id },
    orderBy: { createdAt: 'desc' },
    take: 50,
  });
  res.json({
    notifications: notifications.map((n) => ({
      id: n.id,
      title: n.title,
      body: n.body,
      data: n.data,
      read: n.readAt != null,
      createdAt: n.createdAt.toISOString(),
    })),
    unread: notifications.filter((n) => n.readAt == null).length,
  });
});

/** Mark every notification as read (the bell screen calls this on open). */
meRouter.post('/notifications/read-all', async (req, res) => {
  await prisma.notification.updateMany({
    where: { userId: req.user!.id, readAt: null },
    data: { readAt: new Date() },
  });
  res.status(204).end();
});
