import { describe, expect, it } from 'vitest';
import {
  ACCEPT_WINDOW_DAYS, acceptDeadline, potFor, reminderFor, rescheduledStart, roundDueDate, validateOrder,
} from '../src/modules/circles/circles-rotation.service';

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

describe('rotation deadlines and reminders', () => {
  const at = (iso: string) => new Date(iso);

  it('gives members a fixed window to agree', () => {
    expect(ACCEPT_WINDOW_DAYS).toBe(7);
    expect(acceptDeadline(at('2026-12-01T09:30:00.000Z')).toISOString()).toBe('2026-12-08T09:30:00.000Z');
  });

  it('moves the start to today only when the planned first due date has passed', () => {
    expect(rescheduledStart(at('2026-12-10T00:00:00.000Z'), at('2026-12-09T22:00:00.000Z'))).toBeNull();
    expect(rescheduledStart(at('2026-12-09T00:00:00.000Z'), at('2026-12-09T22:00:00.000Z'))).toBeNull();
    expect(day(rescheduledStart(at('2026-12-05T00:00:00.000Z'), at('2026-12-09T08:00:00.000Z'))!)).toBe('2026-12-09');
  });

  it('keeps the spacing of later rounds after moving the start', () => {
    const start = rescheduledStart(at('2026-12-01T00:00:00.000Z'), at('2026-12-09T08:00:00.000Z'))!;
    expect(day(roundDueDate(start, 'WEEKLY', 2))).toBe('2026-12-16');
    expect(day(roundDueDate(start, 'MONTHLY', 2))).toBe('2027-01-09');
  });

  it('reminds the day before, on the day, and on days 1, 3 and 7 late', () => {
    const due = at('2026-12-10T00:00:00.000Z');
    const on = (iso: string) => reminderFor(due, at(iso));
    expect(on('2026-12-08T07:00:00.000Z')).toBeNull();
    expect(on('2026-12-09T07:00:00.000Z')).toBe('DUE_TOMORROW');
    expect(on('2026-12-10T23:59:00.000Z')).toBe('DUE_TODAY');
    expect(on('2026-12-11T05:00:00.000Z')).toBe('OVERDUE');
    expect(on('2026-12-12T05:00:00.000Z')).toBeNull();
    expect(on('2026-12-13T05:00:00.000Z')).toBe('OVERDUE');
    expect(on('2026-12-17T05:00:00.000Z')).toBe('OVERDUE');
    expect(on('2026-12-18T05:00:00.000Z')).toBeNull();
  });
});
