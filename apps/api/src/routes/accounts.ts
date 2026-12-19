import { zValidator } from '@hono/zod-validator';
import { and, asc, eq, or, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { accounts, pocketAccounts, recurringRules, transactions, users } from '../db/schema.ts';
import { accountAllocationMap, type AccountPocketJson } from '../lib/finance.ts';
import { ApiError, idParam, moneySchema, validationHook, textSchema, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
import { fitsDecimal15, fromCents, toCents } from '../lib/ledger.ts';
import { requireAuth } from '../middleware/auth.ts';
import { insertTransaction } from './transactions.ts';

const name = textSchema.trim().min(1, 'Nama akun wajib diisi.').max(60, 'Nama akun maksimal 60 karakter.');
const type = z.enum(['bank', 'ewallet', 'cash'], 'Tipe akun harus Bank, E-Wallet, atau Tunai.');

const createBody = z.object({ name, type, initialBalance: moneySchema });
// Balance only changes through transactions; see PATCH /:id/balance adjustment.
const updateBody = z
  .object({ name, type, isArchived: z.boolean() })
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Akun tidak ditemukan.');
const HAS_ALLOCATIONS = new ApiError(
  409,
  'ACCOUNT_HAS_ALLOCATIONS',
  'Dompet ini masih menyimpan alokasi kantong/goal. Tarik atau pindahkan alokasinya dulu, lalu arsipkan lagi.',
  { actionHint: 'Lihat Alokasi' },
);

type Account = typeof accounts.$inferSelect;

function toJson(a: Account, allocatedCents: bigint, pockets: AccountPocketJson[]) {
  const balance = toCents(a.balance);
  return {
    id: a.id,
    name: a.name,
    type: a.type,
    balance: fromCents(balance),
    allocatedAmount: fromCents(allocatedCents),
    unallocatedAmount: fromCents(balance - allocatedCents),
    pockets,
    isArchived: a.isArchived,
    createdAt: a.createdAt,
  };
}

async function accountJson(db: Db, userId: number, accountId: number) {
  const [row] = await db
    .select()
    .from(accounts)
    .where(and(eq(accounts.id, accountId), eq(accounts.userId, userId)));
  const entry = (await accountAllocationMap(db, userId)).get(accountId);
  return toJson(row, entry?.allocatedCents ?? 0n, entry?.pockets ?? []);
}

/** Allocated cents held by one account, read inside the caller's transaction. */
async function allocatedCents(tx: Tx, accountId: number): Promise<bigint> {
  const [{ total }] = await tx
    .select({ total: sql<string>`COALESCE(SUM(${pocketAccounts.allocatedAmount}), 0.00)` })
    .from(pocketAccounts)
    .where(eq(pocketAccounts.accountId, accountId));
  return toCents(String(total));
}

export const accountRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', async (c) => {
    const { db, userId } = c.var;
    const [rows, map] = await Promise.all([
      db
        .select()
        .from(accounts)
        .where(eq(accounts.userId, userId))
        .orderBy(asc(accounts.isArchived), asc(accounts.createdAt), asc(accounts.id)),
      accountAllocationMap(db, userId),
    ]);
    // Totals cover active accounts only, so totalUnallocated stays consistent with totalBalance.
    let totalBalance = 0n;
    let totalAllocated = 0n;
    const list = rows.map((a) => {
      const entry = map.get(a.id);
      const allocated = entry?.allocatedCents ?? 0n;
      if (!a.isArchived) {
        totalBalance += toCents(a.balance);
        totalAllocated += allocated;
      }
      return toJson(a, allocated, entry?.pockets ?? []);
    });
    return c.json({
      accounts: list,
      totalBalance: fromCents(totalBalance),
      totalAllocated: fromCents(totalAllocated),
      totalUnallocated: fromCents(totalBalance - totalAllocated),
    });
  })
  .post('/', strictJsonBody, zValidator('json', createBody, validationHook), async (c) => {
    const body = c.req.valid('json');
    const [{ id }] = await c.var.db
      .insert(accounts)
      .values({ userId: c.var.userId, name: body.name, type: body.type, balance: body.initialBalance })
      .$returningId();
    return c.json({ account: await accountJson(c.var.db, c.var.userId, id) }, 201);
  })
  .patch('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', updateBody, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const userId = c.var.userId;
    const body = c.req.valid('json');
    await c.var.db.transaction(async (tx) => {
      // User row first, then the account: the archive guard cannot race an allocation.
      await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
      const owned = and(eq(accounts.id, id), eq(accounts.userId, userId));
      const [existing] = await tx.select().from(accounts).where(owned).for('update');
      if (!existing) throw NOT_FOUND;
      if (body.isArchived === true && !existing.isArchived && (await allocatedCents(tx, id)) > 0n) {
        throw HAS_ALLOCATIONS;
      }
      await tx.update(accounts).set(body).where(owned);
    });
    return c.json({ account: await accountJson(c.var.db, userId, id) });
  })
  .patch('/:id/balance', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', z.object({ balance: moneySchema }), validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const target = toCents(c.req.valid('json').balance);
    const owned = and(eq(accounts.id, id), eq(accounts.userId, c.var.userId));
    await c.var.db.transaction(async (tx) => {
      const [row] = await tx.select().from(accounts).where(owned).for('update');
      if (!row) throw NOT_FOUND;
      // Contract: an archived wallet keeps its history untouched; unarchive it to correct the balance.
      if (row.isArchived) throw new ApiError(409, 'ACCOUNT_ARCHIVED', 'Dompet ini diarsipkan. Aktifkan lagi dulu untuk menyesuaikan saldonya.');
      const delta = target - toCents(row.balance);
      if (delta === 0n) return;
      // The adjustment transaction writes |delta| itself: an anomalous negative balance
      // can make that overflow DECIMAL(15,2) even though both endpoints fit.
      if (!fitsDecimal15(delta)) {
        throw new ApiError(400, 'OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      }
      await insertTransaction(tx, c.var.userId, {
        type: delta > 0n ? 'income' : 'expense',
        amount: fromCents(delta > 0n ? delta : -delta),
        accountId: id,
        note: 'Penyesuaian saldo dompet',
      }, 'adjustment');
    });
    return c.json({ account: await accountJson(c.var.db, c.var.userId, id) });
  })
  .delete('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const userId = c.var.userId;
    const owned = and(eq(accounts.id, id), eq(accounts.userId, userId));
    await c.var.db.transaction(async (tx) => {
      await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
      const [existing] = await tx.select({ id: accounts.id }).from(accounts).where(owned).for('update');
      if (!existing) throw NOT_FOUND;
      // Allocation guard first: it is the most actionable reason.
      if ((await allocatedCents(tx, id)) > 0n) throw HAS_ALLOCATIONS;
      const [used] = await tx
        .select({ id: transactions.id })
        .from(transactions)
        .where(or(eq(transactions.accountId, id), eq(transactions.destinationAccountId, id)))
        .limit(1);
      if (used) throw new ApiError(409, 'IN_USE', 'Dompet ini sudah tercatat di riwayat transaksi. Arsipkan saja agar laporan tetap utuh.', { title: 'Dompet tidak bisa dihapus', actionHint: 'Arsipkan' });
      const [scheduled] = await tx.select({ id: recurringRules.id }).from(recurringRules).where(eq(recurringRules.accountId, id)).limit(1);
      if (scheduled) throw new ApiError(409, 'IN_USE', 'Dompet ini dipakai Jadwal Rutin. Ubah atau hapus jadwalnya dulu, lalu coba lagi.', { title: 'Dompet tidak bisa dihapus' });
      // Zero allocation rows would block the delete through their FK; clear them here.
      await tx.delete(pocketAccounts).where(eq(pocketAccounts.accountId, id));
      await tx.delete(accounts).where(owned);
    });
    return c.body(null, 204);
  });
