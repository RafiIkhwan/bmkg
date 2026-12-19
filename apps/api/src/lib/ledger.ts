import { addMonthsClamped } from './calendar.ts';

// Pure balance math. Money is a DECIMAL(15,2) string at the edges and BigInt cents inside,
// so no value ever passes through a float.

export type TxType = 'income' | 'expense' | 'transfer';

export type BalanceEffect = {
  type: TxType;
  accountId: number;
  destinationAccountId: number | null;
  amount: string;
  adminFee: string;
};

const LIMIT = 10n ** 15n; // DECIMAL(15,2) holds |cents| < 10^15

export function toCents(decimal: string): bigint {
  const m = /^(-)?(\d+)(?:\.(\d{1,2}))?$/.exec(decimal.trim());
  if (!m) throw new Error(`invalid decimal: ${decimal}`);
  const cents = BigInt(m[2]) * 100n + BigInt((m[3] ?? '').padEnd(2, '0'));
  return m[1] ? -cents : cents;
}

export function fromCents(cents: bigint): string {
  const abs = cents < 0n ? -cents : cents;
  return `${cents < 0n ? '-' : ''}${abs / 100n}.${String(abs % 100n).padStart(2, '0')}`;
}

export const fitsDecimal15 = (cents: bigint) => cents > -LIMIT && cents < LIMIT;

/** Per-account balance change caused by one transaction (FR-003). */
export function balanceEffects(t: BalanceEffect): Map<number, bigint> {
  const out = new Map<number, bigint>();
  const add = (id: number, d: bigint) => out.set(id, (out.get(id) ?? 0n) + d);
  const amount = toCents(t.amount);
  if (t.type === 'income') add(t.accountId, amount);
  else if (t.type === 'expense') add(t.accountId, -amount);
  else {
    // Transfer: source pays amount + admin fee, destination receives amount.
    add(t.accountId, -(amount + toCents(t.adminFee)));
    add(t.destinationAccountId!, amount);
  }
  return out;
}

/** Net change for an edit: undo `before` (if any), then apply `after` (if any). */
export function netEffects(before: BalanceEffect | null, after: BalanceEffect | null): Map<number, bigint> {
  const out = new Map<number, bigint>();
  if (before) for (const [id, d] of balanceEffects(before)) out.set(id, (out.get(id) ?? 0n) - d);
  if (after) for (const [id, d] of balanceEffects(after)) out.set(id, (out.get(id) ?? 0n) + d);
  return out;
}

const JAKARTA_OFFSET_MS = 7 * 3_600_000; // Asia/Jakarta is UTC+7 with no DST

/** year * 12 + month (0-based) of `d` on the Asia/Jakarta calendar. */
export function jakartaMonthIndex(d: Date): number {
  const local = new Date(d.getTime() + JAKARTA_OFFSET_MS);
  return local.getUTCFullYear() * 12 + local.getUTCMonth();
}

const monthKey = (index: number) => `${String(Math.floor(index / 12)).padStart(4, '0')}-${String((index % 12) + 1).padStart(2, '0')}`;
const ceilDiv = (a: bigint, b: bigint) => (a + b - 1n) / b; // a >= 0, b > 0

export const DAY_MS = 86_400_000;
const MONTH_MS = 30 * DAY_MS;
// Beyond this the estimate is meaningless ("reached in year 2140"), so it reads as "insufficient surplus".
const MAX_ESTIMATE_MONTHS = 1200;

/** Net cashflow over a window, scaled to a 30-day month. Truncates toward zero. */
export function monthlyAverage(netCents: bigint, windowMs: number): bigint {
  return (netCents * BigInt(MONTH_MS)) / BigInt(Math.max(Math.round(windowMs), DAY_MS));
}

export type GoalEstimate = {
  status: 'reached' | 'estimated' | 'insufficient' | 'no_data';
  basis: 'monthlyTarget' | 'targetDate';
  months: number | null;
  /** "2027-08": the Asia/Jakarta month the goal is reached. */
  reachMonth: string | null;
  requiredMonthly: string | null;
  exceedsSurplus: boolean;
};

