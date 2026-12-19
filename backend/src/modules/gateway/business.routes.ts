import { Request, Router } from 'express';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { businessDayLabel, businessDayRange } from '../../lib/business-day';
import { fromMinorUnits, toMinorUnits } from '../../lib/money';
import { requireAuth } from '../../middleware/auth';
import { maskPhone, minorUnitsOf } from '../../services/receipt.service';
import { PaymentSource, paymentSourceForRecord, paymentSourceTransactionInclude } from '../../services/payment-source.service';
import { getOrCreateBusinessWallet } from '../../services/wallet.service';
import { loadPaymentSourcePostingExport, loadPaymentSourceReport } from './payment-source-report.service';
import { listWorkspaces, PERMISSIONS, requireBusinessRole } from './merchant-access';
import { issueTerminalPairing, revokeTerminalPairing } from '../pos/pos.service';
import {
  addTeamMember,
  API_SCOPES,
  cancelIntent,
  checkoutUrl,
  createApiKey,
  createDevice,
  createIntent,
  createOutlet,
  createPaymentLink,
  createPosCharge,
  loadBusinessActivity,
  loadBusinessReconciliation,
  createWebhookEndpoint,
  presentIntent,
  refreshIntent,
  removeTeamMember,
  setDeviceStatus,
  WEBHOOK_EVENTS,
} from './gateway.service';

/**
 * Business workspace (MVP V2.0): /v1/business
 *
 * Team roles, outlets, POS devices, payment requests, payment links, sandbox API keys,
 * webhooks and reports. Every route resolves the caller's role in :businessId on the server
 * (tenant isolation); cashiers only see and charge at their own outlet.
 */
export const businessRouter = Router();
businessRouter.use(requireAuth);

const CURRENCY = 'TZS';
const money = z.string().trim().min(1).max(20);
const phone = z.string().regex(/^\+255[67]\d{8}$/, 'Use the format +2557XXXXXXXX');
const bid = (req: Request) => z.string().uuid().parse(req.params.businessId);

async function minor(amount: string): Promise<bigint> {
  const value = toMinorUnits(amount, await minorUnitsOf(CURRENCY));
  if (value <= 0n) throw new AppError('INVALID_AMOUNT', 'Enter a valid amount greater than zero', 400);
  return value;
}

businessRouter.get('/workspaces', async (req, res) => {
  res.json({ items: await listWorkspaces(req.user!.id) });
});

businessRouter.get('/:businessId/me', async (req, res) => {
  const access = await requireBusinessRole(req.user!.id, bid(req), ['OWNER', 'FINANCE', 'CASHIER', 'DEVELOPER']);
  res.json({
    business: { id: access.business.id, tradingName: access.business.tradingName, merchantCode: access.business.merchantCode, isActive: access.business.isActive, kycStatus: access.business.kycStatus },
    role: access.role,
    outletId: access.outletId,
    permissions: Object.fromEntries(Object.entries(PERMISSIONS).map(([k, roles]) => [k, (roles as readonly string[]).includes(access.role)])),
  });
});

// ─────────────── team ───────────────

businessRouter.get('/:businessId/team', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageBusiness);
  const members = await prisma.merchantMember.findMany({
    where: { businessId: bid(req), isActive: true },
    include: { user: { include: { profile: true } }, outlet: true },
    orderBy: { createdAt: 'asc' },
  });
  res.json({
    items: members.map((m) => ({
      userId: m.userId,
      name: m.user.profile ? `${m.user.profile.firstName} ${m.user.profile.lastName}` : null,
      phone: maskPhone(m.user.phoneNumber),
      role: m.role,
      outlet: m.outlet ? { id: m.outlet.id, name: m.outlet.name } : null,
    })),
  });
});

businessRouter.post('/:businessId/team', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageBusiness);
  const input = z
    .object({ phoneNumber: phone, role: z.enum(['FINANCE', 'CASHIER', 'DEVELOPER']), outletId: z.string().uuid().optional() })
    .parse(req.body);
  const m = await addTeamMember(bid(req), req.user!.id, input);
  res.status(201).json({ userId: m.userId, role: m.role, outletId: m.outletId });
});

