import { createHash } from 'node:crypto';
import { zValidator } from '@hono/zod-validator';
import { and, desc, eq } from 'drizzle-orm';
import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import type { AppEnv } from '../app.ts';
import type { Db, Tx } from '../db/client.ts';
import { inboxItems, transactions } from '../db/schema.ts';
import { ApiError, decodeUtf8Strict, errorBody, idParam, INVALID_TEXT_MESSAGE, isDuplicateKey, MALFORMED_DATA_MESSAGE, moneySchema, truncateNote, validationHook, textSchema, strictJsonBody, strictUrlEncoding } from '../lib/http.ts';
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
  note: textSchema.trim().max(255, 'Catatan maksimal 255 karakter.').nullable().optional(),
  merchant: textSchema.trim().max(120, 'Nama merchant maksimal 120 karakter.').nullable().optional(),
  transactedAt: z.iso.datetime({ offset: true, message: 'Tanggal tidak valid.' }).transform((s) => new Date(s)).optional(),
});
const listQuery = z.object({ status: z.enum(['pending', 'approved', 'rejected']).default('pending') });
const notificationBody = z.object({
  packageName: textSchema.trim().min(1).max(255),
  title: textSchema.max(500).default(''),
  text: textSchema.max(4000, 'Teks notifikasi terlalu panjang.'),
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

function indexOfBytes(haystack: Uint8Array, needle: Uint8Array, from: number): number {
  outer: for (let i = from; i + needle.length <= haystack.length; i++) {
    for (let j = 0; j < needle.length; j++) if (haystack[i + j] !== needle[j]) continue outer;
    return i;
  }
  return -1;
}

/**
 * FormData decoding is lossy UTF-8: a raw 0xFF in the OCR text field would reach the
 * parser (and rawPayload storage) as U+FFFD. Validate the raw bytes first, mirroring
 * the multipart structure the form parser will see: every text part (no filename)
 * must be strict UTF-8 under a UTF-8 charset; the photo part stays binary. A
 * urlencoded body is checked at the raw-byte level after percent-decoding (sweep A1).
 */
async function assertFormTextIsUtf8(c: { req: { header(name: string): string | undefined; raw: Request } }) {
  const contentType = c.req.header('content-type') ?? '';
  const bytes = new Uint8Array(await c.req.raw.clone().arrayBuffer());
  if (contentType.includes('application/x-www-form-urlencoded')) {
    // Validate the percent-decoded raw bytes themselves: decoding as latin1 first would
    // re-encode a raw 0xFF into valid UTF-8 and let it through as U+FFFD (sweep A1).
    const charset = /;\s*charset=([^;]+)/i.exec(contentType)?.[1]?.trim().replace(/^"|"$/g, '').toLowerCase();
    const decoded: number[] = [];
    for (let i = 0; i < bytes.length; i++) {
      const hex = bytes[i] === 0x25 ? String.fromCharCode(bytes[i + 1] ?? 0, bytes[i + 2] ?? 0) : '';
      if (/^[0-9a-fA-F]{2}$/.test(hex)) {
        decoded.push(parseInt(hex, 16));
        i += 2;
      } else {
        decoded.push(bytes[i] === 0x2b ? 0x20 : bytes[i]);
      }
    }
    if ((charset && charset !== 'utf-8' && charset !== 'utf8') || decodeUtf8Strict(new Uint8Array(decoded)) === null) {
      throw new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE, { field: 'text' });
    }
    return;
  }
  const boundary = /boundary=(?:"([^"]+)"|([^;]+))/.exec(contentType)?.slice(1).find(Boolean)?.trim();
  if (!boundary) return; // Not multipart: parseBody below decides the format error.
  const delimiter = new TextEncoder().encode(`--${boundary}`);
  let at = indexOfBytes(bytes, delimiter, 0);
  while (at !== -1) {
    const partStart = at + delimiter.length;
    const next = indexOfBytes(bytes, delimiter, partStart);
    if (next === -1) break;
    let segment = bytes.subarray(partStart, next);
    at = next;
    if (segment[0] === 0x2d && segment[1] === 0x2d) break; // closing delimiter
    // Strip the CRLF framing around the part; a segment without it is not a part
    // the form parser would read either, so it carries no stored text to check.
    if (segment[0] === 0x0d && segment[1] === 0x0a) segment = segment.subarray(2);
    else if (segment[0] === 0x0a) segment = segment.subarray(1);
    else continue;
    if (segment.length >= 2 && segment[segment.length - 2] === 0x0d && segment[segment.length - 1] === 0x0a) {
      segment = segment.subarray(0, segment.length - 2);
    } else if (segment[segment.length - 1] === 0x0a) {
      segment = segment.subarray(0, segment.length - 1);
    }
    const headerEnd = indexOfBytes(segment, new TextEncoder().encode('\r\n\r\n'), 0);
    const headerBytes = headerEnd === -1 ? segment : segment.subarray(0, headerEnd);
    const headers = decodeUtf8Strict(headerBytes);
    if (headers === null) throw new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE);
    if (headerEnd === -1) continue;
    const disposition = /^content-disposition:[^\r\n]*/im.exec(headers)?.[0] ?? '';
    if (/;\s*filename\*?=/.test(disposition)) continue; // file part: binary photo
    const name = /;\s*name="([^"]*)"/.exec(disposition)?.[1];
    const charset = /charset=([^;\s]+)/i.exec(/^content-type:[^\r\n]*/im.exec(headers)?.[0] ?? '')?.[1]
      ?.replace(/^"|"$/g, '')
      .toLowerCase();
    if (charset && charset !== 'utf-8' && charset !== 'utf8') {
      throw new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE, name ? { field: name } : {});
    }
    if (decodeUtf8Strict(segment.subarray(headerEnd + 4)) === null) {
      throw new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE, name ? { field: name } : {});
    }
  }
}

