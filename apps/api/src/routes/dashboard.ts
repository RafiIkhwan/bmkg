import { and, asc, desc, eq, isNull } from 'drizzle-orm';
import { Hono } from 'hono';
import type { AppEnv } from '../app.ts';
import { pockets, transactions } from '../db/schema.ts';
import { balanceTotals, cashflow, monthlySurplus, pocketAccountMap, pocketJson } from '../lib/finance.ts';
import { pendingCount } from '../lib/inbox.ts';
import { fromCents, jakartaMonthRange } from '../lib/ledger.ts';
import { requireAuth } from '../middleware/auth.ts';
import { toJson } from './transactions.ts';

export const dashboardRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/summary', async (c) => {
    const { db, userId } = c.var;
    const now = new Date();
    // Cashflow for the current Asia/Jakarta month.
    const { start, end } = jakartaMonthRange(now);
    const [totals, flow, surplus, goals, recent, pending] = await Promise.all([
      balanceTotals(db, userId),
      cashflow(db, userId, start, end),
      monthlySurplus(db, userId, now),
      // Priority goal first, else the earliest-created active goal as fallback.
      db
        .select()
        .from(pockets)
        .where(and(eq(pockets.userId, userId), eq(pockets.kind, 'goal'), eq(pockets.status, 'active'), isNull(pockets.lockedAt)))
        .orderBy(desc(pockets.isPriority), asc(pockets.createdAt), asc(pockets.id))
        .limit(1),
      db
        .select()
        .from(transactions)
        .where(eq(transactions.userId, userId))
        .orderBy(desc(transactions.transactedAt), desc(transactions.id))
        .limit(5),
      pendingCount(db, userId),
    ]);
    const priority = goals[0];
    const priorityAccounts = priority ? (await pocketAccountMap(db, userId, [priority.id])).get(priority.id) ?? [] : [];

    return c.json({
      totalBalance: fromCents(totals.total),
      allocated: fromCents(totals.allocated),
      // Free-to-spend balance = total real balance - total allocated funds
      freeBalance: fromCents(totals.total - totals.allocated),
      cashflow: { from: start, to: end, income: fromCents(flow.income), expense: fromCents(flow.expense) },
      // For the client-side Spending Impact preview (SCR-03); null when there is no basis yet.
      monthlySurplus: surplus.cents === null ? null : fromCents(surplus.cents),
      surplusSource: surplus.source,
      priorityGoal: priority ? pocketJson(priority, surplus.cents, now, priorityAccounts) : null,
      recentTransactions: recent.map(toJson),
      // FR-005 badge and "N transaksi menunggu ditinjau" card on SCR-02.
      pendingInboxCount: pending,
    });
  });
