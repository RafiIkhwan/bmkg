import { zValidator } from '@hono/zod-validator';
import { and, asc, desc, eq, lte } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { accounts, categories, recurringRules } from '../db/schema.ts';
import { dayOfMonth, firstOnOrAfter, jakartaDate, jakartaStart, nextOccurrence } from '../lib/calendar.ts';
import { ApiError, idParam, moneySchema, validationHook, textSchema, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
import { insertCandidate } from '../lib/inbox.ts';
import { requireAuth } from '../middleware/auth.ts';
import { insertTransaction } from './transactions.ts';

type Rule = typeof recurringRules.$inferSelect;

const id = z.number().int().positive();
const fields = {
  type: z.enum(['income', 'expense'], 'Tipe harus Masuk atau Keluar.'),
  amount: moneySchema.refine((v) => /[1-9]/.test(v), 'Nominal harus lebih dari 0.'),
  accountId: id,
  categoryId: id,
  note: textSchema.trim().min(1, 'Nama jadwal wajib diisi.').max(120, 'Nama jadwal maksimal 120 karakter.'),
  frequency: z.enum(['daily', 'weekly', 'monthly'], 'Frekuensi harus Harian, Mingguan, atau Bulanan.'),
  startDate: z.iso.date('Tanggal mulai tidak valid.'),
  executionMode: z.enum(['inbox', 'auto'], 'Mode harus Inbox Review atau Catat Otomatis.'),
  isActive: z.boolean(),
};
const createBody = z.object(fields).omit({ isActive: true });
const updateBody = z
  .object(fields)
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Jadwal tidak ditemukan.');
const invalid = (code: string, message: string) => new ApiError(400, code, message);
const owned = (ruleId: number, userId: number) => and(eq(recurringRules.id, ruleId), eq(recurringRules.userId, userId));

/** Account and category must be the user's, active, and the category must match the type. Unchanged references may stay archived. */
async function checkRefs(q: Db | Tx, userId: number, next: Pick<Rule, 'type' | 'accountId' | 'categoryId'>, cur?: Rule) {
  const [acc] = await q.select().from(accounts).where(and(eq(accounts.id, next.accountId), eq(accounts.userId, userId)));
  if (!acc) throw invalid('INVALID_ACCOUNT', 'Akun tidak ditemukan.');
  if (acc.isArchived && acc.id !== cur?.accountId) throw invalid('INVALID_ACCOUNT', `Akun ${acc.name} sudah diarsipkan.`);
  const [cat] = await q.select().from(categories).where(and(eq(categories.id, next.categoryId), eq(categories.userId, userId)));
  if (!cat) throw invalid('INVALID_CATEGORY', 'Kategori tidak ditemukan.');
  if (cat.type !== next.type) throw invalid('INVALID_CATEGORY', 'Kategori tidak sesuai dengan tipe transaksi.');
  if (cat.isArchived && cat.id !== cur?.categoryId) throw invalid('INVALID_CATEGORY', `Kategori ${cat.name} sudah diarsipkan.`);
}

function toJson(r: Rule) {
  return {
    id: r.id,
    type: r.type,
    amount: r.amount,
    accountId: r.accountId,
    categoryId: r.categoryId,
    note: r.note,
    frequency: r.frequency,
    anchorDay: r.anchorDay,
    executionMode: r.executionMode,
    nextRunDate: r.nextRunDate,
    isActive: r.isActive,
    createdAt: r.createdAt,
  };
}

// Bounds one run; a schedule further behind than this finishes catching up on the next run.
const MAX_CYCLES_PER_RUN = 400;

/** One due cycle: a transaction in "auto" mode, otherwise a pending Inbox Review candidate. */
async function runCycle(tx: Tx, rule: Rule) {
  const at = jakartaStart(rule.nextRunDate);
  if (rule.executionMode === 'auto') {
    const [acc] = await tx.select({ archived: accounts.isArchived }).from(accounts).where(eq(accounts.id, rule.accountId));
    const [cat] = await tx.select({ archived: categories.isArchived }).from(categories).where(eq(categories.id, rule.categoryId));
    // An archived account/category cannot take new transactions; the cycle goes to the Inbox instead of being lost.
    if (acc && !acc.archived && cat && !cat.archived) {
      const input = { type: rule.type, amount: rule.amount, accountId: rule.accountId, categoryId: rule.categoryId, note: rule.note, transactedAt: at };
      await insertTransaction(tx, rule.userId, input, 'recurring');
      return;
    }
  }
  await insertCandidate(tx, {
    userId: rule.userId,
    source: 'recurring',
    suggestedType: rule.type,
    suggestedAmount: rule.amount,
    suggestedNote: rule.note,
    suggestedAccountId: rule.accountId,
    suggestedCategoryId: rule.categoryId,
    recurringRuleId: rule.id,
    occurrenceDate: rule.nextRunDate,
    detectedAt: at,
  });
}

/** Runs every due cycle of one rule, oldest first. Returns how many cycles ran. */
async function catchUp(db: Db, ruleId: number, today: string): Promise<number> {
  let ran = 0;
  while (ran < MAX_CYCLES_PER_RUN) {
    // One cycle per db transaction, with the rule row locked and next_run_date advanced in the
    // same commit: a crash keeps finished cycles, and a second runner finds nothing left to do.
    const done = await db.transaction(async (tx) => {
      const [rule] = await tx.select().from(recurringRules).where(eq(recurringRules.id, ruleId)).for('update');
      if (!rule || !rule.isActive || rule.nextRunDate > today) return false;
      await runCycle(tx, rule);
      await tx
        .update(recurringRules)
        .set({ nextRunDate: nextOccurrence(rule.nextRunDate, rule.frequency, rule.anchorDay) })
        .where(eq(recurringRules.id, ruleId));
      return true;
    });
    if (!done) break;
    ran++;
  }
  return ran;
}

/**
 * FR-008 scheduler: runs every cycle due on or before today (Asia/Jakarta), exactly once, including
 * ones missed while the server was down. Safe to call repeatedly and concurrently.
 */
export async function runDueRecurring(db: Db, now = new Date(), ruleId?: number): Promise<number> {
  const today = jakartaDate(now);
  const where = [eq(recurringRules.isActive, true), lte(recurringRules.nextRunDate, today)];
  if (ruleId) where.push(eq(recurringRules.id, ruleId));
  const due = await db.select({ id: recurringRules.id }).from(recurringRules).where(and(...where));
  let ran = 0;
  for (const r of due) {
    try {
      ran += await catchUp(db, r.id, today);
    } catch (err) {
      // One broken rule must not stop everyone else's; it is retried on the next run.
      console.error(`recurring rule ${r.id} failed`, err);
    }
  }
  return ran;
}

export const recurringRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', async (c) => {
    const rows = await c.var.db
      .select()
      .from(recurringRules)
      .where(eq(recurringRules.userId, c.var.userId))
      .orderBy(desc(recurringRules.isActive), asc(recurringRules.nextRunDate), asc(recurringRules.id));
    return c.json({ rules: rows.map(toJson) });
  })
  .post('/', strictJsonBody, zValidator('json', createBody, validationHook), async (c) => {
    const { db, userId } = c.var;
    const b = c.req.valid('json');
    if (b.startDate < jakartaDate(new Date())) throw invalid('VALIDATION', 'Tanggal mulai tidak boleh sebelum hari ini.');
    await checkRefs(db, userId, b);
    const { startDate, ...rest } = b;
    const [{ id: ruleId }] = await db
      .insert(recurringRules)
      .values({ ...rest, userId, anchorDay: dayOfMonth(startDate), nextRunDate: startDate })
      .$returningId();
    // A schedule starting today runs now instead of waiting for tomorrow's scheduler.
    await runDueRecurring(db, new Date(), ruleId);
    const [row] = await db.select().from(recurringRules).where(eq(recurringRules.id, ruleId));
    return c.json({ rule: toJson(row) }, 201);
  })
  .patch('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', updateBody, validationHook), async (c) => {
    const { db, userId } = c.var;
    const { id: ruleId } = c.req.valid('param');
    const { startDate, ...b } = c.req.valid('json');
    const today = jakartaDate(new Date());
    if (startDate && startDate < today) throw invalid('VALIDATION', 'Tanggal mulai tidak boleh sebelum hari ini.');
    await db.transaction(async (tx) => {
      const [cur] = await tx.select().from(recurringRules).where(owned(ruleId, userId)).for('update');
      if (!cur) throw NOT_FOUND;
      const next = { ...cur, ...b };
      await checkRefs(tx, userId, next, cur);
      let nextRunDate = startDate ?? cur.nextRunDate;
      const anchorDay = startDate ? dayOfMonth(startDate) : cur.anchorDay;
      // Resuming skips the cycles that fell inside the pause.
      if (!cur.isActive && next.isActive && !startDate) nextRunDate = firstOnOrAfter(nextRunDate, next.frequency, anchorDay, today);
      await tx
        .update(recurringRules)
        .set({
          type: next.type,
          amount: next.amount,
          accountId: next.accountId,
          categoryId: next.categoryId,
          note: next.note,
          frequency: next.frequency,
          executionMode: next.executionMode,
          isActive: next.isActive,
          anchorDay,
          nextRunDate,
        })
        .where(owned(ruleId, userId));
    });
    await runDueRecurring(db, new Date(), ruleId);
    const [row] = await db.select().from(recurringRules).where(owned(ruleId, userId));
    return c.json({ rule: toJson(row) });
  })
  // Past transactions stay; pending Inbox candidates keep their data and lose only the link.
  .delete('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { id: ruleId } = c.req.valid('param');
    const [res] = await c.var.db.delete(recurringRules).where(owned(ruleId, c.var.userId));
    if (res.affectedRows === 0) throw NOT_FOUND;
    return c.body(null, 204);
  });
