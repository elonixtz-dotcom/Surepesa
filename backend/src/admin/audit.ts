import { ActorType, Prisma } from '@prisma/client';
import { prisma } from '../lib/prisma';

type Db = Prisma.TransactionClient | typeof prisma;

interface AuditInput {
  /** ADMIN by default; SYSTEM for decisions the platform takes on its own (e.g. automatic KYC). */
  actorType?: ActorType;
  actorId?: string;
  action: string;
  entityType: string;
  entityId?: string;
  before?: Prisma.InputJsonValue;
  after?: Prisma.InputJsonValue;
  ipAddress?: string;
}

/** Appends a back-office or automated action to the audit trail (SOP §13.47, §18.1). */
export function audit({ actorType = 'ADMIN', ...input }: AuditInput, db: Db = prisma) {
  if (actorType === 'ADMIN' && !input.actorId) throw new Error('An admin audit entry needs the admin id');
  return db.auditLog.create({ data: { actorType, ...input } });
}