businessRouter.delete('/:businessId/team/:userId', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageBusiness);
  await removeTeamMember(bid(req), req.user!.id, z.string().uuid().parse(req.params.userId));
  res.status(204).end();
});

// ─────────────── outlets & POS devices ───────────────

businessRouter.get('/:businessId/outlets', async (req, res) => {
  const access = await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  const outlets = await prisma.outlet.findMany({
    where: { businessId: bid(req), ...(access.role === 'CASHIER' ? { id: access.outletId ?? '' } : {}) },
    include: { devices: { include: { terminalCredential: { select: { pairedAt: true, cashierUserId: true } } } } },
    orderBy: { createdAt: 'asc' },
  });
  const cashierIds = [...new Set(outlets.flatMap(o => o.devices.map(d => d.terminalCredential?.cashierUserId).filter((id): id is string => Boolean(id))))];
  const cashiers = await prisma.user.findMany({ where: { id: { in: cashierIds } }, select: { id: true, profile: { select: { firstName: true, lastName: true } } } });
  const names = new Map(cashiers.map(c => [c.id, c.profile ? `${c.profile.firstName} ${c.profile.lastName}` : 'Assigned cashier']));
  res.json({ items: outlets.map(o => ({ ...o, devices: o.devices.map(({ terminalCredential, ...d }) => ({ ...d, pairedAt: terminalCredential?.pairedAt ?? null, cashierName: terminalCredential?.cashierUserId ? names.get(terminalCredential.cashierUserId) ?? null : null })) })) });
});

businessRouter.post('/:businessId/outlets', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageBusiness);
  const input = z
    .object({ name: z.string().trim().min(2).max(80), region: z.string().trim().max(60).optional(), address: z.string().trim().max(160).optional() })
    .parse(req.body);
  res.status(201).json(await createOutlet(bid(req), input));
});

businessRouter.post('/:businessId/devices', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageBusiness);
  const input = z
    .object({ outletId: z.string().uuid(), kind: z.enum(['TERMINAL', 'SMARTPHONE', 'PRINTED_QR']), label: z.string().trim().min(2).max(60) })
    .parse(req.body);
  res.status(201).json(await createDevice(bid(req), input));
});

businessRouter.post('/:businessId/devices/:deviceId/status', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageBusiness);
  const { status } = z.object({ status: z.enum(['ACTIVE', 'SUSPENDED', 'RETIRED']) }).parse(req.body);
  res.json(await setDeviceStatus(bid(req), z.string().uuid().parse(req.params.deviceId), status));
});

businessRouter.post('/:businessId/devices/:deviceId/pairing', async (req, res) => {
  const input = z.object({ cashierUserId: z.string().uuid().optional() }).strict().parse(req.body ?? {});
  res.set('Cache-Control', 'no-store');
  res.status(201).json(await issueTerminalPairing(bid(req), z.string().uuid().parse(req.params.deviceId), req.user!.id, input.cashierUserId));
});

businessRouter.delete('/:businessId/devices/:deviceId/pairing', async (req, res) => {
  await revokeTerminalPairing(bid(req), z.string().uuid().parse(req.params.deviceId), req.user!.id);
  res.status(204).end();
});

/** Ring up a sale on a terminal / smartphone POS: returns the checkout link and a TANQR. */
businessRouter.post('/:businessId/pos/charges', async (req, res) => {
  const access = await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  if (access.role === 'CASHIER' && !access.outletId) throw new AppError('OUTLET_ASSIGNMENT_REQUIRED', 'Your cashier account must be assigned to an outlet before accepting POS payments.', 403);
  const input = z.object({ deviceId: z.string().uuid(), amount: money, description: z.string().trim().max(140).optional() }).parse(req.body);
  if (access.role === 'CASHIER') {
    const device = await prisma.posDevice.findUnique({ where: { id: input.deviceId } });
    if (!device || device.outletId !== access.outletId) throw new AppError('DEVICE_NOT_FOUND', 'Device not found', 404);
  }
  const { intent, qrPayload } = await createPosCharge(bid(req), input.deviceId, await minor(input.amount), req.user!.id, input.description);
  res.status(201).json({ ...(await presentIntent(intent)), qrPayload });
});

// ─────────────── payment intents (dashboard requests) ───────────────

