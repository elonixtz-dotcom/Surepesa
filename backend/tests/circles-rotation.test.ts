import { describe, expect, it } from 'vitest';
import { potFor, roundDueDate, validateOrder } from '../src/modules/circles/circles-rotation.service';

const day = (d: Date) => d.toISOString().slice(0, 10);

describe('rotation rules', () => {
  it('spaces weekly rounds seven days apart', () => {
    const start = new Date('2026-12-10T00:00:00.000Z');
    expect(day(roundDueDate(start, 'WEEKLY', 1))).toBe('2026-12-10');
    expect(day(roundDueDate(start, 'WEEKLY', 2))).toBe('2026-12-17');
    expect(day(roundDueDate(start, 'WEEKLY', 4))).toBe('2026-12-31');
  });

  it('keeps the day of the month, clamped to short months', () => {
    const start = new Date('2027-01-31T00:00:00.000Z');
    expect(day(roundDueDate(start, 'MONTHLY', 1))).toBe('2027-01-31');
    expect(day(roundDueDate(start, 'MONTHLY', 2))).toBe('2027-02-28');
    expect(day(roundDueDate(start, 'MONTHLY', 3))).toBe('2027-03-31');
    expect(day(roundDueDate(new Date('2026-12-15T00:00:00.000Z'), 'MONTHLY', 3))).toBe('2027-02-15');
  });

  it('pays the recipient everyone’s contribution, their own included', () => {
    expect(potFor(5_000_000n, 4)).toBe(20_000_000n);
  });

  it('accepts only distinct active members, at least two', () => {
    const active = new Set(['a', 'b', 'c']);
    expect(validateOrder(['c', 'a'], active)).toEqual(['c', 'a']);
    expect(() => validateOrder(['a'], active)).toThrow(/at least two/);
    expect(() => validateOrder(['a', 'a'], active)).toThrow(/only once/);
    expect(() => validateOrder(['a', 'z'], active)).toThrow(/active member/);
  });
});
