import { zValidator } from '@hono/zod-validator';
import { and, desc, eq, ne } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { pocketAllocations, pockets, users } from '../db/schema.ts';
import { balanceTotals, monthlySurplus, pocketJson, visiblePockets } from '../lib/finance.ts';
import { ApiError, idParam, moneySchema, validationHook } from '../lib/http.ts';
import { fitsDecimal15, fromCents, toCents } from '../lib/ledger.ts';
import { rupiah } from '../lib/rupiah-format.ts';
import { requireAuth } from '../middleware/auth.ts';

const positiveMoney = moneySchema.refine((v) => /[1-9]/.test(v), 'Nominal harus lebih dari 0.');
const fields = {
  name: z.string().trim().min(1, 'Nama kantong wajib diisi.').max(60, 'Nama kantong maksimal 60 karakter.'),
  kind: z.enum(['pocket', 'goal'], 'Jenis harus Kantong Biasa atau Goal.'),
  targetAmount: positiveMoney.nullable(),
  targetDate: z.iso.date('Tanggal target tidak valid.').nullable(),
  isPriority: z.boolean(),
  status: z.enum(['active', 'completed', 'archived'], 'Status tidak valid.'),
};
const createBody = z.object(fields).omit({ status: true }).partial({ targetAmount: true, targetDate: true, isPriority: true });
const updateBody = z
  .object(fields)
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');
const allocationBody = z.object({
  direction: z.enum(['allocate', 'withdraw'], 'Pilih Tambah Dana atau Tarik Dana.'),
  amount: positiveMoney,
  note: z.string().trim().max(255, 'Catatan maksimal 255 karakter.').nullish(),
});

type Pocket = typeof pockets.$inferSelect;
type Fields = Pick<Pocket, 'name' | 'kind' | 'targetAmount' | 'targetDate' | 'isPriority' | 'status'>;

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Kantong tidak ditemukan.');
const invalid = (code: string, message: string) => new ApiError(400, code, message);
const owned = (id: number, userId: number) => and(eq(pockets.id, id), eq(pockets.userId, userId));

/** Plain pockets carry no target; only an active goal can be the priority. */
function normalize({ name, kind, targetAmount, targetDate, isPriority, status }: Fields): Fields {
  if (kind === 'pocket') return { name, kind, status, targetAmount: null, targetDate: null, isPriority: false };
  if (!targetAmount) throw invalid('VALIDATION', 'Goal butuh target nominal.');
  return { name, kind, status, targetAmount, targetDate, isPriority: isPriority && status === 'active' };
}

async function pocketResponse(db: Db, id: number, userId: number) {
  const now = new Date();
  const [[row], surplus] = await Promise.all([db.select().from(pockets).where(owned(id, userId)), monthlySurplus(db, userId, now)]);
  return { pocket: pocketJson(row, surplus.cents, now) };
}

/**
 * Serialises every allocation change of one user (the user row is the lock), then locks the pocket.
 * Transactions lock account rows only, so this never deadlocks with them.
 */
async function lockPocket(tx: Tx, id: number, userId: number) {
  await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
  const [p] = await tx.select().from(pockets).where(owned(id, userId)).for('update');
  if (!p || p.status === 'archived') throw NOT_FOUND;
  return p;
}

/** Keeps at most one priority goal per user. */
async function clearOtherPriority(tx: Tx, userId: number, keepId: number) {
  await tx.update(pockets).set({ isPriority: false }).where(and(eq(pockets.userId, userId), ne(pockets.id, keepId)));
}