export const inboxRoutes = new Hono<AppEnv>()
  .use(requireAuth)
  .get('/', strictUrlEncoding, zValidator('query', listQuery, validationHook), async (c) => {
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
  // Detection is paused fail-closed in v1.0.1: after auth, before any body validation or
  // parsing, answer ignored and store nothing (no inbox row, no raw payload, no log).
  .post(
    '/notifications',
    async (c, next) => {
      if (!c.var.config.notificationIngestEnabled) {
        return c.json({ status: 'ignored', reason: 'notification_detection_paused' });
      }
      await next();
    },
    strictJsonBody, zValidator('json', notificationBody, validationHook),
    async (c) => {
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
    },
  )
  // FR-007: OCR text from the device plus the compressed photo (<= 500 KB, JPEG/WebP).
  .post(
    '/ocr',
    bodyLimit({ maxSize: OCR_BODY_LIMIT, onError: (c) => c.json(TOO_LARGE, 413) }),
    async (c) => {
      const { db, userId, receipts } = c.var;
      await assertFormTextIsUtf8(c);
      let body: Record<string, string | File | (string | File)[]>;
      try {
        body = await c.req.parseBody();
      } catch {
        throw new ApiError(400, 'VALIDATION', MALFORMED_DATA_MESSAGE);
      }
      const text = typeof body.text === 'string' ? body.text : '';
      if (!text.isWellFormed()) {
        throw new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE, { field: 'text' });
      }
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
            rawPayload: truncateNote(text, 5000),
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
  .post('/:id/approve', strictUrlEncoding, zValidator('param', idParam, validationHook), strictJsonBody, zValidator('json', approveBody, validationHook), async (c) => {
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
  .post('/:id/reject', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const { db, userId } = c.var;
    const { id: itemId } = c.req.valid('param');
    await db.transaction(async (tx) => {
      await lockPending(tx, itemId, userId);
      await tx.update(inboxItems).set({ status: 'rejected', resolvedAt: new Date() }).where(owned(itemId, userId));
    });
    return c.json({ item: await loadItem(db, itemId) });
  })
  // Row-level authorisation: the row must belong to the token's user before any file is read.
  .get('/:id/receipt', strictUrlEncoding, zValidator('param', idParam, validationHook), async (c) => {
    const [row] = await c.var.db
      .select({ path: inboxItems.receiptPath })
      .from(inboxItems)
      .where(owned(c.req.valid('param').id, c.var.userId));
    if (!row) throw NOT_FOUND;
    const file = await receiptResponse(c.var.receipts, row.path);
    return c.body(file.bytes, 200, file.headers);
  });
