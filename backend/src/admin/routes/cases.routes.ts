import { Router } from 'express';
import { Prisma, SupportCaseCategory, SupportCasePriority, SupportCaseStatus } from '@prisma/client';
import { z } from 'zod';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { newTransactionReference } from '../../lib/reference';
import { audit } from '../audit';
import { requirePermission } from '../auth';
import { displayName, pageParams } from '../present';

export const casesRouter = Router();

const newCaseReference = () => newTransactionReference().replace('SPX-', 'CS-');

const caseInclude = {
  user: { select: { id: true, phoneNumber: true, email: true, profile: { select: { firstName: true, lastName: true } } } },
  transaction: { select: { id: true, reference: true, status: true, type: true } },
  createdBy: { select: { id: true, fullName: true } },
  assignedTo: { select: { id: true, fullName: true } },
} satisfies Prisma.SupportCaseInclude;

function presentCase(c: Prisma.SupportCaseGetPayload<{ include: typeof caseInclude }>) {
  return {
    id: c.id,
    reference: c.reference,
    subject: c.subject,
    category: c.category,
    priority: c.priority,
    status: c.status,
    customer: { id: c.user.id, name: displayName(c.user), phoneNumber: c.user.phoneNumber },
    transaction: c.transaction,
    createdBy: c.createdBy,
    assignedTo: c.assignedTo,
    createdAt: c.createdAt,
    updatedAt: c.updatedAt,
    resolvedAt: c.resolvedAt,
  };
}

/** Case queue. `mine=1` shows cases assigned to the signed-in agent; `open=1` hides resolved/closed. */
casesRouter.get('/cases', requirePermission('cases:view'), async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const status = z.nativeEnum(SupportCaseStatus).optional().parse(req.query.status || undefined);
  const where: Prisma.SupportCaseWhereInput = {
    ...(status ? { status } : {}),
    ...(req.query.open === '1' ? { status: { in: ['OPEN', 'IN_PROGRESS', 'ESCALATED'] } } : {}),
    ...(req.query.mine === '1' ? { assignedToId: req.admin!.id } : {}),
    ...(req.query.userId ? { userId: String(req.query.userId) } : {}),
  };
  const [total, items] = await Promise.all([
    prisma.supportCase.count({ where }),
    prisma.supportCase.findMany({ relationLoadStrategy: 'join',
      where,
      skip,
      take,
      orderBy: [{ priority: 'desc' }, { createdAt: 'desc' }],
      include: caseInclude,
    }),
  ]);
  res.json({ page, pageSize, total, items: items.map(presentCase) });
});

const createSchema = z.object({
  userId: z.string().uuid(),
  transactionReference: z.string().trim().optional(),
  category: z.nativeEnum(SupportCaseCategory),
  priority: z.nativeEnum(SupportCasePriority).default('NORMAL'),
  subject: z.string().trim().min(5).max(160),
  note: z.string().trim().min(1).max(4000),
});

casesRouter.post('/cases', requirePermission('cases:manage'), async (req, res) => {
  const input = createSchema.parse(req.body);
  const user = await prisma.user.findUnique({ relationLoadStrategy: 'join', where: { id: input.userId } });
  if (!user) throw new AppError('CUSTOMER_NOT_FOUND', 'Customer not found', 404);

  let transactionId: string | undefined;
  if (input.transactionReference) {
    const txn = await prisma.transaction.findUnique({ relationLoadStrategy: 'join', where: { reference: input.transactionReference.toUpperCase() } });
    if (!txn) throw new AppError('TRANSACTION_NOT_FOUND', `No transaction ${input.transactionReference}`, 404);
    transactionId = txn.id;
  }

  const created = await prisma.$transaction(async (tx) => {
    const c = await tx.supportCase.create({
      data: {
        reference: newCaseReference(),
        userId: user.id,
        transactionId,
        category: input.category,
        priority: input.priority,
        subject: input.subject,
        createdById: req.admin!.id,
        assignedToId: req.admin!.id,
        notes: { create: { authorId: req.admin!.id, body: input.note } },
      },
      include: caseInclude,
    });
    await audit({ actorId: req.admin!.id, action: 'CASE_OPENED', entityType: 'SupportCase', entityId: c.id, after: { reference: c.reference } }, tx);
    return c;
  }, TX_OPTIONS);
  res.status(201).json(presentCase(created));
});