export const pocketRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', async (c) => {
    const { db, userId } = c.var;
    const now = new Date();
    const [list, totals, surplus] = await Promise.all([visiblePockets(db, userId), balanceTotals(db, userId), monthlySurplus(db, userId, now)]);
    const free = totals.total - totals.allocated;
    return c.json({
      pockets: list.map((p) => pocketJson(p, surplus.cents, now)),
      summary: {
        totalBalance: fromCents(totals.total),
        allocated: fromCents(totals.allocated),
        // Saldo Bebas Belanja = Total Saldo Nyata - Total Dana Teralokasi (negative = Alokasi Defisit)
        freeBalance: fromCents(free),
        monthlySurplus: surplus.cents === null ? null : fromCents(surplus.cents),
        surplusSource: surplus.source,
        monthlySavingTarget: surplus.monthlySavingTarget,
      },
    });
  })
  .post('/', zValidator('json', createBody, validationHook), async (c) => {
    const userId = c.var.userId;
    const b = c.req.valid('json');
    const p = normalize({ name: b.name, kind: b.kind, targetAmount: b.targetAmount ?? null, targetDate: b.targetDate ?? null, isPriority: b.isPriority ?? false, status: 'active' });
    const id = await c.var.db.transaction(async (tx) => {
      await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
      const [{ id }] = await tx.insert(pockets).values({ userId, ...p }).$returningId();
      if (p.isPriority) await clearOtherPriority(tx, userId, id);
      return id;
    });
    return c.json(await pocketResponse(c.var.db, id, userId), 201);
  })
  .patch('/:id', zValidator('param', idParam, validationHook), zValidator('json', updateBody, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const userId = c.var.userId;
    await c.var.db.transaction(async (tx) => {
      await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
      // Archived pockets stay editable here so they can be restored with status "active".
      const [cur] = await tx.select().from(pockets).where(owned(id, userId)).for('update');
      if (!cur) throw NOT_FOUND;
      const next = normalize({ ...cur, ...c.req.valid('json') });
      if (next.status === 'archived' && toCents(cur.allocatedAmount) !== 0n) {
        throw new ApiError(409, 'POCKET_NOT_EMPTY', `Tarik seluruh dana (${rupiah(toCents(cur.allocatedAmount))}) dulu sebelum mengarsipkan kantong ini.`, { actionHint: 'Tarik Semua' });
      }
      await tx.update(pockets).set(next).where(owned(id, userId));
      if (next.isPriority) await clearOtherPriority(tx, userId, id);
    });
    return c.json(await pocketResponse(c.var.db, id, userId));
  })
  .get('/:id/allocations', zValidator('param', idParam, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const { db, userId } = c.var;
    const [p] = await db.select({ id: pockets.id }).from(pockets).where(owned(id, userId));
    if (!p) throw NOT_FOUND;
    const rows = await db
      .select()
      .from(pocketAllocations)
      .where(and(eq(pocketAllocations.pocketId, id), eq(pocketAllocations.userId, userId)))
      .orderBy(desc(pocketAllocations.createdAt), desc(pocketAllocations.id))
      .limit(50);
    return c.json({
      allocations: rows.map((a) => ({ id: a.id, direction: a.direction, amount: a.amount, note: a.note, createdAt: a.createdAt })),
    });
  })
  .post('/:id/allocations', zValidator('param', idParam, validationHook), zValidator('json', allocationBody, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const userId = c.var.userId;
    const { direction, amount, note } = c.req.valid('json');
    const allocatedAmount = await c.var.db.transaction(async (tx) => {
      const p = await lockPocket(tx, id, userId);
      const delta = toCents(amount);
      let next: bigint;
      if (direction === 'allocate') {
        if (p.status !== 'active') throw invalid('POCKET_INACTIVE', 'Kantong ini sudah selesai. Aktifkan lagi untuk menambah dana.');
        const { total, allocated } = await balanceTotals(tx, userId);
        if (delta > total - allocated) {
          const free = rupiah(total - allocated > 0n ? total - allocated : 0n);
          throw new ApiError(400, 'EXCEEDS_FREE_BALANCE', `Sisa Aman Dipakai hanya ${free}. Kurangi nominal atau tarik dana dari kantong lain dulu.`, {
            field: 'amount',
            actionHint: 'Maks',
            details: [{ field: 'amount', message: `Maksimal ${free} dari saldo Aman Dipakai.` }],
          });
        }
        next = toCents(p.allocatedAmount) + delta;
        if (!fitsDecimal15(next)) throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      } else {
        if (delta > toCents(p.allocatedAmount)) {
          const inside = rupiah(toCents(p.allocatedAmount));
          throw new ApiError(400, 'EXCEEDS_POCKET', `Isi kantong ini hanya ${inside}. Masukkan nominal maksimal ${inside} untuk ditarik.`, {
            field: 'amount',
            actionHint: 'Tarik Semua',
          });
        }
        next = toCents(p.allocatedAmount) - delta;
      }
      // Virtual only: accounts.balance is never touched here.
      await tx.update(pockets).set({ allocatedAmount: fromCents(next) }).where(owned(id, userId));
      await tx.insert(pocketAllocations).values({ pocketId: id, userId, direction, amount, note: note || null });
      return fromCents(next);
    });
    return c.json({ allocatedAmount }, 201);
  })
  // "Cairkan": release everything back to Saldo Bebas Belanja and close the goal, in one step.
  .post('/:id/cash-out', zValidator('param', idParam, validationHook), async (c) => {
    const { id } = c.req.valid('param');
    const userId = c.var.userId;
    await c.var.db.transaction(async (tx) => {
      const p = await lockPocket(tx, id, userId);
      if (toCents(p.allocatedAmount) > 0n) {
        await tx.insert(pocketAllocations).values({ pocketId: id, userId, direction: 'withdraw', amount: p.allocatedAmount, note: 'Dicairkan' });
      }
      await tx.update(pockets).set({ allocatedAmount: '0.00', status: 'completed', isPriority: false }).where(owned(id, userId));
    });
    return c.json(await pocketResponse(c.var.db, id, userId));
  });
