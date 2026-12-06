import { zValidator } from '@hono/zod-validator';
import { and, desc, eq, gt, gte, lt, or, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import { categories, transactions } from '../db/schema.ts';
import { addDays, jakartaDate, jakartaStart, periodDates } from '../lib/calendar.ts';
import { cashflow, monthlySurplus } from '../lib/finance.ts';
import { validationHook } from '../lib/http.ts';
import { fromCents, toCents } from '../lib/ledger.ts';
import { requireAuth } from '../middleware/auth.ts';

const cashflowQuery = z
  .object({
    period: z.enum(['week', 'month', '3months', 'custom'], 'Periode tidak valid.').default('month'),
    from: z.iso.date('Tanggal awal tidak valid.').optional(),
    to: z.iso.date('Tanggal akhir tidak valid.').optional(),
  })
  .refine((q) => q.period !== 'custom' || (q.from && q.to), 'Pilih tanggal awal dan akhir.')
  .refine((q) => !q.from || !q.to || q.from <= q.to, 'Tanggal akhir tidak boleh sebelum tanggal awal.');

export const reportRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  // FR-009. Transfers are neither income nor expense; only their admin fee is spending, under the
  // transfer's own category (the default "Biaya Admin").
  .get('/cashflow', zValidator('query', cashflowQuery, validationHook), async (c) => {
    const { db, userId } = c.var;
    const q = c.req.valid('query');
    const now = new Date();
    const { from, to } = q.period === 'custom' ? { from: q.from!, to: q.to! } : periodDates(q.period, jakartaDate(now));
    const start = jakartaStart(from);
    const end = jakartaStart(addDays(to, 1));

    const spent = sql<string>`SUM(CASE WHEN ${transactions.type} = 'expense' THEN ${transactions.amount} ELSE ${transactions.adminFee} END)`;
    const [flow, byCategory, surplus] = await Promise.all([
      cashflow(db, userId, start, end),
      db
        .select({ categoryId: transactions.categoryId, name: categories.name, icon: categories.icon, amount: spent })
        .from(transactions)
        .leftJoin(categories, eq(categories.id, transactions.categoryId))
        .where(
          and(
            eq(transactions.userId, userId),
            gte(transactions.transactedAt, start),
            lt(transactions.transactedAt, end),
            or(eq(transactions.type, 'expense'), and(eq(transactions.type, 'transfer'), gt(transactions.adminFee, '0')))!,
          ),
        )
        .groupBy(transactions.categoryId, categories.name, categories.icon)
        .orderBy(desc(spent)),
      monthlySurplus(db, userId, now),
    ]);

    return c.json({
      period: { from, to },
      income: fromCents(flow.income),
      expense: fromCents(flow.expense),
      netSurplus: fromCents(flow.income - flow.expense),
      // The same average the Goal estimates use (FR-004), so the screen and the estimates agree.
      monthlySurplus: surplus.cents === null ? null : fromCents(surplus.cents),
      surplusSource: surplus.source,
      categories: byCategory.map((k) => ({
        categoryId: k.categoryId,
        name: k.name ?? 'Tanpa kategori',
        icon: k.icon ?? 'lainnya',
        amount: fromCents(toCents(String(k.amount))),
      })),
    });
  });
