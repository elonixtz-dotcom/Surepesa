import { describe, expect, it } from 'vitest';
import {
  ageOn,
  compareNames,
  faceMatchDecision,
  limitBreach,
  livenessDecision,
  ninDateOfBirth,
  normaliseName,
  normaliseNin,
  overallDecision,
  startOfEatDay,
  TIER_LIMITS,
} from '../src/modules/kyc/kyc.rules';
import { SimulatedNida } from '../src/providers/simulated-nida';
import { SimulatedBiometrics } from '../src/providers/simulated-biometrics';

const TZS = (n: number) => BigInt(n) * 100n;

describe('NIN rules', () => {
  it('accepts 20 digits with or without separators', () => {
    expect(normaliseNin('19900115-12345-67890-12')).toBe('19900115123456789012');
    expect(normaliseNin('1990 0115 1234 5678 9012')).toBe('19900115123456789012');
    expect(normaliseNin('1990011512345')).toBeNull();
    expect(normaliseNin('19900115-12345-67890-1X')).toBeNull();
  });

  it('reads the date of birth from the first eight digits', () => {
    expect(ninDateOfBirth('19900115123456789012')).toBe('1990-01-15');
    expect(ninDateOfBirth('19900230123456789012')).toBeNull(); // 30 February
    expect(ninDateOfBirth('18001231123456789012')).toBeNull();
  });

  it('computes age on a date', () => {
    expect(ageOn('2008-12-06', new Date('2026-12-05Z'))).toBe(17);
    expect(ageOn('2008-12-05', new Date('2026-12-05Z'))).toBe(18);
  });
});

describe('name matching', () => {
  it('normalises case, accents and punctuation', () => {
    expect(normaliseName("  amani-josé  o'kweka ")).toBe('AMANI JOSE O KWEKA');
  });

  it('needs first and last name; a differing middle name goes to a person', () => {
    const reg = { firstName: 'Amani', middleName: 'Juma', lastName: 'Kweka' };
    expect(compareNames({ firstName: 'AMANI', lastName: 'kweka' }, reg).status).toBe('PASSED');
    expect(compareNames({ firstName: 'Amani', middleName: 'Juma', lastName: 'Kweka' }, reg).status).toBe('PASSED');
    expect(compareNames({ firstName: 'Amani', middleName: 'Hassan', lastName: 'Kweka' }, reg)).toMatchObject({ status: 'REVIEW', reasonCode: 'MIDDLE_NAME_DIFFERS' });
    expect(compareNames({ firstName: 'Neema', lastName: 'Kweka' }, reg)).toMatchObject({ status: 'FAILED', reasonCode: 'NAME_MISMATCH' });
  });
});

describe('biometric thresholds and decisions', () => {
  it('maps scores to verdicts', () => {
    expect(livenessDecision(80)).toBe('PASSED');
    expect(livenessDecision(60)).toBe('REVIEW');
    expect(livenessDecision(20)).toBe('FAILED');
    expect(faceMatchDecision(85)).toBe('PASSED');
    expect(faceMatchDecision(70)).toBe('REVIEW');
    expect(faceMatchDecision(64)).toBe('FAILED');
  });

  it('approves only when every check passed', () => {
    expect(overallDecision(['PASSED', 'PASSED', 'PASSED'])).toBe('APPROVE');
    expect(overallDecision(['PASSED', 'REVIEW', 'PASSED'])).toBe('REVIEW');
    expect(overallDecision(['PASSED', 'ERROR'])).toBe('REVIEW');
    expect(overallDecision(['FAILED', 'PASSED'])).toBe('REJECT');
    expect(overallDecision([])).toBe('REVIEW');
  });
});

describe('tier limits', () => {
  it('blocks TIER_0 and caps per transaction and per day', () => {
    expect(limitBreach('TIER_0', 1n, 0n)).toBe('PER_TRANSACTION');
    expect(limitBreach('TIER_1', TZS(1_000_000), 0n)).toBeNull();
    expect(limitBreach('TIER_1', TZS(1_000_001), 0n)).toBe('PER_TRANSACTION');
    expect(limitBreach('TIER_1', TZS(500_000), TZS(2_600_000))).toBe('DAILY');
    expect(limitBreach('TIER_2', TZS(5_000_000), TZS(5_000_000))).toBeNull();
    expect(TIER_LIMITS.TIER_2.daily > TIER_LIMITS.TIER_1.daily).toBe(true);
  });

  it('starts the day at midnight East Africa Time', () => {
    expect(startOfEatDay(new Date('2026-12-05T20:59:00Z')).toISOString()).toBe('2026-12-04T21:00:00.000Z');
    expect(startOfEatDay(new Date('2026-12-05T21:00:00Z')).toISOString()).toBe('2026-12-05T21:00:00.000Z');
  });
});

describe('simulated NIDA and biometrics', () => {
  const nida = new SimulatedNida();
  const declared = { firstName: 'Amani', lastName: 'Kweka' };

  it('follows the documented NIN suffixes', async () => {
    expect((await nida.lookup({ nin: '19900115123456789000' }, declared)).status).toBe('NOT_FOUND');
    expect((await nida.lookup({ nin: '19900115123456789099' }, declared)).status).toBe('UNAVAILABLE');
    const found = await nida.lookup({ nin: '19900115123456789012' }, declared);
    expect(found).toMatchObject({ status: 'FOUND', record: { firstName: 'Amani', lastName: 'Kweka', dateOfBirth: '1990-01-15' } });
    const other = await nida.lookup({ nin: '19900115123456789011' }, declared);
    expect(other.status === 'FOUND' && other.record.firstName).toBe('Rehema');
  });

  it('scores liveness and face match deterministically', async () => {
    const bio = new SimulatedBiometrics();
    const tiny = Buffer.alloc(1000, 1);
    const photo = Buffer.alloc(20_000, 7);
    expect(await bio.liveness(tiny, 'image/jpeg')).toMatchObject({ reasonCode: 'LOW_QUALITY' });
    const live = await bio.liveness(photo, 'image/jpeg');
    expect(live.score).toBeGreaterThanOrEqual(82);
    expect((await bio.liveness(photo, 'image/jpeg')).score).toBe(live.score);
    expect((await bio.faceMatch(photo, 'nida-photo:abc:12')).score).toBeGreaterThanOrEqual(88);
    expect((await bio.faceMatch(photo, 'nida-photo:abc:33')).score).toBeLessThan(65);
    const grey = (await bio.faceMatch(photo, 'nida-photo:abc:44')).score;
    expect(grey).toBeGreaterThanOrEqual(70);
    expect(grey).toBeLessThan(85);
  });
});