casesRouter.get('/cases/:id', requirePermission('cases:view'), async (req, res) => {
  const c = await prisma.supportCase.findUnique({ relationLoadStrategy: 'join',
    where: { id: String(req.params.id) },
    include: {
      ...caseInclude,
      notes: { orderBy: { createdAt: 'asc' }, include: { author: { select: { fullName: true, role: true } } } },
      approvals: {
        orderBy: { createdAt: 'desc' },
        include: { requestedBy: { select: { fullName: true } }, decidedBy: { select: { fullName: true } } },
      },
    },
  });
  if (!c) throw new AppError('CASE_NOT_FOUND', 'Case not found', 404);
  res.json({
    ...presentCase(c),
    notes: c.notes.map((n) => ({ id: n.id, body: n.body, author: n.author.fullName, role: n.author.role, createdAt: n.createdAt })),
    approvals: c.approvals.map((a) => ({
      id: a.id,
      status: a.status,
      reason: a.reason,
      requestedBy: a.requestedBy.fullName,
      decidedBy: a.decidedBy?.fullName ?? null,
      decisionNote: a.decisionNote,
      createdAt: a.createdAt,
    })),
  });
});

casesRouter.post('/cases/:id/notes', requirePermission('cases:manage'), async (req, res) => {
  const { body } = z.object({ body: z.string().trim().min(1).max(4000) }).parse(req.body);
  const c = await prisma.supportCase.findUnique({ relationLoadStrategy: 'join', where: { id: String(req.params.id) } });
  if (!c) throw new AppError('CASE_NOT_FOUND', 'Case not found', 404);
  const note = await prisma.supportCaseNote.create({ data: { caseId: c.id, authorId: req.admin!.id, body } });
  await prisma.supportCase.update({ where: { id: c.id }, data: { updatedAt: new Date() } });
  res.status(201).json(note);
});

const updateSchema = z.object({
  status: z.nativeEnum(SupportCaseStatus).optional(),
  priority: z.nativeEnum(SupportCasePriority).optional(),
  assignedToId: z.string().uuid().nullable().optional(),
});

casesRouter.patch('/cases/:id', requirePermission('cases:manage'), async (req, res) => {
  const input = updateSchema.parse(req.body);
  const before = await prisma.supportCase.findUnique({ relationLoadStrategy: 'join', where: { id: String(req.params.id) } });
  if (!before) throw new AppError('CASE_NOT_FOUND', 'Case not found', 404);

  const resolving = input.status && ['RESOLVED', 'CLOSED'].includes(input.status);
  const updated = await prisma.$transaction(async (tx) => {
    const c = await tx.supportCase.update({
      where: { id: before.id },
      data: { ...input, resolvedAt: resolving ? new Date() : input.status ? null : undefined },
      include: caseInclude,
    });
    await audit(
      {
        actorId: req.admin!.id,
        action: 'CASE_UPDATED',
        entityType: 'SupportCase',
        entityId: c.id,
        before: { status: before.status, priority: before.priority, assignedToId: before.assignedToId },
        after: input,
      },
      tx,
    );
    return c;
  }, TX_OPTIONS);
  res.json(presentCase(updated));
});

/** Member-submitted reconciliation requests. Read-only financial context. */
casesRouter.get('/circle-settlement-escalations', requirePermission('cases:view'), async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const agreementId = z.string().uuid().optional().parse(req.query.agreementId);
  const where = agreementId ? { agreementId } : {};
  const [total, entries] = await Promise.all([
    prisma.circleSettlementEscalation.count({ where }),
    prisma.circleSettlementEscalation.findMany({
      where, skip, take, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      include: { agreement: { select: { id: true, goalId: true, status: true, currencyCode: true,
        goal: { select: { circleId: true, title: true } } } } },
    }),
  ]);
  const logs = await prisma.auditLog.findMany({
    where: { entityType: 'CircleSettlementEscalation', action: 'SETTLEMENT_ESCALATION_CASE_OPENED',
      entityId: { in: entries.map(e => e.id) } },
    select: { entityId: true, after: true },
  });
  const links = new Map(logs.map(l => [l.entityId, l.after]));
  res.json({ page, pageSize, total, items: entries.map(e => ({ ...e, supportCase: links.get(e.id) ?? null })) });
});

