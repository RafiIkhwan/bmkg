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
  // Date.UTC maps years 0-99 onto 1900-1999; setUTCFullYear keeps e.g. 0099 in year 99,
  // so diffDays/addDays stay exact across the year-100 boundary.
  const at = new Date(0);
  at.setUTCFullYear(y, m - 1, d);
  return at.getTime();
};

export const dayOfMonth = (date: string) => Number(date.slice(8, 10));
const daysInMonth = (y: number, m: number) => {
  // m is 1-based; day 0 of month m+1 is the last day of month m. setUTCFullYear avoids
  // the Date.UTC 0-99 -> 1900-1999 mapping for years below 100.
  const at = new Date(0);
  at.setUTCFullYear(y, m, 0);
  return at.getUTCDate();
};

/** Today's date in Asia/Jakarta. */
export const jakartaDate = (now: Date) => fromUtcMs(now.getTime() + JAKARTA_OFFSET_MS);

/** "2026-12-12T14:32:05+07:00" - the instant on the Asia/Jakarta clock, offset included. */
export function jakartaIso(at: Date): string {
  const d = new Date(at.getTime() + JAKARTA_OFFSET_MS);
  return `${fromUtcMs(d.getTime())}T${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}:${pad(d.getUTCSeconds())}+07:00`;
}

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

export type Period = 'week' | 'month' | '3months' | 'year';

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
  if (period === 'year') return { from: `${pad(y, 4)}-01-01`, to: `${pad(y, 4)}-12-31` };
  const startIndex = y * 12 + (m - 1) - 2;
  return { from: `${pad(Math.floor(startIndex / 12), 4)}-${pad((startIndex % 12) + 1)}-01`, to: endOfMonth };
}

/** Calendar-day difference `to - from` (may be negative), from ISO dates only. */
export const diffDays = (from: string, to: string) => Math.round((toUtcMs(to) - toUtcMs(from)) / DAY_MS);

/**
 * Dates the API accepts in report/filter queries: years 0001-9999. Year 0000 would push the
 * Jakarta start instant into year -1, which MySQL DATETIME comparisons silently turn into
 * NULL (empty results instead of an error); 9999-12-31 stays valid because its exclusive
 * Jakarta end is 9999-12-31T17:00Z, still inside the DATETIME range.
 */
export const isSupportedDate = (date: string) => {
  const year = Number(date.slice(0, 4));
  return year >= 1 && year <= 9999;
};

/** Adds calendar months once from the origin date, clamping the day to the target month's end. */
export function addMonthsClamped(date: string, months: number): string {
  const y = Number(date.slice(0, 4));
  const m = Number(date.slice(5, 7));
  const d = Number(date.slice(8, 10));
  const index = y * 12 + (m - 1) + months;
  const ty = Math.floor(index / 12);
  const tm = (index % 12) + 1;
  return `${pad(ty, 4)}-${pad(tm)}-${pad(Math.min(d, daysInMonth(ty, tm)))}`;
}

export type TrendGranularity = 'day' | 'week' | 'month';
export type TrendBucket = { key: string; label: string; rangeLabel: string; from: string; to: string };

const MONTH_SHORT = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
const DAY_SHORT = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

const monthShort = (date: string) => MONTH_SHORT[Number(date.slice(5, 7)) - 1];
const dayNum = (date: string) => Number(date.slice(8, 10));

function rangeLabel(from: string, to: string): string {
  if (from === to) return `${dayNum(from)} ${monthShort(from)} ${from.slice(0, 4)}`;
  if (from.slice(0, 7) === to.slice(0, 7)) return `${dayNum(from)}-${dayNum(to)} ${monthShort(from)} ${from.slice(0, 4)}`;
  if (from.slice(0, 4) === to.slice(0, 4))
    return `${dayNum(from)} ${monthShort(from)}-${dayNum(to)} ${monthShort(to)} ${from.slice(0, 4)}`;
  return `${dayNum(from)} ${monthShort(from)} ${from.slice(0, 4)}-${dayNum(to)} ${monthShort(to)} ${to.slice(0, 4)}`;
}

