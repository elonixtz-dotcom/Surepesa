import { createHash } from 'node:crypto';

/**
 * Boundary for selfie liveness and face matching. A live adapter would call a certified
 * biometric vendor (iBeta/ISO 30107-3 presentation-attack tested). Scores are 0-100; the
 * KYC engine owns the thresholds, never the vendor.
 *
 * We keep the selfie image (private bucket) and the verdicts. We never store face templates.
 */
export interface LivenessResult {
  score: number;
  reasonCode?: 'LOW_QUALITY' | 'NO_FACE' | 'SPOOF_SUSPECTED';
}

export interface FaceMatchResult {
  score: number;
  reasonCode?: 'NO_REFERENCE' | 'LOW_SIMILARITY';
}

export interface BiometricAdapter {
  readonly name: string;
  liveness(image: Buffer, mimeType: string): Promise<LivenessResult>;
  faceMatch(image: Buffer, referencePhotoRef: string): Promise<FaceMatchResult>;
}

const scoreFrom = (seed: string, min: number, span: number) =>
  min + (createHash('sha256').update(seed).digest().readUInt16BE(0) % span);

/**
 * Sandbox biometrics:
 * - liveness: images under 8 KB are LOW_QUALITY (score 20); otherwise a stable 82-99 per image.
 * - face match: depends on the NIDA record (see SimulatedNida): NINs ending 33 fail (score 30-49),
 *   44 are inconclusive (70-79); everything else matches (88-99).
 * Replayed selfies are caught by the KYC engine (same image hash seen before), not here.
 */
export class SimulatedBiometrics implements BiometricAdapter {
  readonly name = 'SIMULATED_BIOMETRICS';

  async liveness(image: Buffer, _mimeType?: string): Promise<LivenessResult> {
    if (image.length < 8 * 1024) return { score: 20, reasonCode: 'LOW_QUALITY' };
    return { score: scoreFrom(`live:${createHash('sha256').update(image).digest('hex')}`, 82, 18) };
  }

  async faceMatch(image: Buffer, referencePhotoRef: string): Promise<FaceMatchResult> {
    if (!referencePhotoRef) return { score: 0, reasonCode: 'NO_REFERENCE' };
    const seed = `${createHash('sha256').update(image).digest('hex')}:${referencePhotoRef}`;
    if (referencePhotoRef.endsWith(':33')) return { score: scoreFrom(seed, 30, 20), reasonCode: 'LOW_SIMILARITY' };
    if (referencePhotoRef.endsWith(':44')) return { score: scoreFrom(seed, 70, 10) };
    return { score: scoreFrom(seed, 88, 12) };
  }
}

export const simulatedBiometrics = new SimulatedBiometrics();