businessRouter.get('/:businessId/activity', async (req, res) => {
  const access = await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  const query = z.object({
    day: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
    status: z.enum(['CREATED', 'PENDING', 'SUCCEEDED', 'FAILED', 'EXPIRED', 'CANCELLED']).optional(),
    channel: z.enum(['API', 'DASHBOARD', 'PAYMENT_LINK', 'POS', 'DINER']).optional(),
    limit: z.coerce.number().int().min(1).max(100).default(50),
  }).parse(req.query);
  const range = businessDayRange(query.day ?? businessDayLabel(new Date()));
  if (!range) throw new AppError('INVALID_ACTIVITY_DAY', 'Enter a valid calendar day in YYYY-MM-DD format', 400);
  const { dayStart, dayEnd } = range;
  res.json(await loadBusinessActivity({
    businessId: bid(req),
    role: access.role,
    outletId: access.outletId,
    dayStart,
    dayEnd,
    status: query.status,
    channel: query.channel,
    limit: query.limit,
  }));
});

businessRouter.get('/:businessId/payment-intents', async (req, res) => {
  const access = await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  const { status, limit } = z
    .object({ status: z.enum(['CREATED', 'PENDING', 'SUCCEEDED', 'FAILED', 'EXPIRED', 'CANCELLED']).optional(), limit: z.coerce.number().int().min(1).max(100).default(50) })
    .parse(req.query);
  if (access.role === 'CASHIER' && !access.outletId) { res.json({ items: [] }); return; }
  const intents = await prisma.paymentIntent.findMany({
    where: { businessId: bid(req), ...(status ? { status } : {}), ...(access.role === 'CASHIER' ? { outletId: access.outletId! } : {}) },
    orderBy: { createdAt: 'desc' },
    take: limit,
  });
  res.json({ items: await Promise.all(intents.map(async (i) => presentIntent(await refreshIntent(i)))) });
});

businessRouter.post('/:businessId/payment-intents', async (req, res) => {
  const access = await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  if (access.role === 'CASHIER' && !access.outletId) throw new AppError('OUTLET_ASSIGNMENT_REQUIRED', 'Your cashier account must be assigned to an outlet before creating payment requests.', 403);
  const input = z
    .object({
      amount: money,
      description: z.string().trim().max(140).optional(),
      merchantReference: z.string().trim().max(64).optional(),
      outletId: z.string().uuid().optional(),
      expiresInMinutes: z.number().int().min(1).max(10080).optional(),
    })
    .parse(req.body);
  const outletId = access.role === 'CASHIER' ? access.outletId ?? undefined : input.outletId;
  const intent = await createIntent({
    businessId: bid(req),
    amount: await minor(input.amount),
    description: input.description,
    merchantReference: input.merchantReference,
    outletId,
    channel: 'DASHBOARD',
    createdByUserId: req.user!.id,
    expiresInMinutes: input.expiresInMinutes,
    idempotencyKey: req.header('idempotency-key') ?? undefined,
  });
  res.status(201).json(await presentIntent(intent));
});

async function ownIntent(req: Request) {
  const access = await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  const intent = await prisma.paymentIntent.findUnique({ where: { id: z.string().uuid().parse(req.params.intentId) } });
  if (!intent || intent.businessId !== bid(req) || (access.role === 'CASHIER' && (!access.outletId || intent.outletId !== access.outletId))) {
    throw new AppError('INTENT_NOT_FOUND', 'Payment request not found', 404);
  }
  return intent;
}

businessRouter.get('/:businessId/payment-intents/:intentId', async (req, res) => {
  const intent = await refreshIntent(await ownIntent(req));
  const attempts = await prisma.paymentAttempt.findMany({ where: { intentId: intent.id }, orderBy: { createdAt: 'asc' } });
  res.json({
    ...(await presentIntent(intent)),
    attempts: attempts.map((a) => ({ method: a.method, status: a.status, payerPhone: maskPhone(a.payerPhone), failureReason: a.failureReason, createdAt: a.createdAt })),
  });
});

businessRouter.post('/:businessId/payment-intents/:intentId/cancel', async (req, res) => {
  const intent = await ownIntent(req);
  res.json(await presentIntent(await cancelIntent(intent.id)));
});

// ─────────────── payment links ───────────────

