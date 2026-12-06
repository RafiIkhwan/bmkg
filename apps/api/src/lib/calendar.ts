// Calendar dates ("YYYY-MM-DD") on the Asia/Jakarta calendar (UTC+7, no DST). Pure functions.

const DAY_MS = 86_400_000;
const JAKARTA_OFFSET_MS = 7 * 3_600_000;

export type Frequency = 'daily' | 'weekly' | 'monthly';

const pad = (n: number, w = 2) => String(n).padStart(w, '0');
const fromUtcMs = (ms: number) => {
  const d = new Date(ms);
  return `${pad(d.getUTCFullYear(), 4)}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
};
const toUtcMs = (date: string) => {
  const [y, m, d] = date.split('-').map(Number);
  return Date.UTC(y, m - 1, d);
};

export const dayOfMonth = (date: string) => Number(date.slice(8, 10));
const daysInMonth = (y: number, m: number) => new Date(Date.UTC(y, m, 0)).getUTCDate(); // m is 1-based

/** Today's date in Asia/Jakarta. */
export const jakartaDate = (now: Date) => fromUtcMs(now.getTime() + JAKARTA_OFFSET_MS);

/** The UTC instant at which `date` starts in Asia/Jakarta. */
export const jakartaStart = (date: string) => new Date(toUtcMs(date) - JAKARTA_OFFSET_MS);

export const addDays = (date: string, n: number) => fromUtcMs(toUtcMs(date) + n * DAY_MS);

/**
 * The cycle after `date`. Monthly keeps `anchorDay`: day 31 falls on 28/29 Feb and 30 Apr,
 * then returns to 31 in 31-day months.
 */
export function nextOccurrence(date: string, frequency: Frequency, anchorDay: number): string {
  if (frequency === 'daily') return addDays(date, 1);
  if (frequency === 'weekly') return addDays(date, 7);
  let y = Number(date.slice(0, 4));
  let m = Number(date.slice(5, 7)) + 1;
  if (m > 12) {
    y += 1;
    m = 1;
  }
  return `${pad(y, 4)}-${pad(m)}-${pad(Math.min(anchorDay, daysInMonth(y, m)))}`;
}

/** First cycle on or after `today`, starting from `date` (used when a paused schedule resumes). */
export function firstOnOrAfter(date: string, frequency: Frequency, anchorDay: number, today: string): string {
  let d = date;
  // ISO dates compare correctly as strings. Bounded: ~27 years of daily cycles.
  for (let i = 0; d < today && i < 10_000; i++) d = nextOccurrence(d, frequency, anchorDay);
  return d;
}

export type Period = 'week' | 'month' | '3months';

/** Inclusive Jakarta dates for a report period: week starts Monday; 3months = this month and the 2 before. */
export function periodDates(period: Period, today: string): { from: string; to: string } {
  const y = Number(today.slice(0, 4));
  const m = Number(today.slice(5, 7));
  const endOfMonth = `${today.slice(0, 8)}${pad(daysInMonth(y, m))}`;
  if (period === 'week') {
    const weekday = (new Date(toUtcMs(today)).getUTCDay() + 6) % 7; // Monday = 0
    const from = addDays(today, -weekday);
    return { from, to: addDays(from, 6) };
  }
  if (period === 'month') return { from: `${today.slice(0, 8)}01`, to: endOfMonth };
  const startIndex = y * 12 + (m - 1) - 2;
  return { from: `${pad(Math.floor(startIndex / 12), 4)}-${pad((startIndex % 12) + 1)}-01`, to: endOfMonth };
}
