import { and, asc, eq, gt, inArray } from 'drizzle-orm';
import type { Db } from '../db/client.ts';
import { accounts, pocketAccounts, pockets, users } from '../db/schema.ts';
import { fromCents, toCents } from './ledger.ts';

type AccountRow = typeof accounts.$inferSelect;

/**
 * Places pre-multi-wallet pocket allocations into pocket_accounts so that
 * SUM(pocket_accounts) = pockets.allocated_amount for every pocket. Idempotent: a pocket
 * whose rows already add up is skipped. Runs in one transaction; allocation operations lock
 * the user row first, so two instances starting together serialise on the same locks.
 */
export async function backfillPocketAccounts(db: Db): Promise<void> {
  await db.transaction(async (tx) => {
    const allocatedPocketUsers = tx
      .select({ id: pockets.userId })
      .from(pockets)
      .where(gt(pockets.allocatedAmount, '0'));
    const lockedUsers = await tx
      .select({ id: users.id })
      .from(users)
      .where(inArray(users.id, allocatedPocketUsers))
      .orderBy(asc(users.id))
      .for('update');
    if (lockedUsers.length === 0) return;
    const userIds = lockedUsers.map((u) => u.id);

    const lockedPockets = await tx
      .select()
      .from(pockets)
      .where(and(inArray(pockets.userId, userIds), gt(pockets.allocatedAmount, '0')))
      .orderBy(asc(pockets.createdAt), asc(pockets.id))
      .for('update');
    if (lockedPockets.length === 0) return;
    const pocketIds = lockedPockets.map((p) => p.id);

    const existingRows = await tx
      .select()
      .from(pocketAccounts)
      .where(inArray(pocketAccounts.pocketId, pocketIds))
      .orderBy(asc(pocketAccounts.accountId))
      .for('update');

    const lockedAccounts = await tx
      .select()
      .from(accounts)
      .where(inArray(accounts.userId, userIds))
      .orderBy(asc(accounts.id))
      .for('update');

    // Current allocation totals per account (all pockets of these users), in cents.
    const accountAllocated = new Map<number, bigint>();
    if (lockedAccounts.length > 0) {
      const allRows = await tx
        .select({ accountId: pocketAccounts.accountId, allocatedAmount: pocketAccounts.allocatedAmount })
        .from(pocketAccounts)
        .where(inArray(pocketAccounts.accountId, lockedAccounts.map((a) => a.id)));
      for (const r of allRows) accountAllocated.set(r.accountId, (accountAllocated.get(r.accountId) ?? 0n) + toCents(r.allocatedAmount));
    }
    const rowByKey = new Map<string, bigint>();
    const pocketSum = new Map<number, bigint>();
    for (const r of existingRows) {
      rowByKey.set(`${r.pocketId}:${r.accountId}`, toCents(r.allocatedAmount));
      pocketSum.set(r.pocketId, (pocketSum.get(r.pocketId) ?? 0n) + toCents(r.allocatedAmount));
    }
    const accountsByUser = new Map<number, AccountRow[]>();
    for (const a of lockedAccounts) {
      const list = accountsByUser.get(a.userId) ?? [];
      list.push(a);
      accountsByUser.set(a.userId, list);
    }

    for (const pocket of lockedPockets) {
      const need = toCents(pocket.allocatedAmount) - (pocketSum.get(pocket.id) ?? 0n);
      if (need === 0n) continue;
      if (need < 0n) {
        // Manual-data anomaly: never destroy allocation to force the sum down.
        console.error(`pocket_accounts backfill skipped pocket ${pocket.id}: rows exceed allocated_amount`);
        continue;
      }
      let userAccounts = accountsByUser.get(pocket.userId) ?? [];
      if (userAccounts.length === 0) {
        // Legacy allocation with no wallet at all: one archived holder wallet, created once.
        const taken = new Set(userAccounts.map((a) => a.name));
        let name = 'Alokasi Belum Terhubung';
        if (taken.has(name)) {
          name = 'Alokasi Belum Terhubung (Migrasi)';
          for (let n = 2; taken.has(name); n++) name = `Alokasi Belum Terhubung (Migrasi ${n})`;
        }
        const [{ id }] = await tx
          .insert(accounts)
          .values({ userId: pocket.userId, name: name.slice(0, 60), type: 'cash', balance: '0.00', isArchived: true })
          .$returningId();
        const [holder] = await tx.select().from(accounts).where(eq(accounts.id, id));
        userAccounts = [holder];
        accountsByUser.set(pocket.userId, userAccounts);
      }
      const active = userAccounts.filter((a) => !a.isArchived);
      const candidates = [...(active.length > 0 ? active : userAccounts)].sort((a, b) => {
        const byBalance = toCents(b.balance) > toCents(a.balance) ? 1 : toCents(b.balance) < toCents(a.balance) ? -1 : 0;
        if (byBalance !== 0) return byBalance;
        const byCreated = a.createdAt.getTime() - b.createdAt.getTime();
        return byCreated !== 0 ? byCreated : a.id - b.id;
      });

      let remaining = need;
      const additions = new Map<number, bigint>();
      for (const candidate of candidates) {
        if (remaining === 0n) break;
        const capacity = toCents(candidate.balance) - (accountAllocated.get(candidate.id) ?? 0n);
        const fill = remaining < (capacity > 0n ? capacity : 0n) ? remaining : capacity > 0n ? capacity : 0n;
        if (fill > 0n) {
          additions.set(candidate.id, fill);
          remaining -= fill;
        }
      }
      if (remaining > 0n) {
        // Deficit legacy data: the remainder lands on the first candidate so the sum stays exact.
        const first = candidates[0].id;
        additions.set(first, (additions.get(first) ?? 0n) + remaining);
      }
      for (const [accountId, add] of additions) {
        const key = `${pocket.id}:${accountId}`;
        const existing = rowByKey.get(key);
        if (existing === undefined) {
          await tx.insert(pocketAccounts).values({ pocketId: pocket.id, accountId, allocatedAmount: fromCents(add) });
          rowByKey.set(key, add);
        } else {
          await tx
            .update(pocketAccounts)
            .set({ allocatedAmount: fromCents(existing + add) })
            .where(and(eq(pocketAccounts.pocketId, pocket.id), eq(pocketAccounts.accountId, accountId)));
          rowByKey.set(key, existing + add);
        }
        accountAllocated.set(accountId, (accountAllocated.get(accountId) ?? 0n) + add);
      }
    }
  });
}