businessRouter.get('/:businessId/payment-links', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.acceptPayments);
  const links = await prisma.paymentLink.findMany({ where: { businessId: bid(req) }, orderBy: { createdAt: 'desc' }, take: 100 });
  const units = await minorUnitsOf(CURRENCY);
  res.json({
    items: links.map((l) => ({
      id: l.id,
      title: l.title,
      amount: l.amount === null ? null : fromMinorUnits(l.amount, units),
      singleUse: l.singleUse,
      isActive: l.isActive,
      expiresAt: l.expiresAt,
      url: checkoutUrl(`l/${l.token}`),
      createdAt: l.createdAt,
    })),
  });
});

businessRouter.post('/:businessId/payment-links', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), ['OWNER', 'FINANCE']);
  const input = z
    .object({
      title: z.string().trim().min(2).max(120),
      amount: money.optional(),
      singleUse: z.boolean().optional(),
      expiresAt: z.coerce.date().optional(),
    })
    .parse(req.body);
  const link = await createPaymentLink({
    businessId: bid(req),
    title: input.title,
    amount: input.amount ? await minor(input.amount) : undefined,
    singleUse: input.singleUse,
    expiresAt: input.expiresAt,
    createdByUserId: req.user!.id,
  });
  res.status(201).json({ id: link.id, title: link.title, url: checkoutUrl(`l/${link.token}`), singleUse: link.singleUse, expiresAt: link.expiresAt });
});

businessRouter.post('/:businessId/payment-links/:linkId/deactivate', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), ['OWNER', 'FINANCE']);
  const { count } = await prisma.paymentLink.updateMany({ where: { id: String(req.params.linkId), businessId: bid(req) }, data: { isActive: false } });
  if (count !== 1) throw new AppError('PAYMENT_LINK_NOT_FOUND', 'Payment link not found', 404);
  res.json({ isActive: false });
});

// ─────────────── developer: API keys & webhooks (sandbox) ───────────────

businessRouter.get('/:businessId/api-keys', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const keys = await prisma.merchantApiKey.findMany({ where: { businessId: bid(req) }, orderBy: { createdAt: 'desc' } });
  res.json({
    items: keys.map((k) => ({ id: k.id, name: k.name, prefix: k.prefix, scopes: k.scopes, environment: k.environment, lastUsedAt: k.lastUsedAt, revokedAt: k.revokedAt, createdAt: k.createdAt })),
    availableScopes: API_SCOPES,
  });
});

businessRouter.post('/:businessId/api-keys', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const input = z.object({ name: z.string().trim().min(2).max(60), scopes: z.array(z.string()).min(1).max(10) }).parse(req.body);
  const { key, fullKey } = await createApiKey(bid(req), input.name, input.scopes, req.user!.id);
  // The full key is shown exactly once.
  res.status(201).json({ id: key.id, name: key.name, prefix: key.prefix, scopes: key.scopes, environment: key.environment, key: fullKey });
});

businessRouter.post('/:businessId/api-keys/:keyId/revoke', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const { count } = await prisma.merchantApiKey.updateMany({ where: { id: String(req.params.keyId), businessId: bid(req), revokedAt: null }, data: { revokedAt: new Date() } });
  if (count !== 1) throw new AppError('API_KEY_NOT_FOUND', 'API key not found', 404);
  res.json({ revoked: true });
});

businessRouter.get('/:businessId/webhooks', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const endpoints = await prisma.webhookEndpoint.findMany({ where: { businessId: bid(req) }, orderBy: { createdAt: 'desc' } });
  res.json({ items: endpoints.map((e) => ({ id: e.id, url: e.url, events: e.events, isActive: e.isActive, createdAt: e.createdAt })), availableEvents: WEBHOOK_EVENTS });
});

businessRouter.post('/:businessId/webhooks', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const input = z.object({ url: z.string().trim().max(500), events: z.array(z.string()).min(1).max(10) }).parse(req.body);
  const { endpoint, secret } = await createWebhookEndpoint(bid(req), input.url, input.events);
  // The signing secret is shown exactly once.
  res.status(201).json({ id: endpoint.id, url: endpoint.url, events: endpoint.events, secret });
});

