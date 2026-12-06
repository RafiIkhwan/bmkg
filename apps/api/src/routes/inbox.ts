import { createHash } from 'node:crypto';
import { zValidator } from '@hono/zod-validator';
import { and, desc, eq } from 'drizzle-orm';
import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { inboxItems, transactions } from '../db/schema.ts';
import { ApiError, errorBody, idParam, isDuplicateKey, moneySchema, validationHook } from '../lib/http.ts';
import { inboxJson, insertCandidate, pendingCount, suggestAccount, suggestCategory } from '../lib/inbox.ts';
import { toCents } from '../lib/ledger.ts';
import { parseNotification } from '../lib/parsers/notification.ts';
import { ruleForPackage } from '../lib/parsers/notification-rules.ts';
import { parseReceipt } from '../lib/parsers/receipt.ts';
import { MAX_RECEIPT_BYTES, receiptResponse, sniffFormat, StorageFullError } from '../lib/receipts.ts';
import { requireAuth } from '../middleware/auth.ts';
import { insertTransaction, toJson as transactionJson } from './transactions.ts';

const id = z.number().int().positive();
const approveBody = z.object({
  type: z.enum(['income', 'expense', 'transfer'], 'Tipe transaksi harus Keluar, Masuk, atau Transfer.').optional(),
  amount: moneySchema.refine((v) => /[1-9]/.test(v), 'Nominal harus lebih dari 0.').optional(),
  accountId: id.optional(),
  destinationAccountId: id.nullable().optional(),
  categoryId: id.nullable().optional(),
  adminFee: moneySchema.optional(),
  note: z.string().trim().max(255, 'Catatan maksimal 255 karakter.').nullable().optional(),
  merchant: z.string().trim().max(120, 'Nama merchant maksimal 120 karakter.').nullable().optional(),
  transactedAt: z.iso.datetime({ offset: true, message: 'Tanggal tidak valid.' }).transform((s) => new Date(s)).optional(),
});
const listQuery = z.object({ status: z.enum(['pending', 'approved', 'rejected']).default('pending') });
const notificationBody = z.object({
  packageName: z.string().trim().min(1).max(255),
  title: z.string().max(500).default(''),
  text: z.string().max(4000, 'Teks notifikasi terlalu panjang.'),
  postedAt: z.iso.datetime({ offset: true, message: 'Waktu notifikasi tidak valid.' }).transform((s) => new Date(s)).optional(),
});

const NOT_FOUND = new ApiError(404, 'NOT_FOUND', 'Item Inbox tidak ditemukan.');
const ALREADY_PROCESSED = new ApiError(409, 'ALREADY_PROCESSED', 'Item ini sudah diproses, mungkin dari perangkat lain.');
const INCOMPLETE = new ApiError(400, 'INCOMPLETE', 'Lengkapi jenis transaksi, nominal, dan dompet sebelum menyetujui. Kategori terisi otomatis.', { actionHint: 'Lengkapi & Setujui' });
const TOO_LARGE = errorBody('RECEIPT_TOO_LARGE', 'Foto struk melebihi 500 KB. Kompres ulang lalu coba lagi.');
// Photo plus OCR text plus multipart framing; the photo itself is checked against 500 KB below.
const OCR_BODY_LIMIT = MAX_RECEIPT_BYTES + 128 * 1024;
const MAX_OCR_TEXT = 20_000;

const owned = (itemId: number, userId: number) => and(eq(inboxItems.id, itemId), eq(inboxItems.userId, userId));

/** Locks the candidate so two devices cannot both approve it (the loser gets HTTP 409). */
async function lockPending(tx: Tx, itemId: number, userId: number) {
  const [item] = await tx.select().from(inboxItems).where(owned(itemId, userId)).for('update');
  if (!item) throw NOT_FOUND;
  if (item.status !== 'pending') throw ALREADY_PROCESSED;
  return item;
}

async function loadItem(db: Db, itemId: number) {
  const [row] = await db.select().from(inboxItems).where(eq(inboxItems.id, itemId));
  return inboxJson(row);
}

