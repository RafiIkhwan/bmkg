import { zValidator } from '@hono/zod-validator';
import { and, asc, eq, or, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import { accounts, recurringRules, transactions } from '../db/schema.ts';
import { ApiError, idParam, moneySchema, validationHook } from '../lib/http.ts';
import { requireAuth } from '../middleware/auth.ts';

const name = z.string().trim().min(1, 'Nama akun wajib diisi.').max(60, 'Nama akun maksimal 60 karakter.');
const type = z.enum(['bank', 'ewallet', 'cash'], 'Tipe akun harus Bank, E-Wallet, atau Tunai.');

const createBody = z.object({ name, type, initialBalance: moneySchema });
// Balance is not editable here: it only changes through transactions (Slice 2).
const updateBody = z
  .object({ name, type, isArchived: z.boolean() })
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Akun tidak ditemukan.');

export const accountRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', async (c) => {
    const rows = await c.var.db
      .select()
      .from(accounts)
      .where(eq(accounts.userId, c.var.userId))
      .orderBy(asc(accounts.isArchived), asc(accounts.createdAt), asc(accounts.id));
    // Total Saldo Nyata = sum of active accounts, summed in SQL to stay exact.
    const [{ total }] = await c.var.db
      .select({ total: sql<string>`COALESCE(SUM(${accounts.balance}), 0.00)` })
      .from(accounts)
      .where(and(eq(accounts.userId, c.var.userId), eq(accounts.isArchived, false)));
    return c.json({ accounts: rows.map(toJson), totalBalance: String(total) });
  })
  .post('/', zValidator('json', createBody, validationHook), async (c) => {
    const body = c.req.valid('json');
    const [{ id }] = await c.var.db
      .insert(accounts)
      .values({ userId: c.var.userId, name: body.name, type: body.type, balance: body.initialBalance })
      .$returningId();
    const [row] = await c.var.db.select().from(accounts).where(eq(accounts.id, id));
    return c.json({ account: toJson(row) }, 201);
  })
  .patch('/:id', zValidator('param', idParam, validationHook), zValidator('json', updateBody, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const owned = and(eq(accounts.id, id), eq(accounts.userId, c.var.userId));
    const [existing] = await c.var.db.select({ id: accounts.id }).from(accounts).where(owned);
    if (!existing) throw NOT_FOUND;
    await c.var.db.update(accounts).set(c.req.valid('json')).where(owned);
    const [row] = await c.var.db.select().from(accounts).where(owned);
    return c.json({ account: toJson(row) });
  })
  .delete('/:id', zValidator('param', idParam, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const owned = and(eq(accounts.id, id), eq(accounts.userId, c.var.userId));
    await c.var.db.transaction(async (tx) => {
      const [existing] = await tx.select({ id: accounts.id }).from(accounts).where(owned).for('update');
      if (!existing) throw NOT_FOUND;
      const [used] = await tx
        .select({ id: transactions.id })
        .from(transactions)
        .where(or(eq(transactions.accountId, id), eq(transactions.destinationAccountId, id)))
        .limit(1);
      if (used) throw new ApiError(409, 'IN_USE', 'Dompet ini sudah tercatat di riwayat transaksi. Arsipkan saja agar laporan tetap utuh.', { title: 'Dompet tidak bisa dihapus', actionHint: 'Arsipkan' });
      const [scheduled] = await tx.select({ id: recurringRules.id }).from(recurringRules).where(eq(recurringRules.accountId, id)).limit(1);
      if (scheduled) throw new ApiError(409, 'IN_USE', 'Dompet ini dipakai Jadwal Rutin. Ubah atau hapus jadwalnya dulu, lalu coba lagi.', { title: 'Dompet tidak bisa dihapus' });
      await tx.delete(accounts).where(owned);
    });
    return c.body(null, 204);
  });

function toJson(a: typeof accounts.$inferSelect) {
  return { id: a.id, name: a.name, type: a.type, balance: a.balance, isArchived: a.isArchived, createdAt: a.createdAt };
}
