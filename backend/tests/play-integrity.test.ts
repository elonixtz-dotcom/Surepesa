import { afterEach, describe, expect, it } from 'vitest';
import type { Request } from 'express';
import { AppError } from '../src/lib/errors';
import { requireDeviceIntegrity } from '../src/middleware/device-integrity';
import {
  IntegrityConfig,
  IntegrityDecoder,
  IntegrityUnavailableError,
  IntegrityVerdict,
  evaluateVerdict,
  resetIntegrityStateForTests,
} from '../src/services/play-integrity';

const PKG = 'tz.surepesa.surepesa';

const passingVerdict: IntegrityVerdict = {
  requestDetails: { requestHash: 'RH', requestPackageName: PKG },
  appIntegrity: { appRecognitionVerdict: 'PLAY_RECOGNIZED', packageName: PKG },
  deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_BASIC_INTEGRITY', 'MEETS_DEVICE_INTEGRITY'] },
};

afterEach(() => resetIntegrityStateForTests());

describe('evaluateVerdict', () => {
  const base = { packageName: PKG, expectedRequestHash: 'RH', requirePlayRecognized: true };

  it('passes a genuine, recognized device with a matching requestHash', () => {
    expect(evaluateVerdict(passingVerdict, base)).toEqual({ ok: true });
  });

  it('fails when the device does not meet device integrity', () => {
    const v = { ...passingVerdict, deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_BASIC_INTEGRITY'] } };
    expect(evaluateVerdict(v, base)).toEqual({ ok: false, reason: 'DEVICE_INTEGRITY_FAILED' });
  });

  it('fails a repackaged/sideloaded app (not PLAY_RECOGNIZED)', () => {
    const v = { ...passingVerdict, appIntegrity: { appRecognitionVerdict: 'UNRECOGNIZED_VERSION', packageName: PKG } };
    expect(evaluateVerdict(v, base)).toEqual({ ok: false, reason: 'APP_NOT_RECOGNIZED' });
  });

  it('fails on a package mismatch', () => {
    const v = { ...passingVerdict, appIntegrity: { appRecognitionVerdict: 'PLAY_RECOGNIZED', packageName: 'com.evil.clone' } };
    expect(evaluateVerdict(v, base)).toEqual({ ok: false, reason: 'PACKAGE_MISMATCH' });
  });

  it('fails when the requestHash does not match (replay protection)', () => {
    expect(evaluateVerdict(passingVerdict, { ...base, expectedRequestHash: 'OTHER' })).toEqual({
      ok: false,
      reason: 'REQUEST_HASH_MISMATCH',
    });
  });

  it('fails when an empty requestHash is expected', () => {
    expect(evaluateVerdict(passingVerdict, { ...base, expectedRequestHash: '' })).toEqual({
      ok: false,
      reason: 'REQUEST_HASH_MISMATCH',
    });
  });

  it('can additionally require strong (hardware-backed) integrity', () => {
    expect(evaluateVerdict(passingVerdict, { ...base, requireStrong: true })).toEqual({
      ok: false,
      reason: 'STRONG_INTEGRITY_FAILED',
    });
  });
});

// --- middleware ---

function mockReq(headers: Record<string, string>, user?: { id: string }): Request {
  const lower: Record<string, string> = {};
  for (const [k, v] of Object.entries(headers)) lower[k.toLowerCase()] = v;
  return { header: (name: string) => lower[name.toLowerCase()], user } as unknown as Request;
}

async function run(handler: ReturnType<typeof requireDeviceIntegrity>, req: Request): Promise<unknown> {
  let captured: unknown = 'NOT_CALLED';
  await handler(req, {} as never, ((e?: unknown) => {
    captured = e;
  }) as never);
  return captured;
}

const enforced = (decoder: IntegrityDecoder): IntegrityConfig => ({
  enforced: true,
  packageName: PKG,
  passTtlSeconds: 600,
  loginGraceOnOutage: true,
  decoder,
});

const okDecoder: IntegrityDecoder = { decode: async () => passingVerdict };
const failDecoder: IntegrityDecoder = {
  decode: async () => ({ ...passingVerdict, deviceIntegrity: { deviceRecognitionVerdict: [] } }),
};
const outageDecoder: IntegrityDecoder = {
  decode: async () => {
    throw new IntegrityUnavailableError('google down');
  },
};

describe('requireDeviceIntegrity middleware', () => {
  it('is a no-op when integrity is not enforced', async () => {
    const cfg: IntegrityConfig = { enforced: false, packageName: PKG, passTtlSeconds: 600, loginGraceOnOutage: true };
    const err = await run(requireDeviceIntegrity('payment', cfg), mockReq({}));
    expect(err).toBeUndefined(); // next() with no error
  });

  it('refuses a payment with no integrity token', async () => {
    const err = await run(requireDeviceIntegrity('payment', enforced(okDecoder)), mockReq({ 'idempotency-key': 'RH' }));
    expect(err).toBeInstanceOf(AppError);
    expect((err as AppError).code).toBe('DEVICE_UNVERIFIED');
    expect((err as AppError).status).toBe(403);
  });

  it('allows a payment whose token binds to the idempotency key', async () => {
    const req = mockReq({ 'x-integrity-token': 't', 'idempotency-key': 'RH' }, { id: 'u1' });
    const err = await run(requireDeviceIntegrity('payment', enforced(okDecoder)), req);
    expect(err).toBeUndefined();
  });

  it('refuses a payment bound to a different idempotency key (replay)', async () => {
    const req = mockReq({ 'x-integrity-token': 't', 'idempotency-key': 'DIFFERENT' }, { id: 'u1' });
    const err = await run(requireDeviceIntegrity('payment', enforced(okDecoder)), req);
    expect((err as AppError).code).toBe('DEVICE_UNTRUSTED');
  });

  it('fails a payment closed when Google is unreachable (no grace)', async () => {
    const req = mockReq({ 'x-integrity-token': 't', 'idempotency-key': 'RH' }, { id: 'u1' });
    const err = await run(requireDeviceIntegrity('payment', enforced(outageDecoder)), req);
    expect((err as AppError).code).toBe('DEVICE_UNVERIFIED');
  });

  it('refuses login on a failing device verdict', async () => {
    const req = mockReq({ 'x-integrity-token': 't', 'x-integrity-request-hash': 'RH' }, { id: 'u2' });
    const err = await run(requireDeviceIntegrity('login', enforced(failDecoder)), req);
    expect((err as AppError).code).toBe('DEVICE_UNTRUSTED');
  });

  it('grants login a grace pass when Google is unreachable', async () => {
    const req = mockReq({ 'x-integrity-token': 't', 'x-integrity-request-hash': 'RH' }, { id: 'u3' });
    const err = await run(requireDeviceIntegrity('login', enforced(outageDecoder)), req);
    expect(err).toBeUndefined();
  });

  it('caches a login pass so routine polls are not re-checked', async () => {
    const cfg = enforced(okDecoder);
    const first = await run(requireDeviceIntegrity('login', cfg), mockReq({ 'x-integrity-token': 't', 'x-integrity-request-hash': 'RH' }, { id: 'u4' }));
    expect(first).toBeUndefined();
    // Second call has no token at all, but the cached pass lets it through.
    const second = await run(requireDeviceIntegrity('login', cfg), mockReq({}, { id: 'u4' }));
    expect(second).toBeUndefined();
  });
});
