import express, { Router } from 'express';
import { createHash, randomUUID } from 'node:crypto';
import { env } from '../config/env';
import { putObject } from '../lib/storage';
import { z } from 'zod';
import { prisma, TX_OPTIONS } from '../lib/prisma';
import { AppError } from '../lib/errors';
import { requireAuth } from '../middleware/auth';
import { displayMoney, maskPhone, minorUnitsOf, presentReceipt, receiptInclude, registeredName } from '../services/receipt.service';
import { getOrCreateBusinessWallet } from '../services/wallet.service';
import { businessDayLabel } from '../lib/business-day';
import { toMinorUnits } from '../lib/money';
import { hasPostedMerchantReceipt, loadPaymentSourceReport, paymentSourcePeriod } from '../modules/gateway/payment-source-report.service';
import { Prisma } from '@prisma/client';
import { newMerchantCode } from '../lib/reference';

/**
 * Merchant portal: /v1/merchant
 *
 * Everything the merchant dashboard shows comes from one call, so the page renders in a
 * single round trip (each round trip to Neon is slow from East Africa).
 */
export const merchantRouter = Router();
merchantRouter.use(requireAuth);

const CURRENCY = 'TZS';
const DAY_MS = 86_400_000;
const SUCCEEDED = ['SUCCESS', 'REVERSED'] as const; // a reversed payment did succeed first

merchantRouter.get('/overview', async (req, res) => {
  const { businessId } = z.object({ businessId: z.string().uuid().optional() }).parse(req.query);
  res.json(await merchantOverview(req.user!.id, businessId));
});

/** The merchant dashboard in one object. */
export async function merchantOverview(userId: string, businessId?: string) {

  const [owner, businesses] = await Promise.all([
    prisma.user.findUniqueOrThrow({
      where: { id: userId },
      include: { profile: true },
    }),
    prisma.business.findMany({ where: { ownerId: userId }, orderBy: { createdAt: 'asc' } }),
  ]);
  if (!businesses.length) throw new AppError('NO_BUSINESS', 'You have no business on SurePesa yet', 404);
  const business = businessId ? businesses.find((b) => b.id === businessId) : businesses[0];
  if (!business) throw new AppError('BUSINESS_NOT_FOUND', 'Business not found', 404);

  const wallet = await getOrCreateBusinessWallet(prisma, business.id, CURRENCY);
  const period = paymentSourcePeriod({});
  const previousPeriod = {
    from: businessDayLabel(new Date(period.dayStart.getTime() - 30 * DAY_MS)),
    to: businessDayLabel(new Date(period.dayStart.getTime() - 1)),
  };
  // Wallet payments and V2 external-payer collections (hosted checkout) both count as sales.
  const payments = { destinationWalletId: wallet.id, type: { in: ['MERCHANT_PAYMENT', 'MERCHANT_COLLECTION'] as ('MERCHANT_PAYMENT' | 'MERCHANT_COLLECTION')[] } };

  const [last30, prev30, attemptStatuses, customers, everPaid, recent, openRequests] = await Promise.all([
    loadPaymentSourceReport({ businessId: business.id, from: period.from, to: period.to }),
    loadPaymentSourceReport({ businessId: business.id, ...previousPeriod }),
    prisma.transaction.groupBy({ by: ['status'], where: { ...payments, createdAt: { gte: period.dayStart, lt: period.dayEnd } }, _count: { _all: true } }),
    prisma.transaction.groupBy({ by: ['sourceWalletId'], where: { ...payments, status: { in: [...SUCCEEDED] } } }),
    hasPostedMerchantReceipt(wallet.id),
    prisma.transaction.findMany({
      relationLoadStrategy: 'join',
      where: { ...payments },
      orderBy: { createdAt: 'desc' },
      take: 8,
      include: receiptInclude,
    }),
    prisma.qrCode.count({ where: { businessId: business.id, type: 'DYNAMIC', usedAt: null, isActive: true, expiresAt: { gt: new Date() } } }),
  ]);

  // Only merchant setup is required. Receiving a first payment is an optional milestone;
  // personal linked payment methods are not business payout destinations.
  const detailsMissing = [
    !business.category && 'category',
    !business.region && 'region',
    !business.phoneNumber && 'phone number',
    !business.registrationNo && !business.tin && 'BRELA number or TIN',
  ].filter(Boolean) as string[];
  const steps = [
    {
      key: 'details',
      label: 'Business details',
      required: true,
      available: true,
      done: detailsMissing.length === 0,
      detail: detailsMissing.length ? `Add ${detailsMissing.join(', ')}` : 'Complete',
    },
    {
      key: 'verification',
      label: 'Business verification',
      required: true,
      available: true,
      done: business.kycStatus === 'APPROVED',
      detail: {
        NOT_STARTED: 'Upload your registration documents',
        PENDING: 'In review, usually within one working day',
        APPROVED: 'Verified',
        REJECTED: 'Needs changes: see the reviewer note',
      }[business.kycStatus],
      state: business.kycStatus,
    },
    {
      key: 'payout',
      label: 'Payout account',
      required: false,
      available: false,
      done: false,
      detail: 'Business payout linking is not available yet',
    },
    {
      key: 'first_payment',
      label: 'First payment',
      required: false,
      available: true,
      done: everPaid,
      detail: everPaid ? 'Received' : 'Share your merchant payment ID or a payment request',
    },
  ];

  const units = await minorUnitsOf(CURRENCY);
  const money = (major: string) => displayMoney(toMinorUnits(major, units), CURRENCY);
  // Same financial selection as Reports, including earlier-created requests settled today.
  const days = await Promise.all(last30.days.slice(-14).map(async day => ({ day: day.day, count: day.settledCount, volume: await money(day.gross) })));
  // Attempt outcomes are a distinct creation-date cohort, not collection revenue.
  const succeededAttempts = attemptStatuses.filter(row => row.status === 'SUCCESS' || row.status === 'REVERSED').reduce((count, row) => count + row._count._all, 0);
  const failedAttempts = attemptStatuses.find(row => row.status === 'FAILED')?._count._all ?? 0;
  return {
    owner: { name: registeredName(owner.profile), phone: maskPhone(owner.phoneNumber) },
    businesses: businesses.map((b) => ({ id: b.id, tradingName: b.tradingName, merchantCode: b.merchantCode })),
    business: {
      id: business.id,
      tradingName: business.tradingName,
      legalName: business.legalName,
      merchantCode: business.merchantCode,
      kycStatus: business.kycStatus,
      balance: await money(last30.walletBalance),
    },
    onboarding: { steps, done: steps.filter((s) => s.required && s.done).length, total: steps.filter((s) => s.required).length },
    stats: {
      volume30d: await money(last30.summary.gross),
      volumePrev30d: await money(prev30.summary.gross),
      payments30d: last30.summary.settledCount,
      customers: customers.length,
      successRate30d: succeededAttempts + failedAttempts > 0 ? succeededAttempts / (succeededAttempts + failedAttempts) : null,
      successRateBasis: 'TRANSACTIONS_CREATED_IN_PERIOD',
    },
    daily: days,
    recent: await Promise.all(recent.map((t) => presentReceipt(t, userId))),
    openPaymentRequests: openRequests,
  };
}

