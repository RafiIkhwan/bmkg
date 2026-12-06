import { zValidator } from '@hono/zod-validator';
import { and, asc, desc, eq, gte, inArray, like, lt, or, type SQL } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Tx } from '../db/client.ts';
import { accounts, categories, inboxItems, transactions } from '../db/schema.ts';
import { addDays, jakartaStart } from '../lib/calendar.ts';
import { ApiError, idParam, moneySchema, validationHook } from '../lib/http.ts';
import { fitsDecimal15, fromCents, netEffects, toCents, type BalanceEffect } from '../lib/ledger.ts';
import { suggestCategory } from '../lib/inbox.ts';
import { resolveAutoCategory } from '../lib/parsers/category-hints.ts';
import { receiptResponse } from '../lib/receipts.ts';
import { requireAuth } from '../middleware/auth.ts';

const id = z.number().int().positive();
const fields = {
  type: z.enum(['income', 'expense', 'transfer'], 'Tipe transaksi harus Keluar, Masuk, atau Transfer.'),
  amount: moneySchema.refine((v) => /[1-9]/.test(v), 'Nominal harus lebih dari 0.'),
  accountId: id,
  destinationAccountId: id.nullable(),
  categoryId: id.nullable(),
  adminFee: moneySchema,
  note: z.string().trim().max(255, 'Catatan maksimal 255 karakter.').nullable(),
  transactedAt: z.iso.datetime({ offset: true, message: 'Tanggal tidak valid.' }).transform((s) => new Date(s)),
};
const createBody = z.object(fields).partial({ destinationAccountId: true, categoryId: true, adminFee: true, note: true, transactedAt: true });
const updateBody = z
  .object(fields)
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');
const optionalId = z.coerce.number().int().positive().optional();
const listQuery = z
  .object({
    limit: z.coerce.number().int().min(1).max(100).default(20),
    q: z.string().trim().max(100).optional(),
    type: fields.type.optional(),
    categoryId: optionalId,
    accountId: optionalId,
    from: z.iso.date('Tanggal awal tidak valid.').optional(),
    to: z.iso.date('Tanggal akhir tidak valid.').optional(),
    // Keyset cursor "<transactedAt ms>_<id>" of the last row on the previous page.
    cursor: z.string().regex(/^\d+_\d+$/, 'Cursor tidak valid.').optional(),
  })
  .refine((v) => !v.from || !v.to || v.from <= v.to, 'Tanggal akhir tidak boleh sebelum tanggal awal.');

export type Input = z.infer<typeof createBody>;
type Draft = BalanceEffect & { categoryId: number | null; note: string | null; transactedAt: Date };

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Transaksi tidak ditemukan.');
const invalid = (code: string, message: string) => new ApiError(400, code, message);

/** Cross-field rules. Fields that do not apply to the type are cleared, so a type change on edit stays consistent. */
function normalize(t: Input): Draft {
  const base = { type: t.type, accountId: t.accountId, amount: t.amount, note: t.note || null, transactedAt: t.transactedAt ?? new Date() };
  if (t.type === 'transfer') {
    if (!t.destinationAccountId) throw new ApiError(400, 'VALIDATION', 'Pilih dompet tujuan transfer.', { field: 'destinationAccountId' });
    if (t.destinationAccountId === t.accountId) throw new ApiError(400, 'SAME_ACCOUNT', 'Pilih dompet tujuan yang berbeda agar saldo bisa dipindahkan.', { field: 'destinationAccountId' });
    // categoryId is resolved to "Biaya Admin" later when adminFee > 0.
    return { ...base, destinationAccountId: t.destinationAccountId, adminFee: t.adminFee ?? '0', categoryId: null };
  }
  // No category: the Auto-Category Engine picks one from the note (see resolveCategory).
  return { ...base, destinationAccountId: null, adminFee: '0', categoryId: t.categoryId ?? null };
}

/**
 * Locks the touched accounts, checks ownership and references, then applies the net balance
 * change of replacing `before` with `after` (either may be null for create / delete).
 * Must run inside the caller's db transaction.
 */
