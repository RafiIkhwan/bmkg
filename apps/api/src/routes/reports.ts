import { zValidator } from '@hono/zod-validator';
import { and, desc, eq, gt, gte, like, lt, ne, or, sql, type SQL } from 'drizzle-orm';
import { alias } from 'drizzle-orm/mysql-core';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import { accounts, categories, transactions } from '../db/schema.ts';
import { addDays, diffDays, isSupportedDate, jakartaDate, jakartaIso, jakartaStart, periodDates, trendBuckets } from '../lib/calendar.ts';
import { cashflow, monthlySurplus } from '../lib/finance.ts';
import { ApiError, textSchema, validationHook, strictUrlEncoding } from '../lib/http.ts';
import { fromCents, toCents } from '../lib/ledger.ts';
import { csvRow } from '../lib/csv.ts';
import { requireAuth } from '../middleware/auth.ts';

const CUSTOM_LIMIT_MESSAGE = 'Rentang kustom maksimal 366 hari. Persempit tanggal awal atau akhir, lalu coba lagi.';
const DATE_RANGE_MESSAGE = 'Tanggal di luar rentang yang didukung. Pakai tahun 0001 sampai 9999, lalu coba lagi.';
const withinCustomLimit = (q: { period: string; from?: string; to?: string }) =>
  q.period !== 'custom' || !q.from || !q.to || diffDays(q.from, q.to) <= 365;

const cashflowQuery = z
  .object({
    period: z.enum(['week', 'month', '3months', 'year', 'custom'], 'Periode tidak valid.').default('month'),
    from: z.iso.date('Tanggal awal tidak valid.').optional(),
    to: z.iso.date('Tanggal akhir tidak valid.').optional(),
  })
  .refine((q) => q.period !== 'custom' || (q.from && q.to), 'Pilih tanggal awal dan akhir.')
  .refine((q) => !q.from || !q.to || q.from <= q.to, 'Tanggal akhir tidak boleh sebelum tanggal awal.')
  .refine(withinCustomLimit, { message: CUSTOM_LIMIT_MESSAGE, path: ['to'] })
  .refine((q) => !q.from || isSupportedDate(q.from), { message: DATE_RANGE_MESSAGE, path: ['from'] })
  .refine((q) => !q.to || isSupportedDate(q.to), { message: DATE_RANGE_MESSAGE, path: ['to'] });

const trendQuery = z
  .object({
    period: z.enum(['week', 'month', '3months', 'year', 'custom'], 'Periode tidak valid.').default('month'),
    from: z.iso.date('Tanggal awal tidak valid.').optional(),
    to: z.iso.date('Tanggal akhir tidak valid.').optional(),
  })
  .superRefine((q, ctx) => {
    if (q.period !== 'custom' && (q.from || q.to)) {
      ctx.addIssue({ code: 'custom', path: ['from'], message: 'Tanggal awal dan akhir hanya untuk periode kustom.' });
    } else if (q.period === 'custom' && !(q.from && q.to)) {
      ctx.addIssue({ code: 'custom', path: ['from'], message: 'Pilih tanggal awal dan akhir.' });
    } else if (q.from && q.to && q.from > q.to) {
      ctx.addIssue({ code: 'custom', path: ['to'], message: 'Tanggal akhir tidak boleh sebelum tanggal awal.' });
    } else if (q.from && !isSupportedDate(q.from)) {
      ctx.addIssue({ code: 'custom', path: ['from'], message: DATE_RANGE_MESSAGE });
    } else if (q.to && !isSupportedDate(q.to)) {
      ctx.addIssue({ code: 'custom', path: ['to'], message: DATE_RANGE_MESSAGE });
    } else if (!withinCustomLimit(q)) {
      ctx.addIssue({ code: 'custom', path: ['to'], message: CUSTOM_LIMIT_MESSAGE });
    }
  });

/** Explicit export cap; beyond it the user narrows the range instead of the server buffering everything. */
export const MAX_EXPORT_ROWS = 10_000;

