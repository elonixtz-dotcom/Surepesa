import { KycCheckStatus, KycTier } from '@prisma/client';

/**
 * Pure KYC rules (unit-tested). Thresholds live here, not in provider adapters, so a vendor
 * swap can never quietly loosen them.
 */

/** A Tanzanian NIN is 20 digits, often written YYYYMMDD-XXXXX-XXXXX-XX. */
export function normaliseNin(raw: string): string | null {
  const digits = raw.replace(/[\s-]/g, '');
  return /^\d{20}$/.test(digits) ? digits : null;
}

/** The date of birth encoded in a NIN's first eight digits, or null if it is not a real date. */
export function ninDateOfBirth(nin: string): string | null {
  const y = Number(nin.slice(0, 4));
  const m = Number(nin.slice(4, 6));
  const d = Number(nin.slice(6, 8));
  const date = new Date(Date.UTC(y, m - 1, d));
  if (y < 1900 || date.getUTCFullYear() !== y || date.getUTCMonth() !== m - 1 || date.getUTCDate() !== d) return null;
  return `${nin.slice(0, 4)}-${nin.slice(4, 6)}-${nin.slice(6, 8)}`;
}

export function ageOn(dateOfBirth: string, now: Date): number {
  const [y, m, d] = dateOfBirth.split('-').map(Number) as [number, number, number];
  let age = now.getUTCFullYear() - y;
  if (now.getUTCMonth() + 1 < m || (now.getUTCMonth() + 1 === m && now.getUTCDate() < d)) age--;
  return age;
}

export const MINIMUM_AGE = 18;

/** Upper-case, accents removed, letters and single spaces only. */
export function normaliseName(raw: string | null | undefined): string {
  return (raw ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toUpperCase()
    .replace(/[^A-Z ]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export interface NameParts {
  firstName: string;
  middleName?: string | null;
  lastName: string;
}

/**
 * Declared name vs registry name. First and last name must match exactly (after normalising);
 * a differing middle name is sent to a person, a missing one is fine.
 */
export function compareNames(declared: NameParts, registry: NameParts): { status: KycCheckStatus; score: number; reasonCode?: string } {
  const f = normaliseName(declared.firstName) === normaliseName(registry.firstName);
  const l = normaliseName(declared.lastName) === normaliseName(registry.lastName);
  if (!f || !l) return { status: 'FAILED', score: f || l ? 40 : 0, reasonCode: 'NAME_MISMATCH' };
  const dm = normaliseName(declared.middleName);
  const rm = normaliseName(registry.middleName);
  if (dm && rm && dm !== rm) return { status: 'REVIEW', score: 80, reasonCode: 'MIDDLE_NAME_DIFFERS' };
  return { status: 'PASSED', score: 100 };
}

export const LIVENESS_PASS = 80;
export const LIVENESS_REVIEW = 50;
export const FACE_MATCH_PASS = 85;
export const FACE_MATCH_REVIEW = 65;

export function livenessDecision(score: number): KycCheckStatus {
  return score >= LIVENESS_PASS ? 'PASSED' : score >= LIVENESS_REVIEW ? 'REVIEW' : 'FAILED';
}

export function faceMatchDecision(score: number): KycCheckStatus {
  return score >= FACE_MATCH_PASS ? 'PASSED' : score >= FACE_MATCH_REVIEW ? 'REVIEW' : 'FAILED';
}

/** A customer may retry a failed selfie this many times before a person takes over. */
export const MAX_SELFIE_ATTEMPTS = 3;
/** NIDA lookups per customer per 24 hours (stops NIN enumeration). */
export const MAX_NIDA_LOOKUPS_PER_DAY = 3;
export const LIVENESS_SESSION_SECONDS = 300;

/**
 * Outcome once every check has run: all passed → automatic approval at TIER_2; any FAILED
 * identity check → rejected; anything else (REVIEW, ERROR, duplicate identity) → a person.
 */
export function overallDecision(statuses: KycCheckStatus[]): 'APPROVE' | 'REJECT' | 'REVIEW' {
  if (statuses.length && statuses.every((s) => s === 'PASSED')) return 'APPROVE';
  if (statuses.includes('FAILED')) return 'REJECT';
  return 'REVIEW';
}

// ─────────────────────── limits ───────────────────────

const TZS = (major: number) => BigInt(major) * 100n;

/**
 * Sandbox limits per tier, in TZS minor units. Placeholders until Compliance sets the
 * production values against the BoT e-money regulations.
 */
export const TIER_LIMITS: Record<KycTier, { perTransaction: bigint; daily: bigint }> = {
  TIER_0: { perTransaction: 0n, daily: 0n },
  TIER_1: { perTransaction: TZS(1_000_000), daily: TZS(3_000_000) },
  TIER_2: { perTransaction: TZS(5_000_000), daily: TZS(10_000_000) },
};

/** Start of the current day in East Africa Time (UTC+3, no DST). */
export function startOfEatDay(now: Date): Date {
  const shifted = new Date(now.getTime() + 3 * 3600_000);
  return new Date(Date.UTC(shifted.getUTCFullYear(), shifted.getUTCMonth(), shifted.getUTCDate()) - 3 * 3600_000);
}

export function limitBreach(tier: KycTier, amount: bigint, spentToday: bigint): 'PER_TRANSACTION' | 'DAILY' | null {
  const l = TIER_LIMITS[tier];
  if (amount > l.perTransaction) return 'PER_TRANSACTION';
  if (spentToday + amount > l.daily) return 'DAILY';
  return null;
}
