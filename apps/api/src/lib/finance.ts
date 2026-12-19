import { and, asc, desc, eq, gt, gte, inArray, lt, min, ne, or, sql, type SQL } from 'drizzle-orm';
import type { Db, Tx } from '../db/client.ts';
import { accounts, pocketAccounts, pockets, transactions, users } from '../db/schema.ts';
import { DAY_MS, estimateGoal, fromCents, monthlyAverage, toCents } from './ledger.ts';

type Q = Db | Tx;

// mysql2 returns SUMs as strings (or numbers for COALESCE literals); normalise through cents.
const cents = (v: unknown) => toCents(String(v));

/** Total real balance (active accounts) and total allocated funds (allocation rows), in cents. */
export async function balanceTotals(q: Q, userId: number) {
  const [{ total }] = await q
    .select({ total: sql<string>`COALESCE(SUM(${accounts.balance}), 0.00)` })
    .from(accounts)
    .where(and(eq(accounts.userId, userId), eq(accounts.isArchived, false)));
  // The allocation rows are the source of truth, never the stored pockets.allocated_amount
  // cache: a manually desynced total must not move free balance. A row counts for a user
  // when either side is theirs: their pocket (including a quarantined row pointing at
  // another user's account, as in the pocket list) or their account (including a
  // quarantined row from another user's pocket, as in the account list and its guards).
  // Counting only the pocket side made dashboard/summary freeBalance disagree with
  // GET /accounts for the wallet owner holding a quarantined row. Left joins keep a row
  // whose other side is missing (manual orphan) counted for the side that still exists;
  // a row owned on both sides still appears once, so it is never double-counted.
  const [{ allocated }] = await q
    .select({ allocated: sql<string>`COALESCE(SUM(${pocketAccounts.allocatedAmount}), 0.00)` })
    .from(pocketAccounts)
    .leftJoin(pockets, eq(pockets.id, pocketAccounts.pocketId))
    .leftJoin(accounts, eq(accounts.id, pocketAccounts.accountId))
    .where(or(eq(pockets.userId, userId), eq(accounts.userId, userId)));
  return { total: cents(total), allocated: cents(allocated) };
}

/**
 * Income and expense in [from, to). Transfers are neither; only their admin fee is an expense.
 */
export async function cashflow(q: Q, userId: number, from: Date, to?: Date) {
  // Balance adjustments move the ledger but are neither income nor spending.
  const where: SQL[] = [eq(transactions.userId, userId), ne(transactions.source, 'adjustment'), gte(transactions.transactedAt, from)];
  if (to) where.push(lt(transactions.transactedAt, to));
  const [flow] = await q
    .select({
      income: sql<string>`COALESCE(SUM(CASE WHEN ${transactions.type} = 'income' THEN ${transactions.amount} ELSE 0 END), 0.00)`,
      expense: sql<string>`COALESCE(SUM(CASE WHEN ${transactions.type} = 'expense' THEN ${transactions.amount} WHEN ${transactions.type} = 'transfer' THEN ${transactions.adminFee} ELSE 0 END), 0.00)`,
    })
    .from(transactions)
    .where(and(...where));
  return { income: cents(flow.income), expense: cents(flow.expense) };
}

export type Surplus = { cents: bigint | null; source: 'history' | 'target' | null; monthlySavingTarget: string | null };

/**
 * FR-004: average monthly surplus over the last 3 months. With under 30 days of history it
 * falls back to the user's monthly saving target (null when that is not set either).
 */
export async function monthlySurplus(q: Q, userId: number, now: Date): Promise<Surplus> {
  const [user] = await q.select({ target: users.monthlySavingTarget }).from(users).where(eq(users.id, userId));
  const monthlySavingTarget = user?.target ?? null;
  const [{ first }] = await q
    .select({ first: min(transactions.transactedAt) })
    .from(transactions)
    .where(and(eq(transactions.userId, userId), ne(transactions.source, 'adjustment')));
  if (!first || now.getTime() - first.getTime() < 30 * DAY_MS) {
    return { cents: monthlySavingTarget ? toCents(monthlySavingTarget) : null, source: monthlySavingTarget ? 'target' : null, monthlySavingTarget };
  }
  const start = new Date(Math.max(now.getTime() - 90 * DAY_MS, first.getTime()));
  const { income, expense } = await cashflow(q, userId, start);
  return { cents: monthlyAverage(income - expense, now.getTime() - start.getTime()), source: 'history', monthlySavingTarget };
}