async function applyChange(tx: Tx, userId: number, before: Draft | null, after: Draft | null, merchant: string | null = null): Promise<Draft | null> {
  const used = (d: Draft | null) => (d ? [d.accountId, d.destinationAccountId].filter((x): x is number => x != null) : []);
  const oldIds = new Set(used(before));
  const ids = [...new Set([...oldIds, ...used(after)])].sort((a, b) => a - b);
  // Sorted row locks keep concurrent writers on the same accounts from deadlocking.
  const locked = await tx
    .select()
    .from(accounts)
    .where(and(inArray(accounts.id, ids), eq(accounts.userId, userId)))
    .orderBy(asc(accounts.id))
    .for('update');
  const byId = new Map(locked.map((a) => [a.id, a]));

  if (after) {
    for (const accId of used(after)) {
      const acc = byId.get(accId);
      if (!acc) throw invalid('INVALID_ACCOUNT', 'Akun tidak ditemukan.');
      if (acc.isArchived && !oldIds.has(accId)) throw invalid('INVALID_ACCOUNT', `Akun ${acc.name} sudah diarsipkan.`);
    }
    after = { ...after, categoryId: await resolveCategory(tx, userId, before, after, merchant) };
  }

  for (const [accId, delta] of netEffects(before, after)) {
    if (delta === 0n) continue;
    const acc = byId.get(accId)!;
    const next = toCents(acc.balance) + delta;
    if (delta < 0n && next < 0n) {
      throw invalid('INSUFFICIENT_BALANCE', `Saldo ${acc.name} (${fromCents(toCents(acc.balance))}) tidak cukup. Dana dompet tidak boleh minus.`);
    }
    if (!fitsDecimal15(next)) throw invalid('OUT_OF_RANGE', 'Saldo akun melebihi batas yang didukung.');
    await tx.update(accounts).set({ balance: fromCents(next) }).where(eq(accounts.id, accId));
  }
  return after;
}

async function resolveCategory(tx: Tx, userId: number, before: Draft | null, after: Draft, merchant: string | null): Promise<number | null> {
  if (after.type === 'transfer') {
    if (toCents(after.adminFee) === 0n) return null;
    // Admin fee counts as an expense in the default "Biaya Admin" category (FR-003).
    const [admin] = await tx
      .select({ id: categories.id })
      .from(categories)
      .where(and(eq(categories.userId, userId), eq(categories.type, 'expense'), eq(categories.icon, 'admin'), eq(categories.isDefault, true)))
      .limit(1);
    return admin?.id ?? null;
  }
  if (after.categoryId == null) {
    // Auto-Category Engine: merchant, then note, else "Lainnya"; never left empty.
    const auto = await suggestCategory(tx, userId, after.type, resolveAutoCategory(after.type, after.note, merchant));
    if (!auto) throw invalid('INVALID_CATEGORY', 'Kategori sistem belum tersedia di akunmu. Keluar lalu masuk lagi, atau hubungi admin.');
    return auto;
  }
  const [cat] = await tx
    .select()
    .from(categories)
    .where(and(eq(categories.id, after.categoryId), eq(categories.userId, userId)));
  if (!cat) throw invalid('INVALID_CATEGORY', 'Kategori tidak ditemukan.');
  if (cat.type !== after.type) throw invalid('INVALID_CATEGORY', 'Kategori tidak sesuai dengan tipe transaksi.');
  if (cat.isArchived && cat.id !== before?.categoryId) throw invalid('INVALID_CATEGORY', `Kategori ${cat.name} sudah diarsipkan.`);
  return cat.id;
}

const ownedTx = (txId: number, userId: number) => and(eq(transactions.id, txId), eq(transactions.userId, userId));

async function lockOwned(tx: Tx, txId: number, userId: number) {
  const [row] = await tx.select().from(transactions).where(ownedTx(txId, userId)).for('update');
  if (!row) throw NOT_FOUND;
  return row;
}

type Source = (typeof transactions.$inferInsert)['source'] & string;

/** Records a transaction and applies its balance change. Must run inside the caller's db transaction. */
export async function insertTransaction(
  tx: Tx,
  userId: number,
  input: Input,
  source: Source,
  extra: { merchant?: string | null; receiptPath?: string | null } = {},
): Promise<number> {
  const final = (await applyChange(tx, userId, null, normalize(input), extra.merchant ?? null))!;
  const [{ id }] = await tx
    .insert(transactions)
    .values({ userId, source, ...final, merchant: extra.merchant || null, receiptPath: extra.receiptPath ?? null })
    .$returningId();
  return id;
}

