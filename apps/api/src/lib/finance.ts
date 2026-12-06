import { and, eq, gte, lt, min, ne, sql, type SQL } from 'drizzle-orm';
import type { Db, Tx } from '../db/client.ts';
import { accounts, pockets, transactions, users } from '../db/schema.ts';
import { DAY_MS, estimateGoal, monthlyAverage, toCents } from './ledger.ts';

type Q = Db | Tx;

// mysql2 returns SUMs as strings (or numbers for COALESCE literals); normalise through cents.
const cents = (v: unknown) => toCents(String(v));

/** Total Saldo Nyata (active accounts) and Total Dana Teralokasi, in cents. */
export async function balanceTotals(q: Q, userId: number) {
  const [{ total }] = await q
    .select({ total: sql<string>`COALESCE(SUM(${accounts.balance}), 0.00)` })
    .from(accounts)
    .where(and(eq(accounts.userId, userId), eq(accounts.isArchived, false)));
  // Archived pockets are always empty, so summing every pocket is exact.
  const [{ allocated }] = await q
    .select({ allocated: sql<string>`COALESCE(SUM(${pockets.allocatedAmount}), 0.00)` })
    .from(pockets)
    .where(eq(pockets.userId, userId));
  return { total: cents(total), allocated: cents(allocated) };
}

/**
 * Income and expense in [from, to). Transfers are neither; only their admin fee is an expense.
 */
export async function cashflow(q: Q, userId: number, from: Date, to?: Date) {
  const where: SQL[] = [eq(transactions.userId, userId), gte(transactions.transactedAt, from)];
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
    .where(eq(transactions.userId, userId));
  if (!first || now.getTime() - first.getTime() < 30 * DAY_MS) {
    return { cents: monthlySavingTarget ? toCents(monthlySavingTarget) : null, source: monthlySavingTarget ? 'target' : null, monthlySavingTarget };
  }
  const start = new Date(Math.max(now.getTime() - 90 * DAY_MS, first.getTime()));
  const { income, expense } = await cashflow(q, userId, start);
  return { cents: monthlyAverage(income - expense, now.getTime() - start.getTime()), source: 'history', monthlySavingTarget };
}

export function pocketJson(p: typeof pockets.$inferSelect, surplus: bigint | null, now: Date) {
  return {
    id: p.id,
    name: p.name,
    kind: p.kind,
    allocatedAmount: p.allocatedAmount,
    targetAmount: p.targetAmount,
    targetDate: p.targetDate,
    isPriority: p.isPriority,
    status: p.status,
    createdAt: p.createdAt,
    // Only active goals move toward a target; plain pockets and finished goals have no estimate.
    estimate:
      p.kind === 'goal' && p.status === 'active' && p.targetAmount
        ? estimateGoal({ allocated: p.allocatedAmount, target: p.targetAmount, targetDate: p.targetDate }, surplus, now)
        : null,
  };
}

/** Non-archived pockets, priority first, then active before completed, newest first. */
export const visiblePockets = (q: Q, userId: number) =>
  q
    .select()
    .from(pockets)
    .where(and(eq(pockets.userId, userId), ne(pockets.status, 'archived')))
    .orderBy(sql`${pockets.isPriority} DESC`, sql`${pockets.status} = 'completed'`, sql`${pockets.createdAt} DESC`, sql`${pockets.id} DESC`);