// Bucket loops are count-bounded, never string-compared: addDays/addMonthsClamped past
// 9999-12-31 produce 5-digit years ("10000-01-01") that sort *before* "9999-12-31", so a
// `cursor <= to` loop at the top of the supported range would never terminate.
function dayBuckets(from: string, to: string): TrendBucket[] {
  const out: TrendBucket[] = [];
  const count = diffDays(from, to) + 1;
  for (let i = 0; i < count; i++) {
    const d = addDays(from, i);
    const weekday = (new Date(toUtcMs(d)).getUTCDay() + 6) % 7; // Monday = 0
    out.push({ key: d, label: DAY_SHORT[weekday], rangeLabel: rangeLabel(d, d), from: d, to: d });
  }
  return out;
}

function monthBuckets(from: string, to: string): TrendBucket[] {
  const out: TrendBucket[] = [];
  const startIndex = Number(from.slice(0, 4)) * 12 + Number(from.slice(5, 7)) - 1;
  const endIndex = Number(to.slice(0, 4)) * 12 + Number(to.slice(5, 7)) - 1;
  for (let index = startIndex; index <= endIndex; index++) {
    const y = Math.floor(index / 12);
    const m = (index % 12) + 1;
    const cursor = `${pad(y, 4)}-${pad(m)}-01`;
    const monthEnd = `${cursor.slice(0, 8)}${pad(daysInMonth(y, m))}`;
    const bucketFrom = index === startIndex ? from : cursor;
    const bucketTo = index === endIndex ? to : monthEnd;
    const full = bucketFrom === cursor && bucketTo === monthEnd;
    out.push({
      key: cursor.slice(0, 7),
      label: monthShort(cursor),
      rangeLabel: full ? `${monthShort(cursor)} ${cursor.slice(0, 4)}` : rangeLabel(bucketFrom, bucketTo),
      from: bucketFrom,
      to: bucketTo,
    });
  }
  return out;
}

/**
 * Trend buckets for an inclusive range. The buckets are ordered, gapless, and their union is
 * exactly [from, to]. Custom granularity adapts to the inclusive day count.
 */
export function trendBuckets(
  period: Period | 'custom',
  from: string,
  to: string,
): { granularity: TrendGranularity; buckets: TrendBucket[] } {
  // Every period spans at most 366 inclusive days (a leap year, or the custom ceiling).
  // Reject anything wider here too, so no caller can make bucketing allocate unboundedly.
  const span = diffDays(from, to) + 1;
  if (span < 1 || span > 366) throw new RangeError(`trend range must be 1-366 days, got ${span}`);
  if (period === 'week') return { granularity: 'day', buckets: dayBuckets(from, to) };
  if (period === '3months' || period === 'year') return { granularity: 'month', buckets: monthBuckets(from, to) };
  if (period === 'month') {
    const buckets: TrendBucket[] = [];
    const last = dayNum(to);
    for (let start = 1, i = 1; start <= last; start += 7, i++) {
      const end = Math.min(start + 6, last);
      const bucketFrom = `${from.slice(0, 8)}${pad(start)}`;
      const bucketTo = `${from.slice(0, 8)}${pad(end)}`;
      buckets.push({
        key: `${from.slice(0, 7)}-W${i}`,
        label: `Mgg ${i}`,
        rangeLabel: rangeLabel(bucketFrom, bucketTo),
        from: bucketFrom,
        to: bucketTo,
      });
    }
    return { granularity: 'week', buckets };
  }
  const days = span;
  if (days <= 7) return { granularity: 'day', buckets: dayBuckets(from, to) };
  if (days <= 62) {
    const buckets: TrendBucket[] = [];
    for (let offset = 0, i = 1; offset < days; offset += 7, i++) {
      const cursor = addDays(from, offset);
      const bucketTo = addDays(from, Math.min(offset + 6, days - 1));
      buckets.push({ key: cursor, label: `Mgg ${i}`, rangeLabel: rangeLabel(cursor, bucketTo), from: cursor, to: bucketTo });
    }
    return { granularity: 'week', buckets };
  }
  return { granularity: 'month', buckets: monthBuckets(from, to) };
}
