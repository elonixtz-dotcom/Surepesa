import { RequestHandler, Request } from 'express';
import { AppError } from '../lib/errors';
import {
  DEVICE_UNTRUSTED_MESSAGE,
  IntegrityAction,
  IntegrityConfig,
  IntegrityUnavailableError,
  evaluateVerdict,
  hasValidLoginPass,
  integrityConfigFromEnv,
  recordLoginPass,
} from '../services/play-integrity';

/**
 * The requestHash the token must be bound to, per action:
 *  - payment: the Idempotency-Key, so a token is tied to one specific payment and cannot be
 *    replayed on another.
 *  - login: the client-supplied X-Integrity-Request-Hash (echo check). A server-issued nonce is
 *    the documented hardening follow-up (see docs/play-integrity-design.md).
 */
function expectedRequestHash(action: IntegrityAction, req: Request): string {
  if (action === 'payment') return req.header('idempotency-key') ?? '';
  return req.header('x-integrity-request-hash') ?? '';
}

/**
 * Refuses the request unless the device passes Play Integrity. No-op when integrity is not
 * configured/enforced, so routes keep working until the Google credentials are provided.
 *
 * - payment: always verifies a fresh token; fails closed on any error (no cache, no grace).
 * - login: may serve a short-lived cached pass; on a Google outage it is granted a grace pass,
 *   but a definitive "device failed" verdict is always refused.
 */
export function requireDeviceIntegrity(
  action: IntegrityAction,
  config?: IntegrityConfig,
): RequestHandler {
  return async (req, _res, next) => {
    const cfg = config ?? integrityConfigFromEnv();
    if (!cfg.enforced || !cfg.decoder) return next(); // inert until configured

    const userId = req.user?.id;
    if (action === 'login' && userId && hasValidLoginPass(userId)) return next();

    const token = req.header('x-integrity-token');
    if (!token) {
      return next(new AppError('DEVICE_UNVERIFIED', DEVICE_UNTRUSTED_MESSAGE, 403));
    }

    let verdict;
    try {
      verdict = await cfg.decoder.decode(token);
    } catch (e) {
      if (e instanceof IntegrityUnavailableError && action === 'login' && cfg.loginGraceOnOutage) {
        return next(); // short grace so a Google outage does not lock everyone out of sign-in
      }
      return next(new AppError('DEVICE_UNVERIFIED', DEVICE_UNTRUSTED_MESSAGE, 403));
    }

    const result = evaluateVerdict(verdict, {
      packageName: cfg.packageName,
      expectedRequestHash: expectedRequestHash(action, req),
      requirePlayRecognized: true,
    });
    if (!result.ok) {
      return next(
        new AppError('DEVICE_UNTRUSTED', DEVICE_UNTRUSTED_MESSAGE, 403, { reason: result.reason }),
      );
    }

    if (action === 'login' && userId) recordLoginPass(userId, cfg.passTtlSeconds);
    next();
  };
}
