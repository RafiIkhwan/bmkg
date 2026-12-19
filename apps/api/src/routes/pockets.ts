import { zValidator } from '@hono/zod-validator';
import { and, asc, desc, eq, inArray, ne, sql } from 'drizzle-orm';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { accounts, categories, pocketAccounts, pocketAllocations, pockets, transactions, users } from '../db/schema.ts';
import { jakartaDate } from '../lib/calendar.ts';
import { allPockets, balanceTotals, monthlySurplus, pocketAccountMap, pocketJson } from '../lib/finance.ts';
import { ApiError, idParam, moneySchema, readStrictJsonObject, truncateNote, validationApiError, validationHook, textSchema, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
import { suggestCategory } from '../lib/inbox.ts';
import { computeTargetDateFromMonthly, fitsDecimal15, fromCents, toCents } from '../lib/ledger.ts';
import { resolveAutoCategory } from '../lib/parsers/category-hints.ts';
import { rupiah } from '../lib/rupiah-format.ts';
import { requireAuth } from '../middleware/auth.ts';

const positiveMoney = moneySchema.refine((v) => /[1-9]/.test(v), 'Nominal harus lebih dari 0.');
const id = z.number().int().positive();
const allocationItem = z.object({ accountId: id, amount: positiveMoney });
const absoluteItem = z.object({ accountId: id, amount: moneySchema });
const fields = {
  name: textSchema.trim().min(1, 'Nama kantong wajib diisi.').max(60, 'Nama kantong maksimal 60 karakter.'),
  kind: z.enum(['pocket', 'goal'], 'Jenis harus Kantong Biasa atau Goal.'),
  targetAmount: positiveMoney.nullable(),
  monthlyTarget: moneySchema.nullable(),
  targetDate: z.iso.date('Tanggal target tidak valid.').nullable(),
  isPriority: z.boolean(),
  status: z.enum(['active', 'completed', 'archived'], 'Status tidak valid.'),
};
const createBody = z
  .object({
    ...fields,
    allocations: z.array(allocationItem).optional(),
    allocation: z.object({ amount: positiveMoney, accountIds: z.array(id) }).optional(),
  })
  .omit({ status: true })
  .partial({ targetAmount: true, monthlyTarget: true, targetDate: true, isPriority: true });
const updateBody = z
  .object({ ...fields, allocations: z.array(absoluteItem) })
  .partial()
  .refine((b) => Object.keys(b).length > 0, 'Tidak ada perubahan.');
const allocationBody = z.object({
  direction: z.enum(['allocate', 'withdraw'], 'Pilih Tambah Dana atau Tarik Dana.'),
  amount: positiveMoney.optional(),
  accountId: id.optional(),
  accountIds: z.array(id).optional(),
  allocations: z.array(allocationItem).optional(),
  note: textSchema.trim().max(255, 'Catatan maksimal 255 karakter.').nullish(),
});
const cashOutBody = z.object({
  categoryId: id.nullable().optional(),
  note: textSchema.trim().max(255, 'Catatan maksimal 255 karakter.').nullable().optional(),
  transactedAt: z.iso.datetime({ offset: true, message: 'Tanggal tidak valid.' }).transform((s) => new Date(s)).optional(),
});

type Pocket = typeof pockets.$inferSelect;
type Account = typeof accounts.$inferSelect;
type PlanItem = { accountId: number; cents: bigint };

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Kantong tidak ditemukan.');
const GOAL_LOCKED = new ApiError(
  409,
  'GOAL_LOCKED',
  'Goal ini sudah dicairkan dan terkunci. Riwayatnya tetap bisa dilihat, tetapi tidak bisa diubah lagi.',
);
// Anomalous allocation rows pointing at another user's account are quarantined: they stay
// counted in totals (as an unnamed placeholder) but no operation may move, zero or cash
// them out, and the other user's account is never touched or identified.
const ALLOCATION_CONFLICT = new ApiError(
  409,
  'ALLOCATION_CONFLICT',
  'Sebagian alokasi kantong ini tidak terhubung ke dompetmu, jadi dana itu belum bisa dipindahkan atau dicairkan. Alokasi lain tetap aman; hubungi admin untuk memeriksa data alokasi ini.',
);
const invalid = (code: string, message: string, field?: string) =>
  new ApiError(400, code, message, field ? { field } : {});
const owned = (pocketId: number, userId: number) => and(eq(pockets.id, pocketId), eq(pockets.userId, userId));

async function lockUser(tx: Tx, userId: number) {
  await tx.select({ id: users.id }).from(users).where(eq(users.id, userId)).for('update');
}

async function lockPocketRow(tx: Tx, pocketId: number, userId: number): Promise<Pocket> {
  const [p] = await tx.select().from(pockets).where(owned(pocketId, userId)).for('update');
  if (!p) throw NOT_FOUND;
  return p;
}

async function lockPocketAccountRows(tx: Tx, pocketId: number) {
  return tx
    .select()
    .from(pocketAccounts)
    .where(eq(pocketAccounts.pocketId, pocketId))
    .orderBy(asc(pocketAccounts.accountId))
    .for('update');
}

/** Locks the named accounts of this user in id order; foreign/missing ids are simply absent. */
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

/** Total allocated cents per account across every pocket. */
async function accountAllocatedSums(tx: Tx, ids: number[]): Promise<Map<number, bigint>> {
  const out = new Map<number, bigint>();
  if (ids.length === 0) return out;
  const rows = await tx
    .select({
      accountId: pocketAccounts.accountId,
      total: sql<string>`COALESCE(SUM(${pocketAccounts.allocatedAmount}), 0.00)`,
    })
    .from(pocketAccounts)
    .where(inArray(pocketAccounts.accountId, [...new Set(ids)]))
    .groupBy(pocketAccounts.accountId);
  for (const r of rows) out.set(r.accountId, toCents(String(r.total)));
  return out;
}

const freeOf = (account: Account, sums: Map<number, bigint>) =>
  toCents(account.balance) - (sums.get(account.id) ?? 0n);

function exceedsAccountFree(account: Account, free: bigint, field: string) {
  const shown = rupiah(free > 0n ? free : 0n);
  return new ApiError(
    400,
    'EXCEEDS_ACCOUNT_FREE_BALANCE',
    `Saldo bebas ${account.name} hanya ${shown}. Kurangi nominal untuk dompet ini atau pilih dompet lain.`,
    { field, details: [{ field, message: `Maksimal ${shown} dari saldo bebas ${account.name}.` }] },
  );
}

function requireAccount(map: Map<number, Account>, accountId: number, field: string): Account {
  const account = map.get(accountId);
  if (!account) throw invalid('INVALID_ACCOUNT', 'Akun tidak ditemukan.', field);
  return account;
}

function requireAllocatable(account: Account, field: string) {
  if (account.isArchived) throw invalid('INVALID_ACCOUNT', `Akun ${account.name} sudah diarsipkan.`, field);
}

function checkDuplicates(ids: number[], field: string) {
  if (new Set(ids).size !== ids.length) {
    throw invalid('VALIDATION', 'Dompet yang sama tidak boleh muncul dua kali dalam satu alokasi.', field);
  }
}

const ONE_WAY = 'Pilih satu cara alokasi: per dompet, satu dompet, atau distribusi otomatis.';

/**
 * Plans an allocate across explicit items or an ordered distribution. Validates ownership,
 * archived state and per-account free balance; throws before anything is written.
 */
function planAllocate(
  form:
    | { kind: 'explicit'; items: { accountId: number; amount: string }[]; field: string; idsField?: string }
    | { kind: 'distribution'; amount: string; accountIds: number[]; field: string; idsField: string },
  accountMap: Map<number, Account>,
  sums: Map<number, bigint>,
): PlanItem[] {
  if (form.kind === 'explicit') {
    return form.items.map((item) => {
      const account = requireAccount(accountMap, item.accountId, form.idsField ?? form.field);
      requireAllocatable(account, form.idsField ?? form.field);
      const cents = toCents(item.amount);
      const free = freeOf(account, sums);
      if (cents > free) throw exceedsAccountFree(account, free, form.field);
      return { accountId: item.accountId, cents };
    });
  }
  const chosen = form.accountIds.map((accountId) => {
    const account = requireAccount(accountMap, accountId, form.idsField);
    requireAllocatable(account, form.idsField);
    return account;
  });
  const total = toCents(form.amount);
  const totalFree = chosen.reduce((sum, a) => sum + (freeOf(a, sums) > 0n ? freeOf(a, sums) : 0n), 0n);
  if (total > totalFree) {
    throw new ApiError(
      400,
      'EXCEEDS_ACCOUNT_FREE_BALANCE',
      `Total saldo bebas dompet terpilih hanya ${rupiah(totalFree > 0n ? totalFree : 0n)}. Kurangi nominal atau pilih dompet lain.`,
      { field: form.field },
    );
  }
  let remaining = total;
  const plan: PlanItem[] = [];
  for (const account of chosen) {
    if (remaining === 0n) break;
    const free = freeOf(account, sums);
    const fill = remaining < free ? remaining : free > 0n ? free : 0n;
    if (fill > 0n) {
      plan.push({ accountId: account.id, cents: fill });
      remaining -= fill;
    }
  }
  return plan;
}

/** Plans a withdraw against the pocket's current per-account rows. Archived accounts may give back. */
function planWithdraw(
  form:
    | { kind: 'explicit'; items: { accountId: number; amount: string }[]; field: string; idsField?: string }
    | { kind: 'distribution'; amount: string; accountIds: number[]; field: string; idsField: string },
  accountMap: Map<number, Account>,
  rowMap: Map<number, bigint>,
): PlanItem[] {
  const exceeds = (inside: bigint, where: string, field: string) =>
    new ApiError(
      400,
      'EXCEEDS_POCKET',
      `Isi kantong ini ${where} hanya ${rupiah(inside)}. Masukkan nominal maksimal ${rupiah(inside)} untuk ditarik.`,
      { field, actionHint: 'Tarik Semua' },
    );
  if (form.kind === 'explicit') {
    return form.items.map((item) => {
      const account = requireAccount(accountMap, item.accountId, form.idsField ?? form.field);
      const inside = rowMap.get(item.accountId) ?? 0n;
      const cents = toCents(item.amount);
      if (cents > inside) throw exceeds(inside, `di ${account.name}`, form.field);
      return { accountId: item.accountId, cents };
    });
  }
  const chosen = form.accountIds.map((accountId) => requireAccount(accountMap, accountId, form.idsField));
  const total = toCents(form.amount);
  const insideTotal = chosen.reduce((sum, a) => sum + (rowMap.get(a.id) ?? 0n), 0n);
  if (total > insideTotal) throw exceeds(insideTotal, 'di dompet terpilih', form.field);
  let remaining = total;
  const plan: PlanItem[] = [];
  for (const account of chosen) {
    if (remaining === 0n) break;
    const inside = rowMap.get(account.id) ?? 0n;
    const take = remaining < inside ? remaining : inside;
    if (take > 0n) {
      plan.push({ accountId: account.id, cents: take });
      remaining -= take;
    }
  }
  return plan;
}

async function applyPlan(tx: Tx, pocketId: number, plan: PlanItem[], sign: 1n | -1n, rowMap: Map<number, bigint>) {
  for (const item of plan) {
    const next = (rowMap.get(item.accountId) ?? 0n) + sign * item.cents;
    if (!fitsDecimal15(next)) throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
    if (rowMap.has(item.accountId)) {
      await tx
        .update(pocketAccounts)
        .set({ allocatedAmount: fromCents(next) })
        .where(and(eq(pocketAccounts.pocketId, pocketId), eq(pocketAccounts.accountId, item.accountId)));
    } else {
      await tx.insert(pocketAccounts).values({ pocketId, accountId: item.accountId, allocatedAmount: fromCents(next) });
    }
    rowMap.set(item.accountId, next);
  }
}

type GoalFields = {
  name: string;
  kind: 'pocket' | 'goal';
  targetAmount: string | null;
  monthlyTarget: string | null;
  targetDate: string | null;
  isPriority: boolean;
  status: Pocket['status'];
};

/**
 * Normalises pocket/goal fields. A monthly target above zero makes the backend the authority
 * on targetDate (recomputed when `recomputeDate`), ignoring any client-sent date.
 */
function normalize(f: GoalFields, allocatedCents: bigint, recomputeDate: boolean): GoalFields {
  if (f.kind === 'pocket') {
    return { ...f, targetAmount: null, monthlyTarget: null, targetDate: null, isPriority: false };
  }
  if (!f.targetAmount) throw invalid('VALIDATION', 'Goal butuh target nominal.');
  const targetAmount = fromCents(toCents(f.targetAmount));
  const monthlyCents = f.monthlyTarget ? toCents(f.monthlyTarget) : 0n;
  const monthlyTarget = monthlyCents > 0n ? fromCents(monthlyCents) : null;
  let targetDate = f.targetDate;
  if (monthlyTarget && recomputeDate) {
    const computed = computeTargetDateFromMonthly(
      { allocated: fromCents(allocatedCents), target: targetAmount, monthlyTarget },
      jakartaDate(new Date()),
    );
    if (!computed) {
      throw invalid(
        'VALIDATION',
        'Target per Bulan terlalu kecil untuk target ini. Naikkan Target per Bulan, lalu coba lagi.',
        'monthlyTarget',
      );
    }
    targetDate = computed.targetDate;
  }
  return { ...f, targetAmount, monthlyTarget, targetDate, isPriority: f.isPriority && f.status === 'active' };
}

async function pocketResponse(db: Db, pocketId: number, userId: number) {
  const now = new Date();
  const [[row], surplus, map] = await Promise.all([
    db.select().from(pockets).where(owned(pocketId, userId)),
    monthlySurplus(db, userId, now),
    pocketAccountMap(db, userId, [pocketId]),
  ]);
  return { pocket: pocketJson(row, surplus.cents, now, map.get(pocketId) ?? []) };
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
    const [list, totals, surplus, map] = await Promise.all([
      allPockets(db, userId),
      balanceTotals(db, userId),
      monthlySurplus(db, userId, now),
      pocketAccountMap(db, userId),
    ]);
    const free = totals.total - totals.allocated;
    return c.json({
      pockets: list.map((p) => pocketJson(p, surplus.cents, now, map.get(p.id) ?? [])),
      summary: {
        totalBalance: fromCents(totals.total),
        allocated: fromCents(totals.allocated),
        // Free-to-spend balance = total real balance - total allocated funds (negative = allocation deficit)
        freeBalance: fromCents(free),
        monthlySurplus: surplus.cents === null ? null : fromCents(surplus.cents),
        surplusSource: surplus.source,
        monthlySavingTarget:
          surplus.monthlySavingTarget === null ? null : fromCents(toCents(surplus.monthlySavingTarget)),
      },
    });
  })
  .post('/', strictJsonBody, zValidator('json', createBody, validationHook), async (c) => {
    const userId = c.var.userId;
    const b = c.req.valid('json');
    const pocketId = await c.var.db.transaction(async (tx) => {
      await lockUser(tx, userId);
      if (b.allocations !== undefined && b.allocation !== undefined) throw invalid('VALIDATION', ONE_WAY, 'allocations');
      let plan: PlanItem[] = [];
      if (b.allocations !== undefined && b.allocations.length > 0) {
        checkDuplicates(b.allocations.map((a) => a.accountId), 'allocations');
        const accountMap = await lockAccounts(tx, userId, b.allocations.map((a) => a.accountId));
        const sums = await accountAllocatedSums(tx, [...accountMap.keys()]);
        plan = planAllocate({ kind: 'explicit', items: b.allocations, field: 'allocations' }, accountMap, sums);
      } else if (b.allocation !== undefined) {
        if (b.allocation.accountIds.length === 0) {
          throw invalid('VALIDATION', 'Pilih minimal satu dompet untuk alokasi ini.', 'accountIds');
        }
        checkDuplicates(b.allocation.accountIds, 'accountIds');
        const accountMap = await lockAccounts(tx, userId, b.allocation.accountIds);
        const sums = await accountAllocatedSums(tx, [...accountMap.keys()]);
        plan = planAllocate(
          { kind: 'distribution', amount: b.allocation.amount, accountIds: b.allocation.accountIds, field: 'allocation.amount', idsField: 'accountIds' },
          accountMap,
          sums,
        );
      }
      const total = plan.reduce((sum, item) => sum + item.cents, 0n);
      if (!fitsDecimal15(total)) throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      const fields = normalize(
        {
          name: b.name,
          kind: b.kind,
          targetAmount: b.targetAmount ?? null,
          monthlyTarget: b.monthlyTarget ?? null,
          targetDate: b.targetDate ?? null,
          isPriority: b.isPriority ?? false,
          status: 'active',
        },
        total,
        true,
      );
      const [{ id: newId }] = await tx
        .insert(pockets)
        .values({ userId, ...fields, allocatedAmount: fromCents(total) })
        .$returningId();
      await applyPlan(tx, newId, plan, 1n, new Map());
      if (total > 0n) {
        await tx.insert(pocketAllocations).values({ pocketId: newId, userId, direction: 'allocate', amount: fromCents(total), note: null });
      }
      if (fields.isPriority) await clearOtherPriority(tx, userId, newId);
      return newId;
    });
    return c.json(await pocketResponse(c.var.db, pocketId, userId), 201);
  })
  .patch('/:id', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', updateBody, validationHook), async (c) => {
    const { id: pocketId } = c.req.valid('param');
    const userId = c.var.userId;
    const b = c.req.valid('json');
    await c.var.db.transaction(async (tx) => {
      await lockUser(tx, userId);
      // Archived pockets stay editable here so they can be restored with status "active".
      const cur = await lockPocketRow(tx, pocketId, userId);
      if (cur.lockedAt) throw GOAL_LOCKED;
      if (b.kind !== undefined && b.kind !== cur.kind) {
        throw invalid(
          'KIND_IMMUTABLE',
          'Jenis Kantong/Goal tidak bisa diubah setelah dibuat. Buat kantong atau goal baru bila jenisnya berbeda.',
          'kind',
        );
      }
      const items = b.allocations ?? [];
      checkDuplicates(items.map((a) => a.accountId), 'allocations');
      const rows = await lockPocketAccountRows(tx, pocketId);
      const rowMap = new Map(rows.map((r) => [r.accountId, toCents(r.allocatedAmount)]));
      const accountMap = await lockAccounts(tx, userId, [...items.map((a) => a.accountId), ...rows.map((r) => r.accountId)]);
      const sums = await accountAllocatedSums(tx, [...accountMap.keys()]);

      const deltas = items.map((item) => ({
        accountId: item.accountId,
        desired: toCents(item.amount),
        delta: toCents(item.amount) - (rowMap.get(item.accountId) ?? 0n),
      }));
      const netDelta = deltas.reduce((sum, d) => sum + d.delta, 0n);
      // Withdrawing from a completed goal (without an explicit status) reactivates it.
      const status: Pocket['status'] =
        b.status ??
        (cur.kind === 'goal' && cur.status === 'completed' && deltas.some((d) => d.delta < 0n) ? 'active' : cur.status);

      for (const d of deltas) {
        const account = requireAccount(accountMap, d.accountId, 'allocations');
        if (d.delta > 0n) {
          requireAllocatable(account, 'allocations');
          if (status === 'archived') {
            throw invalid('VALIDATION', 'Tidak bisa menambah alokasi saat mengarsipkan kantong.', 'allocations');
          }
          if (status === 'completed') {
            throw invalid('POCKET_INACTIVE', 'Kantong ini sudah selesai. Aktifkan lagi untuk menambah dana.');
          }
          const free = freeOf(account, sums);
          if (d.delta > free) throw exceedsAccountFree(account, free, 'allocations');
        }
      }
      // The stored total is always re-derived from the allocation rows, never from the
      // previous pockets.allocated_amount: a desynced (manually edited) total heals to
      // SUM(pocket_accounts) instead of propagating, going negative, or leaving rows
      // behind on archive. Archiving therefore zeroes and records the row sum itself.
      const rowSum = [...rowMap.values()].reduce((sum, cents) => sum + cents, 0n);
      // Archiving auto-withdraws every row; a quarantined foreign row must never be zeroed.
      if (status === 'archived' && rows.some((r) => toCents(r.allocatedAmount) > 0n && !accountMap.has(r.accountId))) {
        throw ALLOCATION_CONFLICT;
      }
      const allocatedBeforeArchive = rowSum + netDelta;
      // The history entries write |netDelta| and the archive remainder themselves:
      // anomalous rows can make either overflow DECIMAL(15,2) even when the other fits.
      if (!fitsDecimal15(allocatedBeforeArchive) || !fitsDecimal15(netDelta)) {
        throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      }

      const monthlySent = b.monthlyTarget !== undefined;
      const monthlyFinal = monthlySent ? (b.monthlyTarget ?? null) : cur.monthlyTarget;
      const targetFinal = b.targetAmount !== undefined ? b.targetAmount : cur.targetAmount;
      // The auto targetDate basis is the allocation this PATCH ends with: archiving
      // auto-withdraws whatever the explicit decreases left, so an archived goal ends
      // at zero. Archiving by itself never recomputes the stored date, though, so a
      // small stored monthlyTarget cannot block the archive; only an explicit
      // monthlyTarget/targetAmount/targetDate change recomputes (on the final basis).
      const allocatedFinalBasis = status === 'archived' ? 0n : allocatedBeforeArchive;
      const recomputeDate =
        cur.kind === 'goal' &&
        !!monthlyFinal &&
        toCents(monthlyFinal) > 0n &&
        (monthlySent ||
          b.targetDate !== undefined ||
          (targetFinal !== null && cur.targetAmount !== null && toCents(targetFinal) !== toCents(cur.targetAmount)) ||
          (status !== 'archived' && netDelta !== 0n));
      const fields = normalize(
        {
          name: b.name ?? cur.name,
          kind: cur.kind,
          targetAmount: targetFinal,
          monthlyTarget: monthlyFinal,
          targetDate: monthlyFinal && toCents(monthlyFinal) > 0n ? cur.targetDate : b.targetDate !== undefined ? b.targetDate : cur.targetDate,
          isPriority: b.isPriority ?? cur.isPriority,
          status,
        },
        allocatedFinalBasis,
        recomputeDate,
      );

      for (const d of deltas) {
        if (d.delta === 0n) continue;
        if (rowMap.has(d.accountId)) {
          await tx
            .update(pocketAccounts)
            .set({ allocatedAmount: fromCents(d.desired) })
            .where(and(eq(pocketAccounts.pocketId, pocketId), eq(pocketAccounts.accountId, d.accountId)));
        } else if (d.desired > 0n) {
          await tx.insert(pocketAccounts).values({ pocketId, accountId: d.accountId, allocatedAmount: fromCents(d.desired) });
        }
        rowMap.set(d.accountId, d.desired);
      }
      if (netDelta !== 0n) {
        await tx.insert(pocketAllocations).values({
          pocketId,
          userId,
          direction: netDelta > 0n ? 'allocate' : 'withdraw',
          amount: fromCents(netDelta > 0n ? netDelta : -netDelta),
          note: null,
        });
      }
      let allocatedFinal = allocatedBeforeArchive;
      if (status === 'archived') {
        // Archiving returns whatever is left to each source account's free balance.
        if (allocatedBeforeArchive > 0n) {
          await tx
            .update(pocketAccounts)
            .set({ allocatedAmount: '0.00' })
            .where(eq(pocketAccounts.pocketId, pocketId));
          await tx.insert(pocketAllocations).values({
            pocketId,
            userId,
            direction: 'withdraw',
            amount: fromCents(allocatedBeforeArchive),
            note: 'Dikembalikan saat diarsipkan',
          });
        }
        allocatedFinal = 0n;
      }
      await tx.update(pockets).set({ ...fields, allocatedAmount: fromCents(allocatedFinal) }).where(owned(pocketId, userId));
      if (fields.isPriority) await clearOtherPriority(tx, userId, pocketId);
    });
    return c.json(await pocketResponse(c.var.db, pocketId, userId));
  })
  .get('/:id/allocations', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { id: pocketId } = c.req.valid('param');
    const { db, userId } = c.var;
    const [p] = await db.select({ id: pockets.id }).from(pockets).where(owned(pocketId, userId));
    if (!p) throw NOT_FOUND;
    const rows = await db
      .select()
      .from(pocketAllocations)
      .where(and(eq(pocketAllocations.pocketId, pocketId), eq(pocketAllocations.userId, userId)))
      .orderBy(desc(pocketAllocations.createdAt), desc(pocketAllocations.id))
      .limit(50);
    return c.json({
      allocations: rows.map((a) => ({
        id: a.id,
        direction: a.direction,
        amount: fromCents(toCents(a.amount)),
        note: a.note,
        createdAt: a.createdAt,
      })),
    });
  })
  .post('/:id/allocations', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', allocationBody, validationHook), async (c) => {
    const { id: pocketId } = c.req.valid('param');
    const userId = c.var.userId;
    const b = c.req.valid('json');
    const result = await c.var.db.transaction(async (tx) => {
      await lockUser(tx, userId);
      const p = await lockPocketRow(tx, pocketId, userId);
      if (p.lockedAt) throw GOAL_LOCKED;
      if (p.status === 'archived') throw NOT_FOUND;
      const forms = [b.allocations !== undefined, b.accountId !== undefined, b.accountIds !== undefined].filter(Boolean).length;
      if (forms > 1) throw invalid('VALIDATION', ONE_WAY, 'allocations');
      if (b.direction === 'allocate' && p.status !== 'active') {
        throw invalid('POCKET_INACTIVE', 'Kantong ini sudah selesai. Aktifkan lagi untuk menambah dana.');
      }

      let total: bigint;
      if (b.allocations !== undefined) {
        if (b.allocations.length === 0) throw invalid('VALIDATION', 'Pilih minimal satu dompet untuk alokasi ini.', 'allocations');
        checkDuplicates(b.allocations.map((a) => a.accountId), 'allocations');
        total = b.allocations.reduce((sum, a) => sum + toCents(a.amount), 0n);
        if (b.amount !== undefined && toCents(b.amount) !== total) {
          throw invalid('VALIDATION', 'Total nominal tidak sama dengan jumlah alokasi per dompet.', 'amount');
        }
      } else {
        if (b.amount === undefined) throw invalid('VALIDATION', 'Nominal harus lebih dari 0.', 'amount');
        total = toCents(b.amount);
        if (b.accountIds !== undefined) {
          if (b.accountIds.length === 0) throw invalid('VALIDATION', 'Pilih minimal satu dompet untuk alokasi ini.', 'accountIds');
          checkDuplicates(b.accountIds, 'accountIds');
        }
      }

      const rows = await lockPocketAccountRows(tx, pocketId);
      const rowMap = new Map(rows.map((r) => [r.accountId, toCents(r.allocatedAmount)]));
      const rowSum = [...rowMap.values()].reduce((sum, cents) => sum + cents, 0n);
      let accountIds: number[];
      if (b.allocations !== undefined) accountIds = b.allocations.map((a) => a.accountId);
      else if (b.accountId !== undefined) accountIds = [b.accountId];
      else if (b.accountIds !== undefined) accountIds = b.accountIds;
      else if (b.direction === 'allocate') {
        const active = await tx
          .select({ id: accounts.id })
          .from(accounts)
          .where(and(eq(accounts.userId, userId), eq(accounts.isArchived, false)));
        accountIds = active.map((a) => a.id);
      } else {
        accountIds = rows.filter((r) => toCents(r.allocatedAmount) > 0n).map((r) => r.accountId);
      }
      const accountMap = await lockAccounts(tx, userId, accountIds);
      const sums = await accountAllocatedSums(tx, [...accountMap.keys()]);

      let plan: PlanItem[];
      if (b.direction === 'allocate') {
        if (b.allocations !== undefined) {
          plan = planAllocate({ kind: 'explicit', items: b.allocations, field: 'allocations' }, accountMap, sums);
        } else if (b.accountId !== undefined) {
          plan = planAllocate(
            { kind: 'explicit', items: [{ accountId: b.accountId, amount: b.amount! }], field: 'amount', idsField: 'accountId' },
            accountMap,
            sums,
          );
        } else if (b.accountIds !== undefined) {
          plan = planAllocate(
            { kind: 'distribution', amount: b.amount!, accountIds: b.accountIds, field: 'amount', idsField: 'accountIds' },
            accountMap,
            sums,
          );
        } else {
          // Legacy clients send only an amount: keep the old EXCEEDS_FREE_BALANCE error and
          // distribute over active accounts, largest free balance first. The limit is the
          // distributable capacity (sum of positive free balances of active accounts, from
          // the allocation rows), not the global total-minus-allocated figure: allocations
          // parked on archived accounts, a deficit account, or a desynced stored total must
          // neither shrink nor inflate what this distribution can actually place.
          const ordered = [...accountMap.values()].sort((a, z) => {
            const byFree = freeOf(z, sums) > freeOf(a, sums) ? 1 : freeOf(z, sums) < freeOf(a, sums) ? -1 : 0;
            return byFree !== 0 ? byFree : a.id - z.id;
          });
          const capacity = ordered.reduce((sum, a) => sum + (freeOf(a, sums) > 0n ? freeOf(a, sums) : 0n), 0n);
          if (total > capacity) {
            const free = rupiah(capacity);
            throw new ApiError(
              400,
              'EXCEEDS_FREE_BALANCE',
              `Sisa Aman Dipakai hanya ${free}. Kurangi nominal atau tarik dana dari kantong lain dulu.`,
              { field: 'amount', actionHint: 'Maks', details: [{ field: 'amount', message: `Maksimal ${free} dari saldo Aman Dipakai.` }] },
            );
          }
          plan = planAllocate(
            { kind: 'distribution', amount: b.amount!, accountIds: ordered.map((a) => a.id), field: 'amount', idsField: 'accountIds' },
            accountMap,
            sums,
          );
        }
      } else if (b.allocations !== undefined) {
        plan = planWithdraw({ kind: 'explicit', items: b.allocations, field: 'allocations' }, accountMap, rowMap);
      } else if (b.accountId !== undefined) {
        plan = planWithdraw(
          { kind: 'explicit', items: [{ accountId: b.accountId, amount: b.amount! }], field: 'amount', idsField: 'accountId' },
          accountMap,
          rowMap,
        );
      } else if (b.accountIds !== undefined) {
        plan = planWithdraw(
          { kind: 'distribution', amount: b.amount!, accountIds: b.accountIds, field: 'amount', idsField: 'accountIds' },
          accountMap,
          rowMap,
        );
      } else {
        // Only rows on the user's own accounts can be withdrawn; a quarantined foreign
        // row neither blocks withdrawing the rest nor counts as withdrawable.
        const ownRows = [...rowMap.entries()].filter(([accountId, cents]) => cents > 0n && accountMap.has(accountId));
        const ownSum = ownRows.reduce((sum, [, cents]) => sum + cents, 0n);
        if (total > ownSum) {
          const inside = rupiah(ownSum);
          throw new ApiError(
            400,
            'EXCEEDS_POCKET',
            `Isi kantong ini hanya ${inside}. Masukkan nominal maksimal ${inside} untuk ditarik.`,
            { field: 'amount', actionHint: 'Tarik Semua' },
          );
        }
        const ordered = ownRows
          .sort((a, z) => (z[1] > a[1] ? 1 : z[1] < a[1] ? -1 : a[0] - z[0]))
          .map(([accountId]) => accountId);
        plan = planWithdraw(
          { kind: 'distribution', amount: b.amount!, accountIds: ordered, field: 'amount', idsField: 'accountIds' },
          accountMap,
          rowMap,
        );
      }

      // Re-derive the stored total from the rows after this move (see PATCH): a desynced
      // pockets.allocated_amount heals instead of going negative or inflating freeBalance.
      const next = rowSum + (b.direction === 'allocate' ? total : -total);
      // The history entry writes `total` itself: a multi-account withdraw from anomalous
      // rows can overflow DECIMAL(15,2) even when the resulting allocated total fits.
      if (!fitsDecimal15(next) || !fitsDecimal15(total)) {
        throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      }
      await applyPlan(tx, pocketId, plan, b.direction === 'allocate' ? 1n : -1n, rowMap);
      const status: Pocket['status'] =
        b.direction === 'withdraw' && p.kind === 'goal' && p.status === 'completed' ? 'active' : p.status;
      await tx
        .update(pockets)
        .set({ allocatedAmount: fromCents(next), status, ...(status !== p.status ? { isPriority: false } : {}) })
        .where(owned(pocketId, userId));
      await tx.insert(pocketAllocations).values({
        pocketId,
        userId,
        direction: b.direction,
        amount: fromCents(total),
        note: b.note || null,
      });
      return {
        allocatedAmount: fromCents(next),
        accounts: [...plan]
          .sort((a, z) => a.accountId - z.accountId)
          .map((item) => ({
            accountId: item.accountId,
            accountName: accountMap.get(item.accountId)!.name,
            allocatedAmount: fromCents(rowMap.get(item.accountId) ?? 0n),
          })),
      };
    });
    return c.json(result, 201);
  })
  // "Cairkan": one expense transaction per source account, then the goal locks forever.
  .post('/:id/cash-out', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { id: pocketId } = c.req.valid('param');
    const userId = c.var.userId;
    // Body is optional, but when present it goes through the same strict JSON ingress
    // as every other route: invalid UTF-8, broken syntax and non-object bodies all
    // answer with the shared spec messages instead of a divergent local parse.
    const raw = await readStrictJsonObject(c, { allowEmpty: true });
    const parsed = cashOutBody.safeParse(raw);
    if (!parsed.success) throw validationApiError(parsed.error.issues);
    const b = parsed.data;
    const createdTransactionIds = await c.var.db.transaction(async (tx) => {
      await lockUser(tx, userId);
      const p = await lockPocketRow(tx, pocketId, userId);
      if (p.lockedAt) throw GOAL_LOCKED;
      if (p.status === 'archived') throw NOT_FOUND;
      if (p.kind !== 'goal') {
        throw invalid('INVALID_POCKET', 'Pencairan hanya untuk Goal. Kantong biasa bisa ditarik atau dipakai langsung.');
      }
      const rows = (await lockPocketAccountRows(tx, pocketId)).filter((r) => toCents(r.allocatedAmount) > 0n);
      const accountMap = await lockAccounts(tx, userId, rows.map((r) => r.accountId));
      // A quarantined foreign row can never be cashed out (that would debit another
      // user's account); fail the whole cash-out as a conflict, before any write.
      if (rows.some((r) => !accountMap.has(r.accountId))) throw ALLOCATION_CONFLICT;

      let categoryId: number;
      if (b.categoryId != null) {
        const [cat] = await tx
          .select()
          .from(categories)
          .where(and(eq(categories.id, b.categoryId), eq(categories.userId, userId)));
        if (!cat) throw invalid('INVALID_CATEGORY', 'Kategori tidak ditemukan.', 'categoryId');
        if (cat.type !== 'expense') throw invalid('INVALID_CATEGORY', 'Kategori tidak sesuai dengan tipe transaksi.', 'categoryId');
        if (cat.isArchived) throw invalid('INVALID_CATEGORY', `Kategori ${cat.name} sudah diarsipkan.`, 'categoryId');
        categoryId = cat.id;
      } else {
        const suggested = await suggestCategory(tx, userId, 'expense', resolveAutoCategory('expense', p.name));
        if (!suggested) {
          throw invalid('INVALID_CATEGORY', 'Kategori sistem belum tersedia di akunmu. Keluar lalu masuk lagi, atau hubungi admin.');
        }
        categoryId = suggested;
      }

      for (const row of rows) {
        const account = accountMap.get(row.accountId)!;
        if (toCents(account.balance) < toCents(row.allocatedAmount)) {
          throw new ApiError(
            409,
            'INSUFFICIENT_BALANCE',
            `Saldo ${account.name} tidak cukup untuk mencairkan alokasi ${rupiah(toCents(row.allocatedAmount))}. Saldo dompet itu ${rupiah(toCents(account.balance))}. Tambah saldo atau tarik sebagian alokasi dulu, lalu coba lagi.`,
          );
        }
      }

      // The history entry writes the row total itself: anomalous rows whose SUM exceeds
      // DECIMAL(15,2) (while pockets.allocated_amount stays small) must be a contract
      // error before the first write, never a DB overflow 500 mid-cash-out.
      const total = rows.reduce((sum, row) => sum + toCents(row.allocatedAmount), 0n);
      if (total > 0n && !fitsDecimal15(total)) {
        throw invalid('OUT_OF_RANGE', 'Nominal melebihi batas yang didukung.');
      }

      const now = new Date();
      const note = truncateNote(b.note?.trim() ? b.note.trim() : `Pencairan Goal: ${p.name}`);
      const ids: number[] = [];
      for (const row of rows) {
        const cents = toCents(row.allocatedAmount);
        const account = accountMap.get(row.accountId)!;
        const [{ id: txId }] = await tx
          .insert(transactions)
          .values({
            userId,
            accountId: row.accountId,
            categoryId,
            type: 'expense',
            amount: fromCents(cents),
            adminFee: '0.00',
            note,
            source: 'manual',
            pocketId,
            pocketDeductionAmount: fromCents(cents),
            transactedAt: b.transactedAt ?? now,
          })
          .$returningId();
        ids.push(txId);
        await tx
          .update(accounts)
          .set({ balance: fromCents(toCents(account.balance) - cents) })
          .where(eq(accounts.id, row.accountId));
        await tx
          .update(pocketAccounts)
          .set({ allocatedAmount: '0.00' })
          .where(and(eq(pocketAccounts.pocketId, pocketId), eq(pocketAccounts.accountId, row.accountId)));
      }
      if (total > 0n) {
        await tx.insert(pocketAllocations).values({
          pocketId,
          userId,
          direction: 'withdraw',
          amount: fromCents(total),
          note: 'Dicairkan ke transaksi keluar',
        });
      }
      await tx
        .update(pockets)
        .set({ allocatedAmount: '0.00', status: 'completed', isPriority: false, lockedAt: now })
        .where(owned(pocketId, userId));
      return ids;
    });
    const { pocket } = await pocketResponse(c.var.db, pocketId, userId);
    return c.json({ pocket, createdTransactionIds });
  });
