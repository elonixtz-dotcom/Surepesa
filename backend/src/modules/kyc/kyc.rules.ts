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

/** `pass` may be raised by configuration (KYC_LIVENESS_PASS), never lowered below LIVENESS_PASS. */
export function livenessDecision(score: number, pass = LIVENESS_PASS): KycCheckStatus {
  return score >= Math.max(pass, LIVENESS_PASS) ? 'PASSED' : score >= LIVENESS_REVIEW ? 'REVIEW' : 'FAILED';
}

/** `pass` may be raised by configuration (KYC_FACE_MATCH_PASS), never lowered below FACE_MATCH_PASS. */
export function faceMatchDecision(score: number, pass = FACE_MATCH_PASS): KycCheckStatus {
  return score >= Math.max(pass, FACE_MATCH_PASS) ? 'PASSED' : score >= FACE_MATCH_REVIEW ? 'REVIEW' : 'FAILED';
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

// ─────────────────────── automatic decision ───────────────────────

export const AUTO_DECISION_RULES_VERSION = 'kyc-auto-v1';

export interface AutoDecisionConfig {
  /** KYC_AUTO_APPROVE: when off, every case goes to a person, however clean. */
  enabled: boolean;
  livenessPass: number;
  faceMatchPass: number;
}

/** What the engine saw for one check: enough for an officer or auditor to trace it to the provider. */
export interface CheckEvidence {
  checkId: string;
  kind: string;
  provider: string;
  status: KycCheckStatus;
  score: number | null;
  reasonCode: string | null;
  providerRef?: string | null;
}

/** One reason a case could not be approved automatically, in words an officer can act on. */
export interface ReviewReason {
  code: string;
  detail: string;
}

export interface AutoDecision {
  rulesVersion: string;
  /** NIDA: decided right after the registry lookup; SELFIE: after liveness and face match. */
  step: 'NIDA' | 'SELFIE';
  outcome: 'APPROVE' | 'REVIEW';
  tier: 'TIER_2' | null;
  reasons: ReviewReason[];
  thresholds: { livenessPass: number; faceMatchPass: number };
  autoApproveEnabled: boolean;
  evidence: CheckEvidence[];
  decidedAt: string;
}

const NIDA_REASONS: Record<string, string> = {
  NIN_NOT_FOUND: 'NIDA has no record of this NIN',
  NAME_MISMATCH: 'Declared first or last name differs from the NIDA record',
  DOB_MISMATCH: 'Declared date of birth differs from the NIDA record',
  MIDDLE_NAME_DIFFERS: 'Declared middle name differs from the NIDA record',
  PROVIDER_UNAVAILABLE: 'NIDA did not answer; identity not confirmed',
};

/**
 * The automatic KYC decision. It can only APPROVE (every rule clearly met) or send the case
 * to a person (REVIEW) with the reasons; it never rejects. Rules, all required:
 *
 *   1. KYC_AUTO_APPROVE is on.
 *   2. NIDA: the NIN exists, the date of birth and first + last names match (PASSED).
 *   3. Liveness: PASSED and score >= the liveness threshold; no spoof, replay or low quality.
 *   4. Face match against the NIDA photo: PASSED and score >= the face-match threshold.
 *   5. The NIN is not verified on another SurePesa account.
 *   6. No provider error on any check.
 *
 * `checks` holds the latest check of each kind.
 */
export function decideAutomatically(step: 'NIDA' | 'SELFIE', checks: CheckEvidence[], config: AutoDecisionConfig, now = new Date()): AutoDecision {
  const thresholds = {
    livenessPass: Math.max(config.livenessPass, LIVENESS_PASS),
    faceMatchPass: Math.max(config.faceMatchPass, FACE_MATCH_PASS),
  };
  const by = new Map(checks.map((c) => [c.kind, c]));
  const reasons: ReviewReason[] = [];

  const nida = by.get('NIDA_LOOKUP');
  if (!nida) reasons.push({ code: 'NIDA_NOT_CHECKED', detail: 'No NIDA lookup on record' });
  else if (nida.status !== 'PASSED') {
    const code = nida.reasonCode ?? (nida.status === 'ERROR' ? 'PROVIDER_UNAVAILABLE' : 'NIDA_NOT_PASSED');
    reasons.push({ code, detail: NIDA_REASONS[code] ?? `NIDA check ${nida.status.toLowerCase()}` });
  }

  const dup = by.get('DUPLICATE_IDENTITY');
  if (dup && dup.status !== 'PASSED') reasons.push({ code: 'NIN_ON_ANOTHER_ACCOUNT', detail: 'This NIN is already verified on another SurePesa account' });

  if (step === 'NIDA') {
    reasons.push({ code: 'SELFIE_NOT_TAKEN', detail: 'Stopped before the selfie: liveness and face match did not run' });
  } else {
    const live = by.get('LIVENESS');
    if (!live) reasons.push({ code: 'LIVENESS_NOT_CHECKED', detail: 'No liveness check on record' });
    else if (live.status !== 'PASSED' || (live.score ?? 0) < thresholds.livenessPass) {
      reasons.push({
        code: live.reasonCode ?? (live.status === 'ERROR' ? 'PROVIDER_ERROR' : 'LIVENESS_BELOW_THRESHOLD'),
        detail: `Liveness ${live.status.toLowerCase()}, score ${live.score ?? '-'} (needs ${thresholds.livenessPass})`,
      });
    }
    const face = by.get('FACE_MATCH');
    if (!face) reasons.push({ code: 'FACE_MATCH_NOT_CHECKED', detail: 'No face match on record' });
    else if (face.status !== 'PASSED' || (face.score ?? 0) < thresholds.faceMatchPass) {
      reasons.push({
        code: face.reasonCode ?? (face.status === 'ERROR' ? 'PROVIDER_ERROR' : 'FACE_MATCH_BELOW_THRESHOLD'),
        detail: `Face match ${face.status.toLowerCase()}, score ${face.score ?? '-'} (needs ${thresholds.faceMatchPass})`,
      });
    }
  }

  if (!config.enabled) reasons.push({ code: 'AUTO_APPROVE_DISABLED', detail: 'Automatic approval is switched off (KYC_AUTO_APPROVE=false)' });

  const approve = reasons.length === 0;
  return {
    rulesVersion: AUTO_DECISION_RULES_VERSION,
    step,
    outcome: approve ? 'APPROVE' : 'REVIEW',
    tier: approve ? 'TIER_2' : null,
    reasons,
    thresholds,
    autoApproveEnabled: config.enabled,
    evidence: checks,
    decidedAt: now.toISOString(),
  };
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