/** Convert a member request to a real case under the signed-in officer's authority.
 * Row lock + immutable audit link make repeated submissions safe. No ledger writes.
 */
casesRouter.post('/circle-settlement-escalations/:id/case', requirePermission('cases:manage'), async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const result = await prisma.$transaction(async tx => {
    await tx.$queryRawUnsafe('SELECT id FROM circle_settlement_escalations WHERE id = $1::uuid FOR UPDATE', id);
    const entry = await tx.circleSettlementEscalation.findUnique({ where: { id } });
    if (!entry) throw new AppError('ESCALATION_NOT_FOUND', 'Reconciliation request not found', 404);
    const linked = await tx.auditLog.findFirst({
      where: { entityType: 'CircleSettlementEscalation', entityId: id, action: 'SETTLEMENT_ESCALATION_CASE_OPENED' },
      orderBy: { id: 'desc' },
    });
    if (linked) {
      const data = linked.after as { caseId?: string } | null;
      if (!data?.caseId) throw new AppError('ESCALATION_REVIEW_REQUIRED', 'Existing case link requires review', 409);
      return tx.supportCase.findUniqueOrThrow({ where: { id: data.caseId }, include: caseInclude });
    }
    const c = await tx.supportCase.create({
      data: { reference: newCaseReference(), userId: entry.requestedById,
        category: 'PAYMENT_ISSUE', subject: 'Circle settlement reconciliation',
        createdById: req.admin!.id, assignedToId: req.admin!.id,
        notes: { create: { authorId: req.admin!.id,
          body: 'Member-submitted escalation ' + entry.id + '\nSettlement: ' + entry.agreementId + '\nMember report: ' + entry.reason } } },
      include: caseInclude,
    });
    await audit({ actorId: req.admin!.id, action: 'CASE_OPENED', entityType: 'SupportCase', entityId: c.id,
      after: { reference: c.reference } }, tx);
    await audit({ actorId: req.admin!.id, action: 'SETTLEMENT_ESCALATION_CASE_OPENED',
      entityType: 'CircleSettlementEscalation', entityId: id, after: { caseId: c.id, reference: c.reference } }, tx);
    return c;
  }, TX_OPTIONS);
  res.json(presentCase(result));
});

/** Read-only funded Circle exceptions. No member lists, goal titles or private dispute narratives. */
casesRouter.get('/circle-financial-exceptions', requirePermission('cases:view'), async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const where: Prisma.CircleGoalWhereInput = {
    funding: 'FUNDED',
    OR: [
      { disputes: { some: { status: 'OPEN' } } },
      { withdrawals: { some: { status: { in: ['PENDING_APPROVAL', 'APPROVED'] } } } },
      { settlements: { some: { status: { in: ['PROPOSED', 'AGREED'] } } } },
    ],
  };
  const result = await prisma.$transaction(async tx => {
    const total = await tx.circleGoal.count({ where });
    const goals = await tx.circleGoal.findMany({
      where, skip, take, orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      select: {
        id: true, circleId: true, status: true,
        wallet: { select: { balance: true, currencyCode: true } },
        withdrawals: { where: { status: { in: ['PENDING_APPROVAL', 'APPROVED'] } }, select: { amount: true } },
        disputes: { where: { status: 'OPEN' }, select: { id: true } },
        settlements: { where: { status: { in: ['PROPOSED', 'AGREED'] } }, select: { status: true } },
      },
    });
    return { page, pageSize, total, items: goals.map(g => ({
      id: g.id, circleId: g.circleId, status: g.status,
      currencyCode: g.wallet?.currencyCode ?? null,
      balanceMinor: g.wallet?.balance.toString() ?? null,
      withdrawalReservedMinor: g.withdrawals.reduce((sum, w) => sum + w.amount, 0n).toString(),
      pendingWithdrawals: g.withdrawals.length,
      openDisputes: g.disputes.length,
      activeSettlement: g.settlements[0]?.status ?? null,
    })) };
  }, { ...TX_OPTIONS, isolationLevel: Prisma.TransactionIsolationLevel.RepeatableRead });
  res.json(result);
});

