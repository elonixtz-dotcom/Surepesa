/**
 * Play Integrity: server-side verification that a request comes from a genuine, untampered
 * Android device before SurePesa lets money move. See docs/play-integrity-design.md.
 *
 * The app obtains a Play Integrity token (bound to a requestHash), sends it as the
 * `X-Integrity-Token` header, and this service decodes it with Google and checks the verdict.
 *
 * Inert unless configured: when PLAY_INTEGRITY_ENFORCED is not 'true', or the service-account
 * credentials are missing, `integrityConfigFromEnv().enforced` is false and the middleware passes
 * every request through unchanged. So existing behaviour (and tests) are unaffected until the
 * Google Cloud project and service account are provided.
 */
import { env } from '../config/env';
import { loadJose } from '../lib/jose';

export const INTEGRITY_SCOPE = 'https://www.googleapis.com/auth/playintegrity';

/** The customer-facing message when a device cannot be trusted for payments. */
export const DEVICE_UNTRUSTED_MESSAGE =
  "SurePesa can't run on this phone right now. For your safety, SurePesa only works on a genuine, " +
  'untampered Android phone with Google Play. Try again on such a device.';

/** Raised when Google cannot be reached / the decode fails for an infrastructure reason (not a
 *  definitive "device failed" verdict). Login may be granted a short grace window on this; a
 *  payment is always refused. */
export class IntegrityUnavailableError extends Error {}

export type IntegrityAction = 'login' | 'payment';

/** The subset of Play Integrity's decoded payload (tokenPayloadExternal) that we evaluate. */
export interface IntegrityVerdict {
  requestDetails?: {
    requestPackageName?: string;
    requestHash?: string;
    timestampMillis?: string;
  };
  appIntegrity?: {
    appRecognitionVerdict?: string;
    packageName?: string;
  };
  deviceIntegrity?: {
    deviceRecognitionVerdict?: string[];
  };
}

export interface EvaluateOptions {
  packageName: string;
  /** The value the token's requestHash must equal (binds the token to this exact request). */
  expectedRequestHash: string;
  /** Require the Play-recognized app verdict (blocks repackaged/sideloaded copies). */
  requirePlayRecognized: boolean;
  /** Also require hardware-backed strong integrity (used for high-value money moves). */
  requireStrong?: boolean;
}

export interface EvaluateResult {
  ok: boolean;
  reason?: string;
}

/**
 * Pure policy check over a decoded verdict. No I/O — unit tested directly.
 * SurePesa policy: MEETS_DEVICE_INTEGRITY is always required; the app must be PLAY_RECOGNIZED;
 * the package must match; and the requestHash must match so a token cannot be replayed elsewhere.
 */
export function evaluateVerdict(v: IntegrityVerdict, opts: EvaluateOptions): EvaluateResult {
  const device = v.deviceIntegrity?.deviceRecognitionVerdict ?? [];
  if (!device.includes('MEETS_DEVICE_INTEGRITY')) {
    return { ok: false, reason: 'DEVICE_INTEGRITY_FAILED' };
  }
  if (opts.requireStrong && !device.includes('MEETS_STRONG_INTEGRITY')) {
    return { ok: false, reason: 'STRONG_INTEGRITY_FAILED' };
  }
  if (opts.requirePlayRecognized && v.appIntegrity?.appRecognitionVerdict !== 'PLAY_RECOGNIZED') {
    return { ok: false, reason: 'APP_NOT_RECOGNIZED' };
  }
  const pkg = v.appIntegrity?.packageName ?? v.requestDetails?.requestPackageName;
  if (pkg && pkg !== opts.packageName) {
    return { ok: false, reason: 'PACKAGE_MISMATCH' };
  }
  if (!opts.expectedRequestHash || v.requestDetails?.requestHash !== opts.expectedRequestHash) {
    return { ok: false, reason: 'REQUEST_HASH_MISMATCH' };
  }
  return { ok: true };
}

export interface IntegrityDecoder {
  decode(integrityToken: string): Promise<IntegrityVerdict>;
}

/**
 * Decodes a Play Integrity token with Google's decodeIntegrityToken endpoint, authenticating as a
 * service account. Uses `jose` (already a dependency) to mint the OAuth assertion, so no extra
 * package is needed. Throws IntegrityUnavailableError on any network/HTTP failure.
 */
