import { and, asc, between, count, desc, eq, inArray, isNotNull, isNull, lt, ne, or } from 'drizzle-orm';
import type { Db, Tx } from '../db/client.ts';
import { accounts, categories, inboxItems, transactions } from '../db/schema.ts';
import { FALLBACK_CATEGORY_ICON } from '../defaults.ts';
import { ruleById } from './parsers/notification-rules.ts';
import type { ReceiptStore } from './receipts.ts';

export type InboxItem = typeof inboxItems.$inferSelect;
type Candidate = typeof inboxItems.$inferInsert;
type Q = Db | Tx;

const DUPLICATE_WINDOW_MS = 5 * 60_000;
const REJECTED_RECEIPT_TTL_MS = 30 * 86_400_000;

/**
 * FR-005: same user, amount and type (when known) within 5 minutes of a recorded transaction or
 * another pending candidate. Only marks the newcomer; nothing is merged or hidden.
 */
export async function looksDuplicate(
  q: Q,
  userId: number,
  type: 'income' | 'expense' | null,
  amount: string | null,
  at: Date,
): Promise<boolean> {
  if (!amount) return false;
  const from = new Date(at.getTime() - DUPLICATE_WINDOW_MS);
  const to = new Date(at.getTime() + DUPLICATE_WINDOW_MS);
  const [tx] = await q
    .select({ id: transactions.id })
    .from(transactions)
    .where(
      and(
        eq(transactions.userId, userId),
        ne(transactions.source, 'adjustment'),
        eq(transactions.amount, amount),
        type ? eq(transactions.type, type) : inArray(transactions.type, ['income', 'expense']),
        between(transactions.transactedAt, from, to),
      ),
    )
    .limit(1);
  if (tx) return true;
  const [item] = await q
    .select({ id: inboxItems.id })
    .from(inboxItems)
    .where(
      and(
        eq(inboxItems.userId, userId),
        eq(inboxItems.status, 'pending'),
        eq(inboxItems.suggestedAmount, amount),
        type ? or(eq(inboxItems.suggestedType, type), isNull(inboxItems.suggestedType)) : undefined,
        or(
          and(isNotNull(inboxItems.suggestedTransactedAt), between(inboxItems.suggestedTransactedAt, from, to)),
          and(isNull(inboxItems.suggestedTransactedAt), between(inboxItems.detectedAt, from, to)),
        ),
      ),
    )
    .limit(1);
  return item !== undefined;
}

/** Every candidate enters through here so each one gets the duplicate check. */
export async function insertCandidate(q: Q, c: Candidate): Promise<number> {
  const at = c.suggestedTransactedAt ?? c.detectedAt;
  const duplicate = await looksDuplicate(q, c.userId, c.suggestedType ?? null, c.suggestedAmount ?? null, at);
  const [{ id }] = await q.insert(inboxItems).values({ ...c, isPossibleDuplicate: duplicate }).$returningId();
  return id;
}

/** Exactly one account matching a keyword as a whole word or compact name; null if none or several. */
export function matchAccountId(rows: { id: number; name: string }[], keywords: string[]): number | null {
  const hits = rows.filter((a) => {
    const name = a.name.toLowerCase();
    const words = name.split(/[^a-z0-9]+/).filter(Boolean);
    const compact = name.replace(/[^a-z0-9]/g, '');
    return keywords.some((k) => words.includes(k) || compact === k);
  });
  return hits.length === 1 ? hits[0].id : null;
}

/** The user's one active account whose name matches a keyword ("BCA Utama", "myBCA"); null if none or several. */
export async function suggestAccount(q: Q, userId: number, keywords: string[]): Promise<number | null> {
  const rows = await q
    .select({ id: accounts.id, name: accounts.name })
    .from(accounts)
    .where(and(eq(accounts.userId, userId), eq(accounts.isArchived, false)));
  return matchAccountId(rows, keywords);
}

/**
 * The user's active category with this default icon ("makan" -> Makan & Minum). An unknown or missing icon
 * falls back to "Lainnya" of that type, so a suggestion is never empty once the type is known.
 */
export async function suggestCategory(q: Q, userId: number, type: 'income' | 'expense' | null, icon: string | null): Promise<number | null> {
  if (!type) return null;
  for (const key of icon && icon !== FALLBACK_CATEGORY_ICON ? [icon, FALLBACK_CATEGORY_ICON] : [FALLBACK_CATEGORY_ICON]) {
    const [cat] = await q
      .select({ id: categories.id })
      .from(categories)
      .where(and(eq(categories.userId, userId), eq(categories.type, type), eq(categories.icon, key), eq(categories.isArchived, false)))
      .orderBy(desc(categories.isDefault), asc(categories.id))
      .limit(1);
    if (cat) return cat.id;
  }
  return null;
}

export const pendingCount = async (q: Q, userId: number) =>
  (await q.select({ n: count() }).from(inboxItems).where(and(eq(inboxItems.userId, userId), eq(inboxItems.status, 'pending'))))[0].n;

/** A short line of the original notification so the user can check what was read. */
function preview(i: InboxItem): string | null {
  if (i.source !== 'notification' || !i.rawPayload) return null;
  try {
    const raw = JSON.parse(i.rawPayload) as { title?: string; text?: string };
    const line = [raw.title, raw.text].filter(Boolean).join(' · ').replace(/\s+/g, ' ').trim();
    return line.length > 160 ? `${line.slice(0, 159)}…` : line || null;
  } catch {
    return null;
  }
}

export function inboxJson(i: InboxItem) {
  return {
    id: i.id,
    source: i.source,
    sourceApp: i.sourceApp,
    sourceLabel: ruleById(i.sourceApp)?.label ?? null,
    status: i.status,
    type: i.suggestedType,
    amount: i.suggestedAmount,
    merchant: i.suggestedMerchant,
    note: i.suggestedNote,
    accountId: i.suggestedAccountId,
    categoryId: i.suggestedCategoryId,
    isPossibleDuplicate: i.isPossibleDuplicate,
    // The file path stays server-side; the photo is served by GET /inbox/:id/receipt.
    hasReceipt: i.receiptPath != null,
    preview: preview(i),
    transactedAt: i.suggestedTransactedAt ?? i.detectedAt,
    detectedAt: i.detectedAt,
    transactionId: i.transactionId,
    resolvedAt: i.resolvedAt,
  };
}

/**
 * Daily: deletes receipt photos of candidates rejected more than 30 days ago (PRD §14).
 * The reference is cleared before the file goes, so a crash leaves at worst an unreferenced
 * file, never a row pointing at nothing.
 */
export async function cleanupRejectedReceipts(db: Db, store: ReceiptStore, now = new Date()): Promise<number> {
  const cutoff = new Date(now.getTime() - REJECTED_RECEIPT_TTL_MS);
  let removed = 0;
  for (;;) {
    const batch = await db
      .select({ id: inboxItems.id, path: inboxItems.receiptPath })
      .from(inboxItems)
      .where(and(eq(inboxItems.status, 'rejected'), isNotNull(inboxItems.receiptPath), lt(inboxItems.resolvedAt, cutoff)))
      .limit(200);
    if (batch.length === 0) return removed;
    for (const row of batch) {
      await db.update(inboxItems).set({ receiptPath: null }).where(and(eq(inboxItems.id, row.id), eq(inboxItems.receiptPath, row.path!)));
      try {
        await store.remove(row.path!);
        removed++;
      } catch (err) {
        console.error(`receipt cleanup: could not delete ${row.path}`, err);
      }
    }
  }
}