export const inboxRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', zValidator('query', listQuery, validationHook), async (c) => {
    const { db, userId } = c.var;
    const { status } = c.req.valid('query');
    const [rows, pending] = await Promise.all([
      db
        .select()
        .from(inboxItems)
        .where(and(eq(inboxItems.userId, userId), eq(inboxItems.status, status)))
        .orderBy(desc(inboxItems.detectedAt), desc(inboxItems.id))
        .limit(200),
      pendingCount(db, userId),
    ]);
    return c.json({ items: rows.map(inboxJson), pendingCount: pending });
  })
  // FR-006: one Android notification that already passed the on-device OTP/promo filter.
  .post('/notifications', zValidator('json', notificationBody, validationHook), async (c) => {
    const { db, userId } = c.var;
    const b = c.req.valid('json');
    const rule = ruleForPackage(b.packageName);
    if (!rule) return c.json({ status: 'ignored', reason: 'unsupported_app' });
    const parsed = parseNotification(rule, b.title, b.text);
    // Blocked text is not stored or logged.
    if (parsed.kind !== 'candidate') return c.json({ status: 'ignored', reason: parsed.reason });

    const now = new Date();
    // A device clock running ahead must not push the candidate into the future.
    const postedAt = b.postedAt && b.postedAt < now ? b.postedAt : now;
    const dedupeKey = b.postedAt
      ? createHash('sha256').update([b.packageName, b.postedAt.toISOString(), b.title, b.text].join('\n')).digest('hex')
      : null;
    try {
      const itemId = await db.transaction(async (tx) =>
        insertCandidate(tx, {
          userId,
          source: 'notification',
          sourceApp: rule.id,
          suggestedType: parsed.type,
          suggestedAmount: parsed.amount,
          suggestedMerchant: parsed.merchant,
          suggestedAccountId: await suggestAccount(tx, userId, rule.accountKeywords),
          suggestedCategoryId: await suggestCategory(tx, userId, parsed.type, parsed.categoryIcon),
          rawPayload: JSON.stringify({ packageName: b.packageName, title: b.title, text: b.text }),
          suggestedTransactedAt: postedAt,
          dedupeKey,
          detectedAt: now,
        }),
      );
      return c.json({ status: 'created', item: await loadItem(db, itemId) }, 201);
    } catch (err) {
      // The same notification sent again after a lost response: hand back the first one.
      if (!dedupeKey || !isDuplicateKey(err)) throw err;
      const [row] = await db.select().from(inboxItems).where(and(eq(inboxItems.userId, userId), eq(inboxItems.dedupeKey, dedupeKey)));
      return c.json({ status: 'existing', item: inboxJson(row) });
    }
  })
  // FR-007: OCR text from the device plus the compressed photo (<= 500 KB, JPEG/WebP).
  .post(
    '/ocr',
    bodyLimit({ maxSize: OCR_BODY_LIMIT, onError: (c) => c.json(TOO_LARGE, 413) }),
    async (c) => {
      const { db, userId, receipts } = c.var;
      let body: Record<string, string | File | (string | File)[]>;
      try {
        body = await c.req.parseBody();
      } catch {
        throw new ApiError(400, 'VALIDATION', 'Format unggahan tidak valid.');
      }
      const text = typeof body.text === 'string' ? body.text : '';
      if (text.length > MAX_OCR_TEXT) throw new ApiError(400, 'VALIDATION', 'Teks nota terlalu panjang.');
      let photo: { bytes: Uint8Array; format: 'jpg' | 'webp' } | null = null;
      if (body.image instanceof File) {
        if (body.image.size > MAX_RECEIPT_BYTES) return c.json(TOO_LARGE, 413);
        const bytes = new Uint8Array(await body.image.arrayBuffer());
        const format = sniffFormat(bytes);
        if (!format) throw new ApiError(415, 'UNSUPPORTED_IMAGE', 'Foto struk harus berformat JPEG atau WebP.');
        photo = { bytes, format };
      }
      if (!text.trim() && !photo) throw new ApiError(400, 'VALIDATION', 'Kirim teks nota atau foto struk.');

      const now = new Date();
      const parsed = parseReceipt(text, now);
      let receiptPath: string | null = null;
      if (photo) {
        try {
          receiptPath = await receipts.save(userId, photo.bytes, photo.format);
        } catch (err) {
          if (!(err instanceof StorageFullError)) throw err;
          throw new ApiError(507, 'STORAGE_FULL', 'Penyimpanan struk di server sedang penuh. Kamu tetap bisa mencatat tanpa lampiran foto.');
        }
      }
      try {
        const itemId = await db.transaction(async (tx) =>
          insertCandidate(tx, {
            userId,
            source: 'ocr',
            suggestedType: 'expense',
            suggestedAmount: parsed.amount,
            suggestedMerchant: parsed.merchant,
            suggestedCategoryId: await suggestCategory(tx, userId, 'expense', parsed.categoryIcon),
            rawPayload: text.slice(0, 5000),
            receiptPath,
            suggestedTransactedAt: parsed.transactedAt,
            detectedAt: now,
          }),
        );
        return c.json({ item: await loadItem(db, itemId), parsed: { amountFound: parsed.amount !== null } }, 201);
      } catch (err) {
        if (receiptPath) await receipts.remove(receiptPath).catch(() => {});
        throw err;
      }
    },
  )
  .post('/:id/approve', zValidator('param', idParam, validationHook), zValidator('json', approveBody, validationHook), async (c) => {
    const { db, userId } = c.var;
    const { id: itemId } = c.req.valid('param');
    const b = c.req.valid('json');
    const txId = await db.transaction(async (tx) => {
      const item = await lockPending(tx, itemId, userId);
      const type = b.type ?? item.suggestedType;
      const amount = b.amount ?? item.suggestedAmount;
      const accountId = b.accountId ?? item.suggestedAccountId;
      const categoryId = b.categoryId !== undefined ? b.categoryId : item.suggestedCategoryId;
      const destinationAccountId = b.destinationAccountId ?? null;
      // FR-005 edge case: the app opens "Edit Singkat" for these instead of a 1-tap approve.
      // The category is never required: when it is empty the Auto-Category Engine fills it from the note and merchant.
      if (!type || !amount || toCents(amount) <= 0n || !accountId || (type === 'transfer' && !destinationAccountId)) {
        throw INCOMPLETE;
      }
      const newTxId = await insertTransaction(
        tx,
        userId,
        {
          type,
          amount,
          accountId,
          destinationAccountId,
          categoryId: type === 'transfer' ? null : categoryId,
          adminFee: b.adminFee ?? '0',
          note: b.note !== undefined ? b.note : item.suggestedNote,
          transactedAt: b.transactedAt ?? item.suggestedTransactedAt ?? item.detectedAt,
        },
        item.source,
        { merchant: b.merchant !== undefined ? b.merchant : item.suggestedMerchant, receiptPath: item.receiptPath },
      );
      await tx.update(inboxItems).set({ status: 'approved', transactionId: newTxId, resolvedAt: new Date() }).where(owned(itemId, userId));
      return newTxId;
    });
    const [row] = await db.select().from(transactions).where(eq(transactions.id, txId));
    return c.json({ item: await loadItem(db, itemId), transaction: transactionJson(row) });
  })
  // Balances and reports are untouched; the photo is deleted 30 days later by the daily cleanup.
  .post('/:id/reject', zValidator('param', idParam, validationHook), async (c) => {
    const { db, userId } = c.var;
    const { id: itemId } = c.req.valid('param');
    await db.transaction(async (tx) => {
      await lockPending(tx, itemId, userId);
      await tx.update(inboxItems).set({ status: 'rejected', resolvedAt: new Date() }).where(owned(itemId, userId));
    });
    return c.json({ item: await loadItem(db, itemId) });
  })
  // Row-level authorisation: the row must belong to the token's user before any file is read.
  .get('/:id/receipt', zValidator('param', idParam, validationHook), async (c) => {
    const [row] = await c.var.db
      .select({ path: inboxItems.receiptPath })
      .from(inboxItems)
      .where(owned(c.req.valid('param').id, c.var.userId));
    if (!row) throw NOT_FOUND;
    const file = await receiptResponse(c.var.receipts, row.path);
    return c.body(file.bytes, 200, file.headers);
  });