// ───────────────────────── Onboarding ─────────────────────────

/** Where a signed-in merchant is in onboarding: profile done? any business yet? */
merchantRouter.get('/session', async (req, res) => {
  const user = await prisma.user.findUniqueOrThrow({
    where: { id: req.user!.id },
    include: { profile: true, businesses: { orderBy: { createdAt: 'asc' }, select: { id: true, tradingName: true, merchantCode: true } } },
  });
  res.json({
    email: user.email,
    name: registeredName(user.profile),
    phone: maskPhone(user.phoneNumber),
    profileComplete: Boolean(user.profile && user.phoneNumber),
    businesses: user.businesses,
  });
});

const MAX_BUSINESSES = 3;
const tzPhone = z.string().regex(/^\+255[67]\d{8}$/, 'Use the format +2557XXXXXXXX');
const businessFields = {
  legalName: z.string().trim().min(2).max(120),
  tradingName: z.string().trim().min(2).max(80),
  category: z.string().trim().min(2).max(60),
  region: z.string().trim().min(2).max(60),
  address: z.string().trim().max(200).optional(),
  phoneNumber: tzPhone.optional(),
  email: z.string().trim().email().max(120).optional(),
  // BRELA registration number and/or TRA Taxpayer Identification Number.
  registrationNo: z.string().trim().min(3).max(40).optional(),
  tin: z.string().trim().regex(/^\d{3}-?\d{3}-?\d{3}$/, 'A TIN has 9 digits, e.g. 123-456-789').optional(),
};

/** Register a business. The owner must have completed their own profile first. */
merchantRouter.post('/businesses', async (req, res) => {
  const input = z.object(businessFields).parse(req.body);
  const user = await prisma.user.findUniqueOrThrow({ where: { id: req.user!.id }, include: { profile: true } });
  if (!user.profile || !user.phoneNumber || user.status !== 'ACTIVE') {
    throw new AppError('PROFILE_REQUIRED', 'Add your name and phone number before registering a business', 409);
  }
  if ((await prisma.business.count({ where: { ownerId: user.id } })) >= MAX_BUSINESSES) {
    throw new AppError('TOO_MANY_BUSINESSES', `You can register up to ${MAX_BUSINESSES} businesses`, 409);
  }

  // Merchant codes are random; retry on the rare collision.
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      const business = await prisma.business.create({
        data: { ...input, ownerId: user.id, merchantCode: newMerchantCode() },
      });
      await getOrCreateBusinessWallet(prisma, business.id, CURRENCY);
      if (user.accountType !== 'BUSINESS') await prisma.user.update({ where: { id: user.id }, data: { accountType: 'BUSINESS' } });
      res.status(201).json({ id: business.id, tradingName: business.tradingName, merchantCode: business.merchantCode });
      return;
    } catch (err) {
      if (!(err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002')) throw err;
    }
  }
  throw new AppError('MERCHANT_CODE_UNAVAILABLE', 'Could not allocate a till number. Please try again.', 503);
});