businessRouter.post('/:businessId/webhooks/:endpointId/disable', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const { count } = await prisma.webhookEndpoint.updateMany({ where: { id: String(req.params.endpointId), businessId: bid(req) }, data: { isActive: false } });
  if (count !== 1) throw new AppError('WEBHOOK_NOT_FOUND', 'Webhook endpoint not found', 404);
  res.json({ isActive: false });
});

businessRouter.get('/:businessId/webhooks/:endpointId/deliveries', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.manageIntegrations);
  const endpoint = await prisma.webhookEndpoint.findUnique({ where: { id: String(req.params.endpointId) } });
  if (!endpoint || endpoint.businessId !== bid(req)) throw new AppError('WEBHOOK_NOT_FOUND', 'Webhook endpoint not found', 404);
  const deliveries = await prisma.webhookDelivery.findMany({ where: { endpointId: endpoint.id }, orderBy: { createdAt: 'desc' }, take: 50 });
  res.json({
    items: deliveries.map((d) => ({ eventId: d.eventId, eventType: d.eventType, status: d.status, attempts: d.attempts, lastStatusCode: d.lastStatusCode, lastError: d.lastError, nextAttemptAt: d.nextAttemptAt, deliveredAt: d.deliveredAt })),
  });
});

// ─────────────── reports ───────────────

const range = z.object({ from: z.coerce.date().optional(), to: z.coerce.date().optional() });

const csvCell = (v: unknown) => {
  const s = v === null || v === undefined ? '' : String(v);
  // Quote everything and neutralise spreadsheet formulas (CSV injection).
  return `"${(/^[=+\-@]/.test(s) ? `'${s}` : s).replace(/"/g, '""')}"`;
};
// Server-produced signed decimal amounts must remain numeric in spreadsheets. Applying
// text formula neutralisation to a negative refund would make SUM silently ignore it.
const csvAmount = (value: unknown) => {
  const amount = String(value);
  if (!/^-?\d+(?:\.\d+)?$/.test(amount)) throw new Error('Invalid server-produced CSV amount');
  return `"${amount}"`;
};

const transactionCsvHeader = ['created_at_utc', 'reference', 'type', 'status', 'direction', 'amount', 'fee', 'currency', 'description', 'provider_reference'];
const sourceCsvHeader = ['payment_method', 'brand_code', 'brand_name', 'channel', 'entry_method', 'execution', 'processor'];
const sourceCsvCells = (source: PaymentSource) => [source.method, source.brandCode, source.brandName, source.channel, source.entryMethod, source.execution, source.processor];

/** Provider breakdown of actual collection postings; never an external bank settlement. */
businessRouter.get('/:businessId/reports/payment-sources', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.viewFinance);
  const query = z.object({ from: z.string().optional(), to: z.string().optional() }).parse(req.query);
  res.set('Cache-Control', 'private, no-store');
  res.json(await loadPaymentSourceReport({ businessId: bid(req), ...query }));
});