export const transactionRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', zValidator('query', listQuery, validationHook), async (c) => {
    const f = c.req.valid('query');
    const where: SQL[] = [eq(transactions.userId, c.var.userId)];
    if (f.type) where.push(eq(transactions.type, f.type));
    if (f.categoryId) where.push(eq(transactions.categoryId, f.categoryId));
    if (f.accountId) where.push(or(eq(transactions.accountId, f.accountId), eq(transactions.destinationAccountId, f.accountId))!);
    if (f.from) where.push(gte(transactions.transactedAt, jakartaStart(f.from)));
    if (f.to) where.push(lt(transactions.transactedAt, jakartaStart(addDays(f.to, 1))));
    if (f.q) {
      const pattern = `%${f.q.replace(/[\\%_]/g, '\\$&')}%`;
      where.push(or(like(transactions.note, pattern), like(transactions.merchant, pattern))!);
    }
    if (f.cursor) {
      const [ms, id] = f.cursor.split('_').map(Number);
      const at = new Date(ms);
      where.push(or(lt(transactions.transactedAt, at), and(eq(transactions.transactedAt, at), lt(transactions.id, id)))!);
    }
    const rows = await c.var.db
      .select()
      .from(transactions)
      .where(and(...where))
      .orderBy(desc(transactions.transactedAt), desc(transactions.id))
      .limit(f.limit + 1); // one extra row tells whether another page exists
    const page = rows.slice(0, f.limit);
    const last = page.at(-1);
    return c.json({
      transactions: page.map(toJson),
      nextCursor: rows.length > f.limit && last ? `${last.transactedAt.getTime()}_${last.id}` : null,
    });
  })
  .get('/:id', zValidator('param', idParam, validationHook), async (c) => {
    const [row] = await c.var.db.select().from(transactions).where(ownedTx(c.req.valid('param').id, c.var.userId));
    if (!row) throw NOT_FOUND;
    return c.json({ transaction: toJson(row) });
  })
  .post('/', zValidator('json', createBody, validationHook), async (c) => {
    const userId = c.var.userId;
    const input = c.req.valid('json');
    const txId = await c.var.db.transaction((tx) => insertTransaction(tx, userId, input, 'manual'));
    const [row] = await c.var.db.select().from(transactions).where(eq(transactions.id, txId));
    return c.json({ transaction: toJson(row) }, 201);
  })
  .patch('/:id', zValidator('param', idParam, validationHook), zValidator('json', updateBody, validationHook), async (c) => {
    const { id: txId } = c.req.valid('param');
    const userId = c.var.userId;
    await c.var.db.transaction(async (tx) => {
      const row = await lockOwned(tx, txId, userId);
      const before = draftOf(row);
      const patch = c.req.valid('json');
      // A new type without a new category: the old one belongs to the other type, so the engine chooses again.
      const reset = patch.type && patch.type !== before.type && patch.categoryId === undefined ? { categoryId: null } : {};
      const after = normalize({ ...before, ...patch, ...reset });
      const final = (await applyChange(tx, userId, before, after, row.merchant))!;
      await tx.update(transactions).set(final).where(ownedTx(txId, userId));
    });
    const [row] = await c.var.db.select().from(transactions).where(ownedTx(txId, userId));
    return c.json({ transaction: toJson(row) });
  })
  .delete('/:id', zValidator('param', idParam, validationHook), async (c) => {
    const { id: txId } = c.req.valid('param');
    const userId = c.var.userId;
    const receiptPath = await c.var.db.transaction(async (tx) => {
      const row = await lockOwned(tx, txId, userId);
      await applyChange(tx, userId, draftOf(row), null);
      // The approved Inbox item shares the photo; it must not point at a deleted file.
      if (row.receiptPath) {
        await tx.update(inboxItems).set({ receiptPath: null }).where(and(eq(inboxItems.transactionId, txId), eq(inboxItems.userId, userId)));
      }
      await tx.delete(transactions).where(ownedTx(txId, userId));
      return row.receiptPath;
    });
    // After the commit: a failed unlink leaves an unreferenced file, never a dangling row.
    if (receiptPath) await c.var.receipts.remove(receiptPath).catch((err) => console.error('receipt delete failed', err));
    return c.body(null, 204);
  })
  // Row-level authorisation: only the owner's transaction can reach its photo.
  .get('/:id/receipt', zValidator('param', idParam, validationHook), async (c) => {
    const [row] = await c.var.db
      .select({ path: transactions.receiptPath })
      .from(transactions)
      .where(ownedTx(c.req.valid('param').id, c.var.userId));
    if (!row) throw NOT_FOUND;
    const file = await receiptResponse(c.var.receipts, row.path);
    return c.body(file.bytes, 200, file.headers);
  });

function draftOf(t: typeof transactions.$inferSelect): Draft {
  return {
    type: t.type,
    accountId: t.accountId,
    destinationAccountId: t.destinationAccountId,
    categoryId: t.categoryId,
    amount: t.amount,
    adminFee: t.adminFee,
    note: t.note,
    transactedAt: t.transactedAt,
  };
}

export function toJson(t: typeof transactions.$inferSelect) {
  return {
    id: t.id,
    type: t.type,
    amount: t.amount,
    adminFee: t.adminFee,
    accountId: t.accountId,
    destinationAccountId: t.destinationAccountId,
    categoryId: t.categoryId,
    note: t.note,
    merchant: t.merchant,
    source: t.source,
    // The path stays server-side; the photo is served only by GET /transactions/:id/receipt.
    hasReceipt: t.receiptPath != null,
    transactedAt: t.transactedAt,
    createdAt: t.createdAt,
  };
}
