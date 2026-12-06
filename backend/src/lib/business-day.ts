// Tanzania observes UTC+03:00 year-round. Validate the civil date before applying its offset.
const EAT_OFFSET_MS = 3 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;

export function businessDayLabel(date: Date): string {
  return new Date(date.getTime() + EAT_OFFSET_MS).toISOString().slice(0, 10);
}

export function businessDayRange(day: string): { dayStart: Date; dayEnd: Date } | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day)) return null;
  const utcMidnight = new Date(day + 'T00:00:00Z');
  if (!Number.isFinite(utcMidnight.getTime()) || utcMidnight.toISOString().slice(0, 10) !== day) return null;
  const dayStart = new Date(utcMidnight.getTime() - EAT_OFFSET_MS);
  return { dayStart, dayEnd: new Date(dayStart.getTime() + DAY_MS) };
}