/** Complete or correct business details. Legal identifiers are locked during and after review. */
merchantRouter.patch('/businesses/:id', async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const input = z.object(businessFields).partial().parse(req.body);
  const updated = await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM businesses WHERE id = ${id}::uuid FOR UPDATE`;
    const business = await tx.business.findUnique({ where: { id } });
    if (!business || business.ownerId !== req.user!.id) throw new AppError('BUSINESS_NOT_FOUND', 'Business not found', 404);
    if (['APPROVED', 'PENDING'].includes(business.kycStatus) && (input.legalName !== undefined || input.registrationNo !== undefined || input.tin !== undefined)) {
      throw new AppError('VERIFIED_DETAILS_LOCKED', 'Contact support to change legal identifiers during or after verification', 409);
    }
    return tx.business.update({ where: { id }, data: input });
  }, TX_OPTIONS);
  res.json({ id: updated.id, tradingName: updated.tradingName, merchantCode: updated.merchantCode });
});

const KYB_TYPES = ['BUSINESS_REGISTRATION', 'TIN_CERTIFICATE'] as const;
const KYB_MIME: Record<string, string> = { 'image/jpeg': 'jpg', 'image/png': 'png', 'application/pdf': 'pdf' };
const KYB_MAX = 4 * 1024 * 1024;

merchantRouter.get('/businesses/:id/verification', async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const b = await prisma.business.findFirst({ where: { id, ownerId: req.user!.id }, select: {
    id: true, legalName: true, registrationNo: true, tin: true, kycStatus: true, isActive: true,
    kycSubmissions: { orderBy: { submittedAt: 'desc' }, take: 1, select: { id: true, status: true, submittedAt: true, reviewedAt: true, rejectionReason: true, documents: { select: { id: true, type: true } } } },
  } });
  if (!b) throw new AppError('BUSINESS_NOT_FOUND', 'Business not found', 404);
  const { kycSubmissions, ...business } = b;
  res.json({ ...business, submission: kycSubmissions[0] ?? null });
});

// Submit the existing registered identifier and its supporting document as one review case.
merchantRouter.post('/businesses/:id/verification', express.raw({ type: Object.keys(KYB_MIME), limit: KYB_MAX }), async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const type = z.enum(KYB_TYPES).parse(req.query.type);
  const mimeType = req.headers['content-type']?.split(';')[0] ?? '';
  const extension = KYB_MIME[mimeType];
  if (!extension || !Buffer.isBuffer(req.body) || !req.body.length || req.body.length > KYB_MAX) throw new AppError('INVALID_DOCUMENT', 'Upload a JPEG, PNG or PDF up to 4 MB', 400);
  const body: Buffer = req.body;
  const valid = mimeType === 'application/pdf' ? body.subarray(0, 5).toString() === '%PDF-' : mimeType === 'image/png' ? body.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10])) : body[0] === 255 && body[1] === 216 && body[2] === 255;
  if (!valid) throw new AppError('INVALID_DOCUMENT', 'File contents do not match the selected format', 400);
  const result = await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM businesses WHERE id = ${id}::uuid FOR UPDATE`;
    const b = await tx.business.findFirst({ where: { id, ownerId: req.user!.id } });
    if (!b) throw new AppError('BUSINESS_NOT_FOUND', 'Business not found', 404);
    if (b.kycStatus === 'APPROVED') throw new AppError('KYB_ALREADY_APPROVED', 'Business already verified', 409);
    if (b.kycStatus === 'PENDING' || await tx.kycSubmission.findFirst({ where: { businessId: id, status: 'PENDING' }, select: { id: true } })) throw new AppError('KYB_ALREADY_PENDING', 'Business verification is already under review', 409);
    const identifier = type === 'BUSINESS_REGISTRATION' ? b.registrationNo : b.tin;
    if (!identifier) throw new AppError('BUSINESS_IDENTIFIER_REQUIRED', 'Save the matching BRELA number or TIN first', 400);
    const submissionId = randomUUID();
    const storageKey = `businesses/${id}/kyb/${submissionId}/${type.toLowerCase()}-${randomUUID()}.${extension}`;
    await putObject(env.KYC_BUCKET, storageKey, body, mimeType);
    const submission = await tx.kycSubmission.create({ data: {
      id: submissionId, businessId: id, fullName: b.legalName, idType: type, idNumber: identifier,
      status: 'PENDING', stage: 'IN_REVIEW',
      declaredData: { legalName: b.legalName, tradingName: b.tradingName, merchantCode: b.merchantCode, registrationNo: b.registrationNo, tin: b.tin },
      documents: { create: { type, storageKey, mimeType, sizeBytes: body.length, sha256: createHash('sha256').update(body).digest('hex') } },
    }, select: { id: true, status: true } });
    await tx.business.update({ where: { id }, data: { kycStatus: 'PENDING' } });
    return submission;
  }, TX_OPTIONS);
  res.status(201).json(result);
});
