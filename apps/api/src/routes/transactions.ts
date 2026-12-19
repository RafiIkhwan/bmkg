import { zValidator } from '@hono/zod-validator';
import { and, asc, desc, eq, gte, inArray, like, lt, or, type SQL } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Tx } from '../db/client.ts';
import { accounts, categories, inboxItems, pocketAccounts, pocketAllocations, pockets, transactions, users } from '../db/schema.ts';
import { addDays, isSupportedDate, jakartaStart } from '../lib/calendar.ts';
import { ApiError, idParam, moneySchema, textSchema, truncateNote, validationHook, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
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
  pocketId: id.nullable(),
  adminFee: moneySchema,
  note: textSchema.trim().max(255, 'Catatan maksimal 255 karakter.').nullable(),
  transactedAt: z.iso.datetime({ offset: true, message: 'Tanggal tidak valid.' }).transform((s) => new Date(s)),
};
const createBody = z
  .object(fields)
  .partial({ destinationAccountId: true, categoryId: true, pocketId: true, adminFee: true, note: true, transactedAt: true });
const updateBody = z
  .object(fields)
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');
const optionalId = z.coerce.number().int().positive().optional();
const listQuery = z
  .object({
    limit: z.coerce.number().int().min(1).max(100).default(20),
    q: textSchema.trim().max(100).optional(),
    type: fields.type.optional(),
    categoryId: optionalId,
    accountId: optionalId,
    pocketId: optionalId,
    from: z.iso.date('Tanggal awal tidak valid.').optional(),
    to: z.iso.date('Tanggal akhir tidak valid.').optional(),
    // Keyset cursor "<transactedAt ms>_<id>" of the last row on the previous page.
    // Sweep A3: a well-formed but out-of-range cursor is a validation error, never a
    // 500 from an invalid Date / out-of-range id reaching MySQL. The ms ceiling is the
    // MySQL DATETIME maximum (9999-12-31T23:59:59.999Z); anything later (year 10000+,
    // up to the JS Date maximum) overflows DATETIME in the keyset comparison. The id
    // must name a real row, so 0 is invalid. Leading zeros stay valid numeric input.
    cursor: textSchema
      .regex(/^\d+_\d+$/, 'Cursor tidak valid.')
      .refine((v) => {
        if (!/^\d+_\d+$/.test(v)) return false;
        const [ms, id] = v.split('_').map(BigInt);
        return ms <= 253_402_300_799_999n && id >= 1n && id <= 2_147_483_647n;
      }, 'Cursor tidak valid.')
      .optional(),
  })
  .refine((v) => !v.from || !v.to || v.from <= v.to, 'Tanggal akhir tidak boleh sebelum tanggal awal.')
  .refine((v) => !v.from || isSupportedDate(v.from), {
    message: 'Tanggal di luar rentang yang didukung. Pakai tahun 0001 sampai 9999, lalu coba lagi.',
    path: ['from'],
  })
  .refine((v) => !v.to || isSupportedDate(v.to), {
    message: 'Tanggal di luar rentang yang didukung. Pakai tahun 0001 sampai 9999, lalu coba lagi.',
    path: ['to'],
  });

export type Input = z.infer<typeof createBody>;
type Draft = BalanceEffect & { categoryId: number | null; note: string | null; transactedAt: Date };
type Account = typeof accounts.$inferSelect;
type Pocket = typeof pockets.$inferSelect;
type TxRow = typeof transactions.$inferSelect;

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Transaksi tidak ditemukan.');
const invalid = (code: string, message: string, field?: string) =>
  new ApiError(400, code, message, field ? { field } : {});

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

const usedAccounts = (d: Draft | null) =>
  d ? [d.accountId, d.destinationAccountId].filter((x): x is number => x != null) : [];

/** Locks the touched accounts of this user in id order; foreign/missing ids are absent. */
async function lockAccounts(tx: Tx, userId: number, ids: number[]): Promise<Map<number, Account>> {
  const unique = [...new Set(ids)].sort((a, b) => a - b);
  if (unique.length === 0) return new Map();
  const rows = await tx
    .select()
    .from(accounts)
    .where(and(inArray(accounts.id, unique), eq(accounts.userId, userId)))
    .orderBy(asc(accounts.id))
    .for('update');
  return new Map(rows.map((a) => [a.id, a]));
}

