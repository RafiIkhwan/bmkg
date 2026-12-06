import { desc, eq } from 'drizzle-orm';
import { Hono } from 'hono';
import type { AppEnv } from '../app.ts';
import { transactions } from '../db/schema.ts';
import { balanceTotals, cashflow, monthlySurplus, pocketJson, visiblePockets } from '../lib/finance.ts';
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
    const [totals, flow, surplus, list, recent, pending] = await Promise.all([
      balanceTotals(db, userId),
      cashflow(db, userId, start, end),
      monthlySurplus(db, userId, now),
      visiblePockets(db, userId),
      db
        .select()
        .from(transactions)
        .where(eq(transactions.userId, userId))
        .orderBy(desc(transactions.transactedAt), desc(transactions.id))
        .limit(5),
      pendingCount(db, userId),
    ]);
    const priority = list.find((p) => p.isPriority && p.kind === 'goal' && p.status === 'active');

    return c.json({
      totalBalance: fromCents(totals.total),
      allocated: fromCents(totals.allocated),
      // Saldo Bebas Belanja = Total Saldo Nyata - Total Dana Teralokasi
      freeBalance: fromCents(totals.total - totals.allocated),
      cashflow: { from: start, to: end, income: fromCents(flow.income), expense: fromCents(flow.expense) },
      // For the client-side Spending Impact preview (SCR-03); null when there is no basis yet.
      monthlySurplus: surplus.cents === null ? null : fromCents(surplus.cents),
      surplusSource: surplus.source,
      priorityGoal: priority ? pocketJson(priority, surplus.cents, now) : null,
      recentTransactions: recent.map(toJson),
      // FR-005 badge and "N transaksi menunggu ditinjau" card on SCR-02.
      pendingInboxCount: pending,
    });
  });
