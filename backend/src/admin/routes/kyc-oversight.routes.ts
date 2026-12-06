import { Router } from 'express';
import { ApprovalStatus } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { requirePermission } from '../auth';
import { displayName, pageParams } from '../present';
import { decideReactivation } from '../suspension';

/**
 * Oversight of automatic KYC: outcome reports, and the second-officer queue for lifting
 * suspensions. Mounted before the KYC review router so `/kyc/reports` is not read as an id.
 */
export const kycOversightRouter = Router();

const EAT = 'Africa/Dar_es_Salaam';

interface DayRow {
  day: string;
  auto_approved: number;
  referred: number;
  manual_approved: number;
  manual_rejected: number;
  revoked: number;
  suspended: number;
  reactivated: number;
}

/**
 * Daily counts (East Africa Time) over the last `days` days: automatic approvals, cases sent to a
 * person, officer decisions, suspensions and reactivations; plus where things stand right now.
 */
kycOversightRouter.get('/kyc/reports', requirePermission('kyc:review'), async (req, res) => {
  const days = z.coerce.number().int().min(7).max(180).default(30).parse(req.query.days || undefined);
  const rows = await prisma.$queryRaw<DayRow[]>`
    WITH days AS (
      SELECT generate_series((now() AT TIME ZONE ${EAT})::date - (${days}::int - 1), (now() AT TIME ZONE ${EAT})::date, '1 day')::date AS day
    ),
    audit AS (
      SELECT (created_at AT TIME ZONE 'UTC' AT TIME ZONE ${EAT})::date AS day, action
      FROM audit_logs
      WHERE created_at >= now() - make_interval(days => ${days}::int + 1)
        AND action IN ('KYC_AUTO_APPROVED', 'KYC_AUTO_REFERRED', 'KYC_APPROVED', 'KYC_REJECTED', 'KYC_APPROVAL_REVOKED', 'USER_SUSPENDED', 'USER_REACTIVATED')
    )
    SELECT to_char(d.day, 'YYYY-MM-DD') AS day,
      count(a.*) FILTER (WHERE a.action = 'KYC_AUTO_APPROVED')::int AS auto_approved,
      count(a.*) FILTER (WHERE a.action = 'KYC_AUTO_REFERRED')::int AS referred,
      count(a.*) FILTER (WHERE a.action = 'KYC_APPROVED')::int AS manual_approved,
      count(a.*) FILTER (WHERE a.action = 'KYC_REJECTED')::int AS manual_rejected,
      count(a.*) FILTER (WHERE a.action = 'KYC_APPROVAL_REVOKED')::int AS revoked,
      count(a.*) FILTER (WHERE a.action = 'USER_SUSPENDED')::int AS suspended,
      count(a.*) FILTER (WHERE a.action = 'USER_REACTIVATED')::int AS reactivated
    FROM days d LEFT JOIN audit a ON a.day = d.day
    GROUP BY d.day ORDER BY d.day`;

  const series = rows.map((r) => ({
    day: r.day,
    autoApproved: r.auto_approved,
    referred: r.referred,
    manualApproved: r.manual_approved,
    manualRejected: r.manual_rejected,
    revoked: r.revoked,
    suspended: r.suspended,
    reactivated: r.reactivated,
  }));
  const sum = (k: keyof (typeof series)[number]) => series.reduce((n, d) => n + (d[k] as number), 0);
  const totals = {
    autoApproved: sum('autoApproved'),
    referred: sum('referred'),
    manualApproved: sum('manualApproved'),
    manualRejected: sum('manualRejected'),
    revoked: sum('revoked'),
    suspended: sum('suspended'),
    reactivated: sum('reactivated'),
  };
  const decidedAutomatically = totals.autoApproved + totals.referred;

  const [pendingReview, suspendedNow, pendingReactivations] = await Promise.all([
    prisma.kycSubmission.count({ where: { status: 'PENDING', stage: { in: ['IN_REVIEW', 'DETAILS'] } } }),
    prisma.user.count({ where: { status: 'SUSPENDED' } }),
    prisma.approvalRequest.count({ where: { type: 'USER_REACTIVATION', status: 'PENDING' } }),
  ]);

  res.json({
    days,
    timezone: EAT,
    series,
    totals,
    // Share of completed automatic checks the engine approved on its own.
    autoApprovalRate: decidedAutomatically ? totals.autoApproved / decidedAutomatically : null,
    now: { pendingReview, suspendedUsers: suspendedNow, pendingReactivations },
  });
});

/** Second-officer queue: requests to lift a suspension. */
kycOversightRouter.get('/reactivations', requirePermission('customers:status'), async (req, res) => {
  const { skip, take, page, pageSize } = pageParams(req.query);
  const status = z.nativeEnum(ApprovalStatus).default('PENDING').parse(req.query.status || undefined);
  const where = { type: 'USER_REACTIVATION' as const, status };
  const [total, items] = await Promise.all([
    prisma.approvalRequest.count({ where }),
    prisma.approvalRequest.findMany({
      where,
      skip,
      take,
      orderBy: { createdAt: status === 'PENDING' ? 'asc' : 'desc' },
      include: {
        user: { select: { id: true, phoneNumber: true, email: true, status: true, suspendedAt: true, profile: { select: { firstName: true, lastName: true } } } },
        requestedBy: { select: { id: true, fullName: true } },
        decidedBy: { select: { id: true, fullName: true } },
      },
    }),
  ]);
  res.json({
    page,
    pageSize,
    total,
    items: items.map((a) => ({
      id: a.id,
      status: a.status,
      reason: a.reason,
      customer: a.user ? { id: a.user.id, name: displayName(a.user), phoneNumber: a.user.phoneNumber, status: a.user.status, suspendedAt: a.user.suspendedAt } : null,
      requestedBy: a.requestedBy,
      decidedBy: a.decidedBy,
      decisionNote: a.decisionNote,
      createdAt: a.createdAt,
      decidedAt: a.decidedAt,
      // The UI disables Approve for the officer who asked; the server enforces it regardless.
      mine: a.requestedById === req.admin!.id,
    })),
  });
});

const noteBody = z.object({ note: z.string().trim().min(5).max(1000) });

kycOversightRouter.post('/reactivations/:id/approve', requirePermission('customers:status'), async (req, res) => {
  const { note } = noteBody.parse(req.body);
  res.json(await decideReactivation(String(req.params.id), req.admin!.id, 'APPROVED', note, req.ip));
});

kycOversightRouter.post('/reactivations/:id/reject', requirePermission('customers:status'), async (req, res) => {
  const { note } = noteBody.parse(req.body);
  res.json(await decideReactivation(String(req.params.id), req.admin!.id, 'REJECTED', note, req.ip));
});