function validateAfterAccounts(after: Draft, byId: Map<number, Account>, oldIds: Set<number>) {
  for (const accId of usedAccounts(after)) {
    const acc = byId.get(accId);
    if (!acc) throw invalid('INVALID_ACCOUNT', 'Akun tidak ditemukan.');
    if (acc.isArchived && !oldIds.has(accId)) throw invalid('INVALID_ACCOUNT', `Akun ${acc.name} sudah diarsipkan.`);
  }
}

async function applyBalanceEffects(tx: Tx, before: Draft | null, after: Draft | null, byId: Map<number, Account>) {
  for (const [accId, delta] of netEffects(before, after)) {
    if (delta === 0n) continue;
    const acc = byId.get(accId)!;
    const next = toCents(acc.balance) + delta;
    if (delta < 0n && next < 0n) {
      throw invalid('INSUFFICIENT_BALANCE', `Saldo ${acc.name} (${fromCents(toCents(acc.balance))}) tidak cukup. Dana dompet tidak boleh minus.`);
    }
    if (!fitsDecimal15(next)) throw invalid('OUT_OF_RANGE', 'Saldo akun melebihi batas yang didukung.');
    await tx.update(accounts).set({ balance: fromCents(next) }).where(eq(accounts.id, accId));
    acc.balance = fromCents(next);
  }
}

/**
 * Locks the touched accounts, checks ownership and references, then applies the net balance
 * change of replacing `before` with `after` (either may be null for create / delete).
 * Must run inside the caller's db transaction.
 */
