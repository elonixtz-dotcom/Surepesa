import { describe, expect, it } from 'vitest';
import { businessDayLabel, businessDayRange } from '../src/lib/business-day';

describe('Tanzania business days', () => {
  it('starts at 21:00 UTC the previous day and ends exactly 24 hours later', () => {
    const range = businessDayRange('2026-12-06')!;
    expect(range.dayStart.toISOString()).toBe('2026-12-05T21:00:00.000Z');
    expect(range.dayEnd.toISOString()).toBe('2026-12-06T21:00:00.000Z');
    expect(businessDayLabel(range.dayStart)).toBe('2026-12-06');
    expect(businessDayLabel(new Date(range.dayEnd.getTime() - 1))).toBe('2026-12-06');
    expect(businessDayLabel(range.dayEnd)).toBe('2026-12-07');
  });
  it('accepts leap days and rejects impossible calendar dates', () => {
    expect(businessDayRange('2024-02-29')).not.toBeNull();
    for (const day of ['2026-02-29', '2026-04-31', '2026-13-01', '2026-12-00', '06/12/2026']) {
      expect(businessDayRange(day)).toBeNull();
    }
  });
});