/**
 * Auto target date from a monthly target: ceil(remaining / monthlyTarget) calendar months
 * from today (Jakarta), clamped. Null when that exceeds the meaningful estimate horizon.
 */
export function computeTargetDateFromMonthly(
  goal: { allocated: string; target: string; monthlyTarget: string },
  todayJakarta: string,
): { months: number; targetDate: string } | null {
  const remaining = toCents(goal.target) - toCents(goal.allocated);
  const monthly = toCents(goal.monthlyTarget);
  const months = remaining <= 0n ? 0n : ceilDiv(remaining, monthly);
  if (months > BigInt(MAX_ESTIMATE_MONTHS)) return null;
  return { months: Number(months), targetDate: addMonthsClamped(todayJakarta, Number(months)) };
}

/**
 * Goal estimate, three conditions: a monthly target (date locked to it), else a manual target
 * date, else no estimate at all. `monthlySurplus` only drives the non-blocking exceedsSurplus
 * warning; it never determines the estimate itself.
 */
export function estimateGoal(
  goal: { allocated: string; target: string; monthlyTarget: string | null; targetDate: string | null },
  monthlySurplus: bigint | null,
  now: Date,
): GoalEstimate | null {
  const remaining = toCents(goal.target) - toCents(goal.allocated);
  const thisMonth = jakartaMonthIndex(now);
  const exceeds = (requiredCents: bigint) => monthlySurplus !== null && requiredCents > monthlySurplus;

  if (goal.monthlyTarget && toCents(goal.monthlyTarget) > 0n) {
    const monthly = toCents(goal.monthlyTarget);
    const requiredMonthly = fromCents(monthly);
    if (remaining <= 0n) {
      return { status: 'reached', basis: 'monthlyTarget', months: 0, reachMonth: monthKey(thisMonth), requiredMonthly: null, exceedsSurplus: false };
    }
    const months = ceilDiv(remaining, monthly);
    if (months > BigInt(MAX_ESTIMATE_MONTHS)) {
      return { status: 'insufficient', basis: 'monthlyTarget', months: null, reachMonth: null, requiredMonthly, exceedsSurplus: exceeds(monthly) };
    }
    return {
      status: 'estimated',
      basis: 'monthlyTarget',
      months: Number(months),
      reachMonth: monthKey(thisMonth + Number(months)),
      requiredMonthly,
      exceedsSurplus: exceeds(monthly),
    };
  }

  if (!goal.targetDate) return null;
  if (remaining <= 0n) {
    return { status: 'reached', basis: 'targetDate', months: 0, reachMonth: monthKey(thisMonth), requiredMonthly: null, exceedsSurplus: false };
  }
  const [y, m] = goal.targetDate.split('-').map(Number);
  const months = Math.max(0, y * 12 + (m - 1) - thisMonth);
  // Whole-Rupiah monthly need, rounded up, over at least one month.
  const requiredCents = ceilDiv(remaining, BigInt(Math.max(1, months)) * 100n) * 100n;
  return {
    status: 'estimated',
    basis: 'targetDate',
    months,
    reachMonth: goal.targetDate.slice(0, 7),
    requiredMonthly: fromCents(requiredCents),
    exceedsSurplus: exceeds(requiredCents),
  };
}

/** [start, end) in UTC of the Asia/Jakarta calendar month containing `now`. */
export function jakartaMonthRange(now: Date): { start: Date; end: Date } {
  const local = new Date(now.getTime() + JAKARTA_OFFSET_MS);
  const y = local.getUTCFullYear();
  const m = local.getUTCMonth();
  return {
    start: new Date(Date.UTC(y, m, 1) - JAKARTA_OFFSET_MS),
    end: new Date(Date.UTC(y, m + 1, 1) - JAKARTA_OFFSET_MS),
  };
}