export const reportRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  // FR-009. Transfers are neither income nor expense; only their admin fee is spending, under the
  // transfer's own category (the default "Biaya Admin").
  .get('/cashflow', strictUrlEncoding, zValidator('query', cashflowQuery, validationHook), async (c) => {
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
        .leftJoin(categories, and(eq(categories.id, transactions.categoryId), eq(categories.userId, userId)))
        .where(
          and(
            eq(transactions.userId, userId),
            ne(transactions.source, 'adjustment'),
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
    })

  // Stacked spending trend: one grouped query by Jakarta date + category, folded into buckets.
  .get('/trend', strictUrlEncoding, zValidator('query', trendQuery, validationHook), async (c) => {
    const { db, userId } = c.var;
    const q = c.req.valid('query');
    const { from, to } = q.period === 'custom' ? { from: q.from!, to: q.to! } : periodDates(q.period, jakartaDate(new Date()));
    const start = jakartaStart(from);
    const end = jakartaStart(addDays(to, 1));
    const { granularity, buckets } = trendBuckets(q.period, from, to);

    const jakartaDay = sql<string>`DATE_FORMAT(DATE_ADD(${transactions.transactedAt}, INTERVAL 7 HOUR), '%Y-%m-%d')`;
    const spent = sql<string>`SUM(CASE WHEN ${transactions.type} = 'expense' THEN ${transactions.amount} ELSE ${transactions.adminFee} END)`;
    const rows = await db
      .select({ day: jakartaDay, categoryId: transactions.categoryId, name: categories.name, icon: categories.icon, amount: spent })
      .from(transactions)
      .leftJoin(categories, and(eq(categories.id, transactions.categoryId), eq(categories.userId, userId)))
      .where(
        and(
          eq(transactions.userId, userId),
          ne(transactions.source, 'adjustment'),
          gte(transactions.transactedAt, start),
          lt(transactions.transactedAt, end),
          or(eq(transactions.type, 'expense'), and(eq(transactions.type, 'transfer'), gt(transactions.adminFee, '0')))!,
        ),
      )
      .groupBy(jakartaDay, transactions.categoryId, categories.name, categories.icon);

    const bucketOfDay = new Map<string, number>();
    buckets.forEach((bucket, i) => {
      // Count-bounded: string comparison would not terminate past 9999-12-31 (5-digit years).
      const count = diffDays(bucket.from, bucket.to) + 1;
      for (let offset = 0; offset < count; offset++) bucketOfDay.set(addDays(bucket.from, offset), i);
    });
    type CategoryTotal = { categoryId: number | null; name: string; icon: string; total: bigint; perBucket: bigint[] };
    const byCategory = new Map<string, CategoryTotal>();
    for (const row of rows) {
      const key = row.categoryId === null ? 'null' : String(row.categoryId);
      const entry = byCategory.get(key) ?? {
        categoryId: row.categoryId,
        name: row.name ?? 'Tanpa kategori',
        icon: row.icon ?? 'lainnya',
        total: 0n,
        perBucket: buckets.map(() => 0n),
      };
      const cents = toCents(String(row.amount));
      entry.total += cents;
      const bucketIndex = bucketOfDay.get(row.day);
      if (bucketIndex !== undefined) entry.perBucket[bucketIndex] += cents;
      byCategory.set(key, entry);
    }
    const ranked = [...byCategory.values()].sort((a, b) => {
      if (a.total !== b.total) return a.total > b.total ? -1 : 1;
      if (a.categoryId === null) return 1;
      if (b.categoryId === null) return -1;
      return a.categoryId - b.categoryId;
    });
    const top = ranked.slice(0, 4);
    const rest = ranked.slice(4);
    const segments = top.map((cat) => ({
      categoryId: cat.categoryId as number | null,
      name: cat.name,
      icon: cat.icon,
      total: cat.total,
      perBucket: cat.perBucket,
    }));
    if (rest.length > 0) {
      segments.push({
        categoryId: -1,
        name: 'Lainnya',
        icon: 'lainnya',
        total: rest.reduce((sum, cat) => sum + cat.total, 0n),
        perBucket: buckets.map((_, i) => rest.reduce((sum, cat) => sum + cat.perBucket[i], 0n)),
      });
    }
    const total = segments.reduce((sum, seg) => sum + seg.total, 0n);
    return c.json({
      period: { from, to },
      granularity,
      total: fromCents(total),
      topCategories: segments.map((seg) => ({
        categoryId: seg.categoryId,
        name: seg.name,
        icon: seg.icon,
        amount: fromCents(seg.total),
      })),
      buckets: buckets.map((bucket, i) => ({
        key: bucket.key,
        label: bucket.label,
        rangeLabel: bucket.rangeLabel,
        total: fromCents(segments.reduce((sum, seg) => sum + seg.perBucket[i], 0n)),
        segments: segments.map((seg) => ({
          categoryId: seg.categoryId,
          name: seg.name,
          icon: seg.icon,
          amount: fromCents(seg.perBucket[i]),
        })),
      })),
    });
  })
  .get('/export.csv', strictUrlEncoding, zValidator('query', z.object({
    start_date: z.iso.date().optional(), end_date: z.iso.date().optional(),
    type: z.enum(['income', 'expense', 'transfer']).optional(),
    category_id: z.coerce.number().int().positive().optional(),
    account_id: z.coerce.number().int().positive().optional(),
    q: textSchema.trim().max(100).optional(),
  })
    .refine((v) => !v.start_date || !v.end_date || v.start_date <= v.end_date, 'Tanggal akhir tidak boleh sebelum tanggal awal.')
    .refine((v) => !v.start_date || isSupportedDate(v.start_date), { message: DATE_RANGE_MESSAGE, path: ['start_date'] })
    .refine((v) => !v.end_date || isSupportedDate(v.end_date), { message: DATE_RANGE_MESSAGE, path: ['end_date'] }), validationHook), async (c) => {
    const q = c.req.valid('query');
    const userId = c.var.userId;
    const where: SQL[] = [eq(transactions.userId, userId)];
    if (q.start_date) where.push(gte(transactions.transactedAt, jakartaStart(q.start_date)));
    if (q.end_date) where.push(lt(transactions.transactedAt, jakartaStart(addDays(q.end_date, 1))));
    if (q.type) where.push(eq(transactions.type, q.type));
    if (q.category_id) where.push(eq(transactions.categoryId, q.category_id));
    if (q.account_id) where.push(or(eq(transactions.accountId, q.account_id), eq(transactions.destinationAccountId, q.account_id))!);
    if (q.q) {
      const pattern = `%${q.q.replace(/[\\%_]/g, '\\$&')}%`;
      where.push(or(like(transactions.note, pattern), like(transactions.merchant, pattern))!);
    }
    const destination = alias(accounts, 'destination');
    // One row past the cap tells us the export is too large, without loading the rest into memory.
    const rows = await c.var.db.select({ t: transactions, category: categories.name, account: accounts.name, destination: destination.name })
      .from(transactions)
      // Joins are user-bound too (defense in depth): a stray foreign id can never leak a name.
      .leftJoin(categories, and(eq(categories.id, transactions.categoryId), eq(categories.userId, userId)))
      .leftJoin(accounts, and(eq(accounts.id, transactions.accountId), eq(accounts.userId, userId)))
      .leftJoin(destination, and(eq(destination.id, transactions.destinationAccountId), eq(destination.userId, userId)))
      .where(and(...where)).orderBy(desc(transactions.transactedAt), desc(transactions.id))
      .limit(MAX_EXPORT_ROWS + 1);
    if (rows.length > MAX_EXPORT_ROWS) {
      throw new ApiError(400, 'EXPORT_TOO_LARGE', `Hasil export melebihi ${MAX_EXPORT_ROWS.toLocaleString('id-ID')} baris. Persempit rentang tanggal atau filter, lalu coba lagi.`);
    }
    const lines = [csvRow(['tanggal', 'tipe', 'sumber', 'nominal', 'biaya_admin', 'dompet', 'dompet_tujuan', 'kategori', 'merchant', 'catatan'])];
    for (const r of rows) {
      // Jakarta clock with offset, matching the Jakarta date filters above. Adjustments stay
      // visible and are labelled in `sumber`, even though cashflow excludes them.
      lines.push(csvRow([jakartaIso(r.t.transactedAt), r.t.type, r.t.source, r.t.amount, r.t.adminFee, r.account, r.destination, r.category, r.t.merchant, r.t.note]));
    }
    const stamp = jakartaDate(new Date()).replaceAll('-', '');
    return c.body('\uFEFF' + lines.join('\r\n') + '\r\n', 200, {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="bmkg-laporan-${stamp}.csv"`,
    });
  });