async function applyChange(tx: Tx, userId: number, before: Draft | null, after: Draft | null, merchant: string | null = null): Promise<Draft | null> {
  const oldIds = new Set(usedAccounts(before));
  const byId = await lockAccounts(tx, userId, [...oldIds, ...usedAccounts(after)]);
  if (after) {
    validateAfterAccounts(after, byId, oldIds);
    after = { ...after, categoryId: await resolveCategory(tx, userId, before, after, merchant) };
  }
  await applyBalanceEffects(tx, before, after, byId);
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

// --- Pocket-sourced expenses -------------------------------------------------
// Lock order for anything touching a pocket: user, pockets (id ASC), pocket_accounts,
// then accounts (id ASC). Plain transactions keep locking accounts only.

async function lockUser(tx: Tx, userId: number) {
  await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
}

/** Locks the named pockets (any owner, so foreign ids validate as INVALID_POCKET, not 404). */
async function lockPockets(tx: Tx, ids: number[]): Promise<Map<number, Pocket>> {
  const unique = [...new Set(ids)].sort((a, b) => a - b);
  if (unique.length === 0) return new Map();
  const rows = await tx.select().from(pockets).where(inArray(pockets.id, unique)).orderBy(asc(pockets.id)).for('update');
  return new Map(rows.map((p) => [p.id, p]));
}

/** Locks every pocket_accounts row of the named pockets; returns pocketId:accountId -> cents. */
async function lockPocketRows(tx: Tx, pocketIds: number[]): Promise<Map<string, bigint>> {
  const out = new Map<string, bigint>();
  if (pocketIds.length === 0) return out;
  const rows = await tx
    .select()
    .from(pocketAccounts)
    .where(inArray(pocketAccounts.pocketId, [...new Set(pocketIds)]))
    .orderBy(asc(pocketAccounts.accountId))
    .for('update');
  for (const r of rows) out.set(`${r.pocketId}:${r.accountId}`, toCents(r.allocatedAmount));
  return out;
}

/** SUM(pocket_accounts) for one pocket from a locked row map: the only basis for pockets.allocated_amount. */
const rowSumOf = (rowMap: Map<string, bigint>, pocketId: number) => {
  let sum = 0n;
  for (const [key, cents] of rowMap) if (key.startsWith(`${pocketId}:`)) sum += cents;
  return sum;
};

async function setPocketRow(tx: Tx, pocketId: number, accountId: number, cents: bigint, rowMap: Map<string, bigint>) {
  if (!fitsDecimal15(cents)) throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
  const key = `${pocketId}:${accountId}`;
  if (rowMap.has(key)) {
    await tx
      .update(pocketAccounts)
      .set({ allocatedAmount: fromCents(cents) })
      .where(and(eq(pocketAccounts.pocketId, pocketId), eq(pocketAccounts.accountId, accountId)));
  } else {
    await tx.insert(pocketAccounts).values({ pocketId, accountId, allocatedAmount: fromCents(cents) });
  }
  rowMap.set(key, cents);
}

const entryNote = (prefix: string, note: string | null) => truncateNote(note ? `${prefix}: ${note}` : prefix);

/** Validates a pocket as an expense source and returns its allocation on the account. */
function validatePocketSource(pocket: Pocket | undefined, userId: number, accountId: number, rowMap: Map<string, bigint>): bigint {
  if (!pocket || pocket.userId !== userId) throw invalid('INVALID_POCKET', 'Kantong tidak ditemukan.', 'pocketId');
  if (pocket.kind === 'goal') {
    throw invalid('INVALID_POCKET', 'Goal tidak bisa dipakai langsung untuk transaksi keluar. Cairkan Goal atau pakai Kantong aktif.', 'pocketId');
  }
  if (pocket.status !== 'active') {
    throw invalid('POCKET_INACTIVE', 'Kantong ini tidak aktif. Pilih kantong aktif lain atau pakai saldo bebas.', 'pocketId');
  }
  const inside = rowMap.get(`${pocket.id}:${accountId}`) ?? 0n;
  if (inside <= 0n) {
    throw invalid(
      'INVALID_POCKET',
      'Kantong ini tidak menyimpan saldo di dompet terpilih. Pilih dompet sumber kantong itu atau pakai saldo bebas.',
      'pocketId',
    );
  }
  return inside;
}

/** A pocket may receive a returned deduction only while it is a live plain pocket. */
const canReceiveReturn = (pocket: Pocket | undefined, userId: number) =>
  !!pocket && pocket.userId === userId && pocket.kind === 'pocket' && pocket.status !== 'archived' && !pocket.lockedAt;

type Source = (typeof transactions.$inferInsert)['source'] & string;

/** Records a transaction and applies its balance change. Must run inside the caller's db transaction. */
export async function insertTransaction(
  tx: Tx,
  userId: number,
  input: Input,
  source: Source,
  extra: { merchant?: string | null; receiptPath?: string | null } = {},
): Promise<number> {
  const pocketId = input.pocketId ?? null;
  if (pocketId === null) {
    const final = (await applyChange(tx, userId, null, normalize(input), extra.merchant ?? null))!;
    const [{ id: newId }] = await tx
      .insert(transactions)
      .values({ userId, source, ...final, merchant: extra.merchant || null, receiptPath: extra.receiptPath ?? null })
      .$returningId();
    return newId;
  }
  if (input.type !== 'expense') {
    throw invalid('VALIDATION', 'Sumber alokasi kantong hanya untuk transaksi keluar.', 'pocketId');
  }
  await lockUser(tx, userId);
  const pocketMap = await lockPockets(tx, [pocketId]);
  const rowMap = await lockPocketRows(tx, [pocketId]);
  const draft = normalize(input);
  const byId = await lockAccounts(tx, userId, usedAccounts(draft));
  validateAfterAccounts(draft, byId, new Set());
  const pocket = pocketMap.get(pocketId);
  const inside = validatePocketSource(pocket, userId, draft.accountId, rowMap);
  const final = { ...draft, categoryId: await resolveCategory(tx, userId, null, draft, extra.merchant ?? null) };
  const deduct = toCents(final.amount) < inside ? toCents(final.amount) : inside;
  // The stored total is re-derived from the allocation rows, never from the previous
  // pockets.allocated_amount, so a desynced total heals to SUM(pocket_accounts) instead
  // of going negative. Anomalous rows can still overflow DECIMAL(15,2); reject before
  // the first write instead of failing mid-transaction with a 500.
  const nextAllocated = rowSumOf(rowMap, pocketId) - deduct;
  if (!fitsDecimal15(nextAllocated)) throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
  await applyBalanceEffects(tx, null, final, byId);
  await setPocketRow(tx, pocketId, final.accountId, inside - deduct, rowMap);
  await tx
    .update(pockets)
    .set({ allocatedAmount: fromCents(nextAllocated) })
    .where(eq(pockets.id, pocketId));
  const [{ id: newId }] = await tx
    .insert(transactions)
    .values({
      userId,
      source,
      ...final,
      pocketId,
      pocketDeductionAmount: fromCents(deduct),
      merchant: extra.merchant || null,
      receiptPath: extra.receiptPath ?? null,
    })
    .$returningId();
  await tx.insert(pocketAllocations).values({
    pocketId,
    userId,
    direction: 'withdraw',
    amount: fromCents(deduct),
    note: entryNote('Transaksi keluar', final.note),
  });
  return newId;
}

export const transactionRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', strictUrlEncoding, zValidator('query', listQuery, validationHook), async (c) => {
    const f = c.req.valid('query');
    const where: SQL[] = [eq(transactions.userId, c.var.userId)];
    if (f.type) where.push(eq(transactions.type, f.type));
    if (f.categoryId) where.push(eq(transactions.categoryId, f.categoryId));
    if (f.accountId) where.push(or(eq(transactions.accountId, f.accountId), eq(transactions.destinationAccountId, f.accountId))!);
    if (f.pocketId) where.push(eq(transactions.pocketId, f.pocketId));
    if (f.from) where.push(gte(transactions.transactedAt, jakartaStart(f.from)));
    if (f.to) where.push(lt(transactions.transactedAt, jakartaStart(addDays(f.to, 1))));
    if (f.q) {
      const pattern = `%${f.q.replace(/[\\%_]/g, '\\$&')}%`;
      where.push(or(like(transactions.note, pattern), like(transactions.merchant, pattern))!);
    }
    if (f.cursor) {
      const [ms, cursorId] = f.cursor.split('_').map(Number);
      const at = new Date(ms);
      where.push(or(lt(transactions.transactedAt, at), and(eq(transactions.transactedAt, at), lt(transactions.id, cursorId)))!);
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
  .get('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const [row] = await c.var.db.select().from(transactions).where(ownedTx(c.req.valid('param').id, c.var.userId));
    if (!row) throw NOT_FOUND;
    return c.json({ transaction: toJson(row) });
  })
  .post('/', strictJsonBody, zValidator('json', createBody, validationHook), async (c) => {
    const userId = c.var.userId;
    const input = c.req.valid('json');
    const txId = await c.var.db.transaction((tx) => insertTransaction(tx, userId, input, 'manual'));
    const [row] = await c.var.db.select().from(transactions).where(eq(transactions.id, txId));
    return c.json({ transaction: toJson(row) }, 201);
  })
  .patch('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', updateBody, validationHook), async (c) => {
    const { id: txId } = c.req.valid('param');
    const userId = c.var.userId;
    await c.var.db.transaction(async (tx) => {
      const row = await lockOwned(tx, txId, userId);
      const patch = c.req.valid('json');
      if (row.source === 'adjustment' && patch.pocketId != null) {
        throw invalid('VALIDATION', 'Transaksi penyesuaian saldo tidak bisa memakai kantong.', 'pocketId');
      }
      const before = draftOf(row);
      // A new type without a new category: the old one belongs to the other type, so the engine chooses again.
      const reset = patch.type && patch.type !== before.type && patch.categoryId === undefined ? { categoryId: null } : {};
      const merged: Input = { ...before, ...patch, ...reset, pocketId: patch.pocketId };
      const after = normalize(merged);

      const pocketSent = patch.pocketId !== undefined;
      if (after.type !== 'expense' && pocketSent && patch.pocketId != null) {
        throw invalid('VALIDATION', 'Sumber alokasi kantong hanya untuk transaksi keluar.', 'pocketId');
      }
      const changed =
        after.type !== before.type ||
        toCents(after.amount) !== toCents(before.amount) ||
        after.accountId !== before.accountId ||
        (pocketSent && patch.pocketId !== row.pocketId) ||
        (!pocketSent && after.type !== 'expense' && row.pocketId !== null && row.source !== 'adjustment');
      if (!changed) {
        const final = (await applyChange(tx, userId, before, after, row.merchant))!;
        await tx.update(transactions).set(final).where(ownedTx(txId, userId));
        return;
      }

      await lockUser(tx, userId);
      const pocketIds = [row.pocketId, pocketSent ? patch.pocketId : null].filter((x): x is number => x != null);
      const pocketMap = await lockPockets(tx, pocketIds);
      const rowMap = await lockPocketRows(tx, pocketIds);
      const oldPocket = row.pocketId != null ? pocketMap.get(row.pocketId) : undefined;
      // A cash-out transaction keeps its historical pocket pointer when edited as a plain
      // transaction; only an explicit pocketId change revalidates against a live pocket.
      const historicalLocked = !!oldPocket?.lockedAt && !pocketSent;
      const finalPocketId = historicalLocked
        ? row.pocketId
        : pocketSent
          ? (patch.pocketId ?? null)
          : after.type === 'expense'
            ? row.pocketId
            : null;

      const byId = await lockAccounts(tx, userId, [...usedAccounts(before), ...usedAccounts(after)]);
      validateAfterAccounts(after, byId, new Set(usedAccounts(before)));

      // Return the old deduction first, then take the new one from the restored state.
      // Both steps are planned in memory and only the final allocation values are
      // written: the intermediate restored value can exceed DECIMAL(15,2) (a pocket
      // refilled to the ceiling after the expense) even when the final value fits,
      // and a final value that does not fit is 400 OUT_OF_RANGE, never a DB 500.
      const oldDeduction = toCents(row.pocketDeductionAmount);
      // Only pockets whose rows actually move get their stored total rewritten, and the
      // new total is the post-move row sum: a desynced pockets.allocated_amount heals,
      // while an untouched archived/locked pocket is never resurrected by an edit.
      const touchedPockets = new Set<number>();
      const originalRows = new Map(rowMap);
      const entries: { pocketId: number; direction: 'allocate' | 'withdraw'; amount: bigint; note: string }[] = [];
      if (!historicalLocked && row.pocketId != null && oldDeduction > 0n && canReceiveReturn(oldPocket, userId)) {
        const key = `${row.pocketId}:${row.accountId}`;
        rowMap.set(key, (rowMap.get(key) ?? 0n) + oldDeduction);
        touchedPockets.add(row.pocketId);
        entries.push({
          pocketId: row.pocketId,
          direction: 'allocate',
          amount: oldDeduction,
          note: entryNote('Pengembalian transaksi keluar', row.note),
        });
      }

      let newDeduction = historicalLocked ? oldDeduction : 0n;
      if (!historicalLocked && finalPocketId != null) {
        const pocket = pocketMap.get(finalPocketId);
        const inside = validatePocketSource(pocket, userId, after.accountId, rowMap);
        newDeduction = toCents(after.amount) < inside ? toCents(after.amount) : inside;
        rowMap.set(`${finalPocketId}:${after.accountId}`, inside - newDeduction);
        touchedPockets.add(finalPocketId);
        entries.push({
          pocketId: finalPocketId,
          direction: 'withdraw',
          amount: newDeduction,
          note: entryNote('Transaksi keluar', after.note),
        });
      }
      for (const [key, cents] of rowMap) {
        if (originalRows.get(key) !== cents && !fitsDecimal15(cents)) {
          throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
        }
      }
      const pocketTotals = new Map([...touchedPockets].map((id) => [id, rowSumOf(rowMap, id)]));
      for (const total of pocketTotals.values()) {
        if (!fitsDecimal15(total)) throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      }
      for (const [key, cents] of rowMap) {
        if (originalRows.get(key) === cents) continue;
        const [pocketId, accountId] = key.split(':').map(Number);
        await setPocketRow(tx, pocketId, accountId, cents, originalRows);
      }
      for (const entry of entries) {
        await tx.insert(pocketAllocations).values({
          pocketId: entry.pocketId,
          userId,
          direction: entry.direction,
          amount: fromCents(entry.amount),
          note: entry.note,
        });
      }
      for (const [pocketId, total] of pocketTotals) {
        if (total !== toCents(pocketMap.get(pocketId)!.allocatedAmount)) {
          await tx.update(pockets).set({ allocatedAmount: fromCents(total) }).where(eq(pockets.id, pocketId));
        }
      }

      const final = { ...after, categoryId: await resolveCategory(tx, userId, before, after, row.merchant) };
      await applyBalanceEffects(tx, before, final, byId);
      await tx
        .update(transactions)
        .set({ ...final, pocketId: finalPocketId, pocketDeductionAmount: fromCents(newDeduction) })
        .where(ownedTx(txId, userId));
    });
    const [row] = await c.var.db.select().from(transactions).where(ownedTx(txId, userId));
    return c.json({ transaction: toJson(row) });
  })
  .delete('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { id: txId } = c.req.valid('param');
    const userId = c.var.userId;
    const receiptPath = await c.var.db.transaction(async (tx) => {
      const row = await lockOwned(tx, txId, userId);
      const deduction = toCents(row.pocketDeductionAmount);
      if (row.pocketId != null && deduction > 0n) {
        await lockUser(tx, userId);
        const pocketMap = await lockPockets(tx, [row.pocketId]);
        const rowMap = await lockPocketRows(tx, [row.pocketId]);
        const pocket = pocketMap.get(row.pocketId);
        if (canReceiveReturn(pocket, userId)) {
          const key = `${row.pocketId}:${row.accountId}`;
          const nextRow = (rowMap.get(key) ?? 0n) + deduction;
          // Row-derived total (see create): a desynced allocated_amount heals on return.
          const nextTotal = rowSumOf(rowMap, row.pocketId) + deduction;
          // A pocket refilled to the DECIMAL(15,2) ceiling after the expense cannot
          // take the deduction back; that is a contract error, not a DB overflow 500.
          if (!fitsDecimal15(nextRow) || !fitsDecimal15(nextTotal)) {
            throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
          }
          await setPocketRow(tx, row.pocketId, row.accountId, nextRow, rowMap);
          await tx
            .update(pockets)
            .set({ allocatedAmount: fromCents(nextTotal) })
            .where(eq(pockets.id, row.pocketId));
          await tx.insert(pocketAllocations).values({
            pocketId: row.pocketId,
            userId,
            direction: 'allocate',
            amount: fromCents(deduction),
            note: entryNote('Transaksi keluar dihapus', row.note),
          });
        }
        await applyChange(tx, userId, draftOf(row), null);
      } else {
        await applyChange(tx, userId, draftOf(row), null);
      }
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
  .get('/:id/receipt', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const [row] = await c.var.db
      .select({ path: transactions.receiptPath })
      .from(transactions)
      .where(ownedTx(c.req.valid('param').id, c.var.userId));
    if (!row) throw NOT_FOUND;
    const file = await receiptResponse(c.var.receipts, row.path);
    return c.body(file.bytes, 200, file.headers);
  });

function draftOf(t: TxRow): Draft {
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

export function toJson(t: TxRow) {
  return {
    id: t.id,
    type: t.type,
    amount: t.amount,
    adminFee: t.adminFee,
    accountId: t.accountId,
    destinationAccountId: t.destinationAccountId,
    categoryId: t.categoryId,
    pocketId: t.pocketId,
    pocketDeductionAmount: fromCents(toCents(t.pocketDeductionAmount)),
    note: t.note,
    merchant: t.merchant,
    source: t.source,
    // The path stays server-side; the photo is served only by GET /transactions/:id/receipt.
    hasReceipt: t.receiptPath != null,
    transactedAt: t.transactedAt,
    createdAt: t.createdAt,
  };
}