export type PocketAccountJson = { accountId: number; accountName: string; allocatedAmount: string };

export function pocketJson(p: typeof pockets.$inferSelect, surplus: bigint | null, now: Date, pocketAccountsList: PocketAccountJson[] = []) {
  // Derived from the allocation rows (the accounts list), not the stored cache column, so
  // a desynced pockets.allocated_amount never disagrees with its own breakdown or estimate.
  const allocatedCents = pocketAccountsList.reduce((sum, a) => sum + toCents(a.allocatedAmount), 0n);
  return {
    id: p.id,
    name: p.name,
    kind: p.kind,
    allocatedAmount: fromCents(allocatedCents),
    targetAmount: p.targetAmount === null ? null : fromCents(toCents(p.targetAmount)),
    monthlyTarget: p.monthlyTarget === null ? null : fromCents(toCents(p.monthlyTarget)),
    targetDate: p.targetDate,
    isPriority: p.isPriority,
    status: p.status,
    lockedAt: p.lockedAt,
    accounts: pocketAccountsList,
    createdAt: p.createdAt,
    // Only active goals move toward a target; plain pockets and finished/locked goals have no estimate.
    estimate:
      p.kind === 'goal' && p.status === 'active' && !p.lockedAt && p.targetAmount
        ? estimateGoal(
            { allocated: fromCents(allocatedCents), target: p.targetAmount, monthlyTarget: p.monthlyTarget, targetDate: p.targetDate },
            surplus,
            now,
          )
        : null,
  };
}

/** Every status for GET /pockets: active, then completed, then archived; priority/newest inside a group. */
export const allPockets = (q: Q, userId: number) =>
  q
    .select()
    .from(pockets)
    .where(eq(pockets.userId, userId))
    .orderBy(
      sql`CASE ${pockets.status} WHEN 'active' THEN 0 WHEN 'completed' THEN 1 ELSE 2 END`,
      desc(pockets.isPriority),
      desc(pockets.createdAt),
      desc(pockets.id),
    );

/** Only active pockets/goals, for the dashboard. */
export const activePockets = (q: Q, userId: number) =>
  q
    .select()
    .from(pockets)
    .where(and(eq(pockets.userId, userId), eq(pockets.status, 'active')))
    .orderBy(desc(pockets.isPriority), desc(pockets.createdAt), desc(pockets.id));

/**
 * pocketId -> positive allocation rows, largest first. The account join is user-bound
 * (defense in depth) so a foreign account name can never leak. An anomalous row pointing
 * at another user's account is aggregated into one placeholder entry (accountId -1, no
 * identifying detail) so the breakdown still sums to the pocket total and the amount is
 * neither hidden nor attributed to the other user.
 */