/** Transactions CSV (brief §1 Merchant operations). Finance and owners only. */
businessRouter.get('/:businessId/reports/reconciliation', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.viewFinance);
  const query = z.object({ day: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional() }).parse(req.query);
  const range = businessDayRange(query.day ?? businessDayLabel(new Date()));
  if (!range) throw new AppError('INVALID_RECONCILIATION_DAY', 'Enter a valid calendar day in YYYY-MM-DD format', 400);
  const { dayStart, dayEnd } = range;
  res.json(await loadBusinessReconciliation({ businessId: bid(req), dayStart, dayEnd }));
});
businessRouter.get('/:businessId/reports/transactions.csv', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.viewFinance);
  const { basis } = z.object({ basis: z.enum(['created', 'posted']).default('created') }).parse(req.query);
  res.set('Cache-Control', 'private, no-store');
  if (basis === 'posted') {
    const query = z.object({ from: z.string().optional(), to: z.string().optional() }).parse(req.query);
    const rows = await loadPaymentSourcePostingExport({ businessId: bid(req), ...query });
    const header = [...transactionCsvHeader, 'posted_at_utc', 'wallet_posting_amount', ...sourceCsvHeader];
    const lines = rows.map(row => [
      row.createdAt.toISOString(), row.reference, row.type, row.status, row.direction, row.amount,
      row.fee, row.currency, row.description, row.providerReference,
      row.postedAt.toISOString(), row.walletPostingAmount, ...sourceCsvCells(row.paymentSource),
    ].map((value, index) => [5, 6, 11].includes(index) ? csvAmount(value) : csvCell(value)).join(','));
    res.setHeader('content-type', 'text/csv; charset=utf-8');
    res.setHeader('content-disposition', `attachment; filename="surepesa-collection-postings-${bid(req).slice(0, 8)}.csv"`);
    res.send([header.join(','), ...lines].join('\r\n'));
    return;
  }
  const { from, to } = range.parse(req.query);
  const wallet = await getOrCreateBusinessWallet(prisma, bid(req), CURRENCY);
  const rows = await prisma.transaction.findMany({
    where: {
      OR: [{ destinationWalletId: wallet.id }, { sourceWalletId: wallet.id }],
      createdAt: { gte: from ?? new Date(Date.now() - 30 * 86_400_000), lte: to ?? new Date() },
    },
    orderBy: { createdAt: 'asc' },
    take: 10_000,
    include: {
      ...paymentSourceTransactionInclude,
      paymentMethod: { select: { type: true, provider: true } },
      sourceWallet: { select: { userId: true, card: { select: { brand: true } } } },
    },
  });
  const units = await minorUnitsOf(CURRENCY);
  const header = [...transactionCsvHeader, ...sourceCsvHeader];
  const lines = rows.map((t) =>
    [
      t.createdAt.toISOString(),
      t.reference,
      t.type,
      t.status,
      t.destinationWalletId === wallet.id ? 'IN' : 'OUT',
      fromMinorUnits(t.amount, units),
      fromMinorUnits(t.fee, units),
      t.currencyCode,
      t.description,
      t.providerReference,
      ...sourceCsvCells(paymentSourceForRecord(t)),
    ]
      .map((value, index) => [5, 6].includes(index) ? csvAmount(value) : csvCell(value))
      .join(','),
  );
  res.setHeader('content-type', 'text/csv; charset=utf-8');
  res.setHeader('content-disposition', `attachment; filename="surepesa-transactions-${bid(req).slice(0, 8)}.csv"`);
  res.send([header.join(','), ...lines].join('\r\n'));
});

/** Daily settlement view: gross sales, refunds and net in the merchant's wallet (Dar es Salaam days). */
businessRouter.get('/:businessId/reports/settlements', async (req, res) => {
  await requireBusinessRole(req.user!.id, bid(req), PERMISSIONS.viewFinance);
  const wallet = await getOrCreateBusinessWallet(prisma, bid(req), CURRENCY);
  const rows = await prisma.$queryRaw<{ day: string; gross: bigint; refunds: bigint; count: number }[]>`
    SELECT to_char(date_trunc('day', created_at AT TIME ZONE 'Africa/Dar_es_Salaam'), 'YYYY-MM-DD') AS day,
           COALESCE(SUM(CASE WHEN destination_wallet_id = ${wallet.id}::uuid AND type IN ('MERCHANT_PAYMENT', 'MERCHANT_COLLECTION') THEN amount ELSE 0 END), 0)::bigint AS gross,
           COALESCE(SUM(CASE WHEN source_wallet_id = ${wallet.id}::uuid AND type = 'REFUND' THEN amount ELSE 0 END), 0)::bigint AS refunds,
           count(*)::int AS count
    FROM transactions
    WHERE (destination_wallet_id = ${wallet.id}::uuid OR source_wallet_id = ${wallet.id}::uuid)
      AND status IN ('SUCCESS', 'REVERSED') AND created_at >= now() - interval '30 days'
    GROUP BY 1 ORDER BY 1 DESC`;
  const units = await minorUnitsOf(CURRENCY);
  res.json({
    walletBalance: fromMinorUnits(wallet.balance, units),
    // Sandbox: there is no bank settlement yet; this shows what would be settled per day.
    settlementMode: 'SIMULATED',
    days: rows.map((r) => ({
      day: r.day,
      gross: fromMinorUnits(r.gross, units),
      refunds: fromMinorUnits(r.refunds, units),
      net: fromMinorUnits(r.gross - r.refunds, units),
      transactions: r.count,
    })),
  });
});