/** Read-only PushBill financial investigation queue. */
casesRouter.get('/pushbill-reconciliation', requirePermission('cases:view'), async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const where: Prisma.PushBillSessionWhereInput = { state: { in: ['PAYMENT_UNKNOWN', 'REVIEW_REQUIRED'] } };
  const [total, entries] = await Promise.all([
    prisma.pushBillSession.count({ where }),
    prisma.pushBillSession.findMany({ where, skip, take, orderBy: [{ updatedAt: 'asc' }, { id: 'asc' }],
      select: { id: true, reference: true, state: true, mode: true, amount: true, currencyCode: true,
        updatedAt: true, createdAt: true,
        paymentTransaction: { select: { id: true, reference: true, status: true } },
      } }),
  ]);
  const logs = await prisma.auditLog.findMany({
    where: { entityType: 'PushBillSession', action: 'PUSHBILL_RECONCILIATION_CASE_OPENED',
      entityId: { in: entries.map(e => e.id) } }, select: { entityId: true, after: true },
  });
  const links = new Map(logs.map(l => [l.entityId, l.after]));
  res.json({ page, pageSize, total, items: entries.map(e => ({
    ...e, amount: e.amount.toString(), supportCase: links.get(e.id) ?? null,
  })) });
});

casesRouter.post('/pushbill-reconciliation/:id/case', requirePermission('cases:manage'), async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const result = await prisma.$transaction(async tx => {
    await tx.$queryRawUnsafe('SELECT id FROM pushbill_sessions WHERE id = $1::uuid FOR UPDATE', id);
    const session = await tx.pushBillSession.findUnique({ where: { id } });
    if (!session || !session.payerId) throw new AppError('PUSHBILL_NOT_FOUND', 'PushBill not found', 404);
    const linked = await tx.auditLog.findFirst({ where: {
      entityType: 'PushBillSession', entityId: id, action: 'PUSHBILL_RECONCILIATION_CASE_OPENED',
    }, orderBy: { id: 'desc' } });
    if (linked) {
      const data = linked.after as { caseId?: string } | null;
      if (!data?.caseId) throw new AppError('PUSHBILL_REVIEW_REQUIRED', 'Existing case link requires review', 409);
      return tx.supportCase.findUniqueOrThrow({ where: { id: data.caseId }, include: caseInclude });
    }
    if (!['PAYMENT_UNKNOWN', 'REVIEW_REQUIRED'].includes(session.state)) {
      throw new AppError('PUSHBILL_STATE_CHANGED', 'Request is no longer awaiting investigation', 409);
    }
    const c = await tx.supportCase.create({ data: {
      reference: newCaseReference(), userId: session.payerId,
      category: 'PAYMENT_ISSUE', subject: 'PushBill reconciliation ' + session.reference,
      createdById: req.admin!.id, assignedToId: req.admin!.id,
      notes: { create: { authorId: req.admin!.id, body:
        'Investigate PushBill ' + session.reference + ' (' + id + '). State: ' + session.state +
        '. Amount in minor units: ' + session.amount.toString() + ' ' + session.currencyCode +
        '. Verify transaction, ledger and applicable provider evidence. Do not retry or adjust funds from this case.' } },
    }, include: caseInclude });
    await audit({ actorId: req.admin!.id, action: 'CASE_OPENED', entityType: 'SupportCase', entityId: c.id,
      after: { reference: c.reference } }, tx);
    await audit({ actorId: req.admin!.id, action: 'PUSHBILL_RECONCILIATION_CASE_OPENED', entityType: 'PushBillSession',
      entityId: id, after: { caseId: c.id, reference: c.reference } }, tx);
    return c;
  }, TX_OPTIONS);
  res.json(presentCase(result));
});

/** Staff directory for case assignment. */
casesRouter.get('/staff', requirePermission('cases:view'), async (_req, res) => {
  const staff = await prisma.adminUser.findMany({
    where: { isActive: true },
    select: { id: true, fullName: true, role: true },
    orderBy: { fullName: 'asc' },
  });
  res.json(staff);
});