export async function pocketAccountMap(q: Q, userId: number, pocketIds?: number[]): Promise<Map<number, PocketAccountJson[]>> {
  const out = new Map<number, PocketAccountJson[]>();
  if (pocketIds && pocketIds.length === 0) return out;
  const where: SQL[] = [eq(pockets.userId, userId), gt(pocketAccounts.allocatedAmount, '0')];
  if (pocketIds) where.push(inArray(pocketAccounts.pocketId, pocketIds));
  const rows = await q
    .select({
      pocketId: pocketAccounts.pocketId,
      accountId: accounts.id,
      accountName: accounts.name,
      allocatedAmount: pocketAccounts.allocatedAmount,
    })
    .from(pocketAccounts)
    .innerJoin(pockets, eq(pockets.id, pocketAccounts.pocketId))
    .leftJoin(accounts, and(eq(accounts.id, pocketAccounts.accountId), eq(accounts.userId, userId)))
    .where(and(...where))
    .orderBy(desc(pocketAccounts.allocatedAmount), asc(pocketAccounts.accountId));
  const foreign = new Map<number, bigint>();
  for (const r of rows) {
    if (r.accountId === null || r.accountName === null) {
      foreign.set(r.pocketId, (foreign.get(r.pocketId) ?? 0n) + toCents(r.allocatedAmount));
      continue;
    }
    const list = out.get(r.pocketId) ?? [];
    list.push({ accountId: r.accountId, accountName: r.accountName, allocatedAmount: fromCents(toCents(r.allocatedAmount)) });
    out.set(r.pocketId, list);
  }
  for (const [pocketId, cents] of foreign) {
    const list = out.get(pocketId) ?? [];
    list.push({ accountId: -1, accountName: 'Dompet tidak tersedia', allocatedAmount: fromCents(cents) });
    list.sort((a, b) => {
      const byAmount = toCents(b.allocatedAmount) > toCents(a.allocatedAmount) ? 1 : toCents(b.allocatedAmount) < toCents(a.allocatedAmount) ? -1 : 0;
      return byAmount !== 0 ? byAmount : a.accountId - b.accountId;
    });
    out.set(pocketId, list);
  }
  return out;
}

export type AccountPocketJson = { id: number; name: string; kind: 'pocket' | 'goal'; allocatedAmount: string };

/**
 * accountId -> total allocated cents plus its positive pockets, largest first. One query.
 * An anomalous row from another user's pocket still counts in this account's allocated
 * total (so unallocatedAmount and the archive/delete guard agree with the display), but
 * the pocket itself is shown only as an aggregated placeholder (id -1, no name/kind leak).
 */
export async function accountAllocationMap(
  q: Q,
  userId: number,
): Promise<Map<number, { allocatedCents: bigint; pockets: AccountPocketJson[] }>> {
  const out = new Map<number, { allocatedCents: bigint; pockets: AccountPocketJson[] }>();
  const rows = await q
    .select({
      accountId: pocketAccounts.accountId,
      pocketId: pockets.id,
      name: pockets.name,
      kind: pockets.kind,
      allocatedAmount: pocketAccounts.allocatedAmount,
    })
    .from(pocketAccounts)
    .innerJoin(accounts, and(eq(accounts.id, pocketAccounts.accountId), eq(accounts.userId, userId)))
    .leftJoin(pockets, and(eq(pockets.id, pocketAccounts.pocketId), eq(pockets.userId, userId)))
    .where(gt(pocketAccounts.allocatedAmount, '0'))
    .orderBy(desc(pocketAccounts.allocatedAmount), asc(pocketAccounts.pocketId));
  const foreign = new Map<number, bigint>();
  for (const r of rows) {
    const entry = out.get(r.accountId) ?? { allocatedCents: 0n, pockets: [] };
    entry.allocatedCents += toCents(r.allocatedAmount);
    if (r.pocketId === null || r.name === null || r.kind === null) {
      foreign.set(r.accountId, (foreign.get(r.accountId) ?? 0n) + toCents(r.allocatedAmount));
    } else {
      entry.pockets.push({ id: r.pocketId, name: r.name, kind: r.kind, allocatedAmount: fromCents(toCents(r.allocatedAmount)) });
    }
    out.set(r.accountId, entry);
  }
  for (const [accountId, cents] of foreign) {
    const entry = out.get(accountId)!;
    entry.pockets.push({ id: -1, name: 'Kantong tidak tersedia', kind: 'pocket', allocatedAmount: fromCents(cents) });
    entry.pockets.sort((a, b) => {
      const byAmount = toCents(b.allocatedAmount) > toCents(a.allocatedAmount) ? 1 : toCents(b.allocatedAmount) < toCents(a.allocatedAmount) ? -1 : 0;
      return byAmount !== 0 ? byAmount : a.id - b.id;
    });
  }
  return out;
}