export class GoogleIntegrityDecoder implements IntegrityDecoder {
  private accessToken?: { token: string; expiresAt: number };

  constructor(
    private readonly cfg: { clientEmail: string; privateKey: string; packageName: string },
  ) {}

  private async getAccessToken(): Promise<string> {
    const now = Math.floor(Date.now() / 1000);
    if (this.accessToken && this.accessToken.expiresAt - 60 > now) return this.accessToken.token;

    const { SignJWT, importPKCS8 } = await loadJose();
    let assertion: string;
    try {
      const key = await importPKCS8(this.cfg.privateKey.replace(/\\n/g, '\n'), 'RS256');
      assertion = await new SignJWT({ scope: INTEGRITY_SCOPE })
        .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
        .setIssuer(this.cfg.clientEmail)
        .setSubject(this.cfg.clientEmail)
        .setAudience('https://oauth2.googleapis.com/token')
        .setIssuedAt(now)
        .setExpirationTime(now + 3600)
        .sign(key);
    } catch (e) {
      throw new IntegrityUnavailableError(`failed to sign service-account assertion: ${String(e)}`);
    }

    const res = await fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion,
      }),
    });
    if (!res.ok) throw new IntegrityUnavailableError(`token exchange failed: ${res.status}`);
    const json = (await res.json()) as { access_token: string; expires_in: number };
    this.accessToken = { token: json.access_token, expiresAt: now + json.expires_in };
    return json.access_token;
  }

  async decode(integrityToken: string): Promise<IntegrityVerdict> {
    const token = await this.getAccessToken();
    const url =
      `https://playintegrity.googleapis.com/v1/${encodeURIComponent(this.cfg.packageName)}` +
      ':decodeIntegrityToken';
    const res = await fetch(url, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ integrityToken }),
    });
    if (!res.ok) throw new IntegrityUnavailableError(`decodeIntegrityToken failed: ${res.status}`);
    const json = (await res.json()) as { tokenPayloadExternal?: IntegrityVerdict };
    if (!json.tokenPayloadExternal) throw new IntegrityUnavailableError('empty decode response');
    return json.tokenPayloadExternal;
  }
}

export interface IntegrityConfig {
  /** When false the middleware is a no-op pass-through. */
  enforced: boolean;
  packageName: string;
  /** How long a login pass is cached per user (seconds). */
  passTtlSeconds: number;
  /** Grant login a pass when Google itself is unreachable (payments never get this grace). */
  loginGraceOnOutage: boolean;
  decoder?: IntegrityDecoder;
}

let singleton: IntegrityConfig | undefined;

/** Reads config from the environment once. Pass an explicit config in tests. */
export function integrityConfigFromEnv(): IntegrityConfig {
  if (singleton) return singleton;
  const hasCreds = Boolean(env.PLAY_INTEGRITY_CLIENT_EMAIL && env.PLAY_INTEGRITY_PRIVATE_KEY);
  const enforced = env.PLAY_INTEGRITY_ENFORCED === 'true' && hasCreds;
  singleton = {
    enforced,
    packageName: env.PLAY_INTEGRITY_PACKAGE_NAME,
    passTtlSeconds: env.PLAY_INTEGRITY_PASS_TTL_SECONDS,
    loginGraceOnOutage: true,
    decoder: hasCreds
      ? new GoogleIntegrityDecoder({
          clientEmail: env.PLAY_INTEGRITY_CLIENT_EMAIL as string,
          privateKey: env.PLAY_INTEGRITY_PRIVATE_KEY as string,
          packageName: env.PLAY_INTEGRITY_PACKAGE_NAME,
        })
      : undefined,
  };
  return singleton;
}

// --- Login pass cache (in-memory; fine for a single API instance, see design doc) ---
const loginPasses = new Map<string, number>();

export function recordLoginPass(userId: string, ttlSeconds: number): void {
  loginPasses.set(userId, Date.now() + ttlSeconds * 1000);
}

export function hasValidLoginPass(userId: string): boolean {
  const expiry = loginPasses.get(userId);
  if (expiry === undefined) return false;
  if (expiry <= Date.now()) {
    loginPasses.delete(userId);
    return false;
  }
  return true;
}

/** Test helper: clear cached passes and the memoised config. */
export function resetIntegrityStateForTests(): void {
  loginPasses.clear();
  singleton = undefined;
}
