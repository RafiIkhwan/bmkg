import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { eq } from 'drizzle-orm';
import { afterEach, describe, expect, it } from 'vitest';
import { inboxItems, transactions } from '../src/db/schema.ts';
import { jakartaDate } from '../src/lib/calendar.ts';
import { cleanupRejectedReceipts } from '../src/lib/inbox.ts';
import { MAX_RECEIPT_BYTES } from '../src/lib/receipts.ts';
import { api, apiOn, app, db, disk, notificationApp, receipts, receiptsDir, registerUser } from './helpers.ts';

type Item = {
  id: number;
  source: string;
  sourceApp: string | null;
  sourceLabel: string | null;
  status: string;
  type: string | null;
  amount: string | null;
  merchant: string | null;
  accountId: number | null;
  categoryId: number | null;
  isPossibleDuplicate: boolean;
  hasReceipt: boolean;
  preview: string | null;
  transactionId: number | null;
};

async function setup() {
  const u = await registerUser();
  const call = async (method: string, path: string, body?: unknown, token = u.accessToken) => {
    // Parser-path tests run against an explicitly enabled app; the default app is paused.
    const res = path === '/inbox/notifications' ? await apiOn(notificationApp, method, path, { token, body }) : await api(method, path, { token, body });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  };
  const account = async (name: string, type = 'bank', initialBalance = '1000000.00') =>
    (await call('POST', '/accounts', { name, type, initialBalance })).body.account.id as number;
  const { body } = await call('GET', '/categories');
  const cat = (name: string, type = 'expense') =>
    (body.categories as { id: number; name: string; type: string }[]).find((k) => k.name === name && k.type === type)!.id;
  const balance = async (accountId: number) =>
    ((await call('GET', '/accounts')).body.accounts as { id: number; balance: string }[]).find((a) => a.id === accountId)!.balance;
  const notify = (packageName: string, text: string, postedAt = new Date(), title = '') =>
    call('POST', '/inbox/notifications', { packageName, title, text, postedAt: postedAt.toISOString() });
  const upload = (fields: { text?: string; image?: Uint8Array<ArrayBuffer> }, token = u.accessToken) => {
    const form = new FormData();
    if (fields.text !== undefined) form.append('text', fields.text);
    if (fields.image) form.append('image', new File([fields.image], 'struk.jpg', { type: 'image/jpeg' }));
    return app.request('/inbox/ocr', { method: 'POST', body: form, headers: { Authorization: `Bearer ${token}` } });
  };
  const pending = async () => (await call('GET', '/inbox')).body as { items: Item[]; pendingCount: number };
  return { u, call, account, cat, balance, notify, upload, pending };
}

/** A JPEG-looking payload of [size] bytes. */
const jpeg = (size: number) => {
  const b = new Uint8Array(size);
  b.set([0xff, 0xd8, 0xff, 0xe0]);
  return b;
};
const RECEIPT_TEXT = 'INDOMARET\nJL. MARGONDA RAYA NO 1\nTOTAL 22.500\nTUNAI 50.000\nKEMBALI 27.500';
const BCA = 'com.bca';
const GOPAY = 'com.gojek.gopay';

afterEach(() => {
  disk.freeBytes = 10 * 1024 ** 3;
});

describe('notification ingestion (FR-006)', () => {
  it('turns a BCA payment into a pending candidate with account and category guesses, without touching balances', async () => {
    const { notify, account, cat, balance, pending, call } = await setup();
    const bca = await account('BCA Utama');
    await account('GoPay', 'ewallet');
    const res = await notify(BCA, 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.', new Date(), 'BCA');
    expect(res.status).toBe(201);
    expect(res.body.item).toMatchObject({
      source: 'notification',
      sourceApp: 'bca',
      sourceLabel: 'BCA',
      status: 'pending',
      type: 'expense',
      amount: '25000.00',
      merchant: 'KOPI KENANGAN',
      accountId: bca,
      categoryId: cat('Makan & Minum'),
      isPossibleDuplicate: false,
      hasReceipt: false,
      preview: 'BCA · Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.',
    });
    expect(await balance(bca)).toBe('1000000.00');
    expect((await pending()).pendingCount).toBe(1);
    expect((await call('GET', '/dashboard/summary')).body.pendingInboxCount).toBe(1);
  });

  it('a resend of the same notification returns the first item instead of a copy', async () => {
    const { notify, pending } = await setup();
    const at = new Date(Date.now() - 60_000);
    const first = await notify(GOPAY, 'Pembayaran Rp 32.000 ke Warung Bu Siti berhasil.', at);
    const again = await notify(GOPAY, 'Pembayaran Rp 32.000 ke Warung Bu Siti berhasil.', at);
    expect(first.status).toBe(201);
    expect(again.status).toBe(200);
    expect(again.body).toMatchObject({ status: 'existing', item: { id: first.body.item.id } });
    expect((await pending()).items).toHaveLength(1);
  });

  it('defense in depth: OTP and promo text that reaches the server is dropped and never stored', async () => {
    const { u, notify, pending } = await setup();
    expect((await notify(BCA, 'Kode OTP BCA kamu 123456. RAHASIAKAN.')).body).toEqual({ status: 'ignored', reason: 'security' });
    expect((await notify(GOPAY, 'Voucher diskon s.d. Rp 25.000 khusus hari ini!')).body).toEqual({ status: 'ignored', reason: 'promo' });
    expect((await notify(GOPAY, 'Pesanan kamu sudah dikirim')).body).toEqual({ status: 'ignored', reason: 'no_amount' });
    expect((await notify('com.whatsapp', 'Transfer Rp 50.000 ke Andi')).body).toEqual({ status: 'ignored', reason: 'unsupported_app' });
    expect((await pending()).items).toHaveLength(0);
    expect(await db.select().from(inboxItems).where(eq(inboxItems.userId, u.user.id))).toHaveLength(0);
  });

  it('an unclear direction still queues the amount with empty fields (safe fallback)', async () => {
    const { notify } = await setup();
    const res = await notify(BCA, 'Transaksi Rp 99.000 BERHASIL');
    expect(res.body.item).toMatchObject({ type: null, amount: '99000.00', merchant: null, categoryId: null });
  });

  it('validates the payload and requires a session', async () => {
    const { call } = await setup();
    expect((await call('POST', '/inbox/notifications', { packageName: BCA })).status).toBe(400);
    expect((await api('POST', '/inbox/notifications', { body: { packageName: BCA, text: 'x' } })).status).toBe(401);
  });
});

describe('duplicate detection (FR-005, <= 5 minutes)', () => {
  it('flags a candidate matching a recorded transaction or another pending candidate', async () => {
    const { call, notify, account, cat } = await setup();
    const bca = await account('BCA');
    const t0 = new Date(Date.now() - 30 * 60_000);
    await call('POST', '/transactions', { type: 'expense', amount: '45000', accountId: bca, categoryId: cat('Belanja'), transactedAt: t0.toISOString() });

    const near = await notify(BCA, 'Pembayaran Rp 45.000 di ALFAMART berhasil.', new Date(t0.getTime() + 4 * 60_000));
    expect(near.body.item.isPossibleDuplicate).toBe(true);
    const otherAmount = await notify(BCA, 'Pembayaran Rp 46.000 di ALFAMART berhasil.', new Date(t0.getTime() + 60_000));
    expect(otherAmount.body.item.isPossibleDuplicate).toBe(false);
    const later = await notify(BCA, 'Pembayaran Rp 45.000 di ALFAMIDI berhasil.', new Date(t0.getTime() + 12 * 60_000));
    expect(later.body.item.isPossibleDuplicate).toBe(false);
    // Same amount and type as the pending "Rp 46.000" candidate, two minutes apart, from another app.
    const sameAsPending = await notify(GOPAY, 'Pembayaran Rp 46.000 ke Alfamart berhasil.', new Date(t0.getTime() + 3 * 60_000));
    expect(sameAsPending.body.item.isPossibleDuplicate).toBe(true);
    const income = await notify(BCA, 'Dana masuk Rp 45.000 dari ANDI.', new Date(t0.getTime() + 60_000));
    expect(income.body.item.isPossibleDuplicate).toBe(false); // different type
  });
});

describe('approve and reject (FR-005)', () => {
  it('1-tap approve records the transaction with source and merchant, moves the balance and links it', async () => {
    const { u, call, notify, account, cat, balance, pending } = await setup();
    const bca = await account('BCA');
    const item = (await notify(BCA, 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.')).body.item as Item;

    const res = await call('POST', `/inbox/${item.id}/approve`, {});
    expect(res.status).toBe(200);
    expect(res.body.transaction).toMatchObject({ type: 'expense', amount: '25000.00', accountId: bca, categoryId: cat('Makan & Minum'), merchant: 'KOPI KENANGAN', source: 'notification' });
    expect(res.body.item).toMatchObject({ status: 'approved', transactionId: res.body.transaction.id });
    expect(await balance(bca)).toBe('975000.00');
    expect((await pending()).pendingCount).toBe(0);
    const [row] = await db.select().from(inboxItems).where(eq(inboxItems.id, item.id));
    expect(row.resolvedAt).not.toBeNull();
    expect(await db.select().from(transactions).where(eq(transactions.userId, u.user.id))).toHaveLength(1);

    // Already processed: neither approve nor reject may run again.
    expect((await call('POST', `/inbox/${item.id}/approve`, {})).status).toBe(409);
    expect((await call('POST', `/inbox/${item.id}/reject`)).status).toBe(409);
    expect(await balance(bca)).toBe('975000.00');
  });

  it('missing type, amount or account answers 400 INCOMPLETE; the edits complete it (the category fills itself)', async () => {
    const { call, notify, cat, account, balance } = await setup();
    const item = (await notify(BCA, 'Transaksi Rp 99.000 BERHASIL')).body.item as Item;
    const res = await call('POST', `/inbox/${item.id}/approve`, {});
    expect(res).toMatchObject({ status: 400, body: { error: { code: 'INCOMPLETE' } } });

    const gopay = await account('Dompet', 'ewallet');
    const ok = await call('POST', `/inbox/${item.id}/approve`, { type: 'expense', accountId: gopay, categoryId: cat('Belanja'), amount: '98000', merchant: 'Toko Sinar', note: 'Sabun' });
    expect(ok.status).toBe(200);
    expect(ok.body.transaction).toMatchObject({ type: 'expense', amount: '98000.00', merchant: 'Toko Sinar', note: 'Sabun' });
    expect(await balance(gopay)).toBe('902000.00');
  });

  it('edit can turn a candidate into a Transfer Internal with an admin fee', async () => {
    const { call, notify, account, cat, balance } = await setup();
    const bca = await account('BCA');
    const gopay = await account('GoPay', 'ewallet', '0.00');
    const item = (await notify(BCA, 'Top Up GoPay Rp 100.000 berhasil')).body.item as Item;
    expect(item).toMatchObject({ type: 'expense', accountId: bca });

    const res = await call('POST', `/inbox/${item.id}/approve`, { type: 'transfer', destinationAccountId: gopay, adminFee: '1000' });
    expect(res.status).toBe(200);
    expect(res.body.transaction).toMatchObject({ type: 'transfer', amount: '100000.00', adminFee: '1000.00', accountId: bca, destinationAccountId: gopay, categoryId: cat('Biaya Admin') });
    expect(await balance(bca)).toBe('899000.00');
    expect(await balance(gopay)).toBe('100000.00');

    const noDestination = (await notify(BCA, 'Top Up OVO Rp 50.000 berhasil')).body.item as Item;
    expect((await call('POST', `/inbox/${noDestination.id}/approve`, { type: 'transfer' })).body.error.code).toBe('INCOMPLETE');
  });

  it('two devices approving at the same moment: one wins, the other gets 409, the balance moves once', async () => {
    const { u, call, notify, account, balance } = await setup();
    const bca = await account('BCA');
    const item = (await notify(BCA, 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.')).body.item as Item;
    const results = await Promise.all([call('POST', `/inbox/${item.id}/approve`, {}), call('POST', `/inbox/${item.id}/approve`, {})]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 409]);
    expect(results.find((r) => r.status === 409)!.body.error.code).toBe('ALREADY_PROCESSED');
    expect(await db.select().from(transactions).where(eq(transactions.userId, u.user.id))).toHaveLength(1);
    expect(await balance(bca)).toBe('975000.00');
  });

  it('reject leaves balances, transactions and reports untouched', async () => {
    const { u, call, notify, account, balance, pending } = await setup();
    const bca = await account('BCA');
    const item = (await notify(BCA, 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.')).body.item as Item;
    const res = await call('POST', `/inbox/${item.id}/reject`);
    expect(res.status).toBe(200);
    expect(res.body.item).toMatchObject({ status: 'rejected', transactionId: null });
    expect(await balance(bca)).toBe('1000000.00');
    expect(await db.select().from(transactions).where(eq(transactions.userId, u.user.id))).toHaveLength(0);
    expect((await pending()).items).toHaveLength(0);
    expect((await call('GET', '/inbox?status=rejected')).body.items.map((i: Item) => i.id)).toEqual([item.id]);
    expect((await call('POST', `/inbox/${item.id}/approve`, {})).status).toBe(409);
  });

  it("another user's candidate is invisible: 404 on approve, reject and list", async () => {
    const a = await setup();
    const b = await setup();
    await a.account('BCA');
    const item = (await a.notify(BCA, 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.')).body.item as Item;
    expect((await b.call('POST', `/inbox/${item.id}/approve`, {})).status).toBe(404);
    expect((await b.call('POST', `/inbox/${item.id}/reject`)).status).toBe(404);
    expect((await b.pending()).items).toHaveLength(0);
    expect((await a.pending()).items).toHaveLength(1);
  });

  it('a recurring candidate approves with 1 tap and keeps the recurring source', async () => {
    const { call, account, cat, balance, pending } = await setup();
    const bca = await account('BCA', 'bank', '1500000.00');
    await call('POST', '/recurring', { type: 'expense', amount: '1200000', accountId: bca, categoryId: cat('Kos & Tagihan'), note: 'Uang Kos', frequency: 'monthly', startDate: jakartaDate(new Date()), executionMode: 'inbox' });
    const [item] = (await pending()).items;
    expect(item).toMatchObject({ source: 'recurring', amount: '1200000.00', note: 'Uang Kos' });
    const res = await call('POST', `/inbox/${item.id}/approve`, {});
    expect(res.body.transaction).toMatchObject({ source: 'recurring', note: 'Uang Kos' });
    expect(await balance(bca)).toBe('300000.00');
  });
});

describe('Scan Nota upload (FR-007)', () => {
  it('stores a <= 500 KB photo and the parsed guesses as a pending OCR candidate', async () => {
    const { upload, cat, call, u } = await setup();
    const photo = jpeg(MAX_RECEIPT_BYTES);
    const res = await upload({ text: RECEIPT_TEXT, image: photo });
    expect(res.status).toBe(201);
    const body = await res.json();
    expect(body.parsed).toEqual({ amountFound: true });
    expect(body.item).toMatchObject({ source: 'ocr', status: 'pending', type: 'expense', amount: '22500.00', merchant: 'INDOMARET', categoryId: cat('Belanja'), accountId: null, hasReceipt: true });

    const [row] = await db.select().from(inboxItems).where(eq(inboxItems.id, body.item.id));
    expect(row.receiptPath).toMatch(new RegExp(`^${u.user.id}/[0-9a-f-]{36}\\.jpg$`));
    expect(existsSync(join(receiptsDir, row.receiptPath!))).toBe(true);

    const download = await api('GET', `/inbox/${body.item.id}/receipt`, { token: u.accessToken });
    expect(download.status).toBe(200);
    expect(download.headers.get('Content-Type')).toBe('image/jpeg');
    expect(download.headers.get('Cache-Control')).toBe('private, no-store');
    expect(new Uint8Array(await download.arrayBuffer())).toEqual(photo);
    // Approving without an account opens Edit Singkat in the app; the API says what is missing.
    expect((await call('POST', `/inbox/${body.item.id}/approve`, {})).body.error.code).toBe('INCOMPLETE');
  });

  it('rejects photos over 500 KB, non-images and empty uploads', async () => {
    const { upload, pending } = await setup();
    const justOver = await upload({ text: RECEIPT_TEXT, image: jpeg(MAX_RECEIPT_BYTES + 1) });
    expect(justOver.status).toBe(413);
    expect((await justOver.json()).error.code).toBe('RECEIPT_TOO_LARGE');
    const wayOver = await upload({ text: RECEIPT_TEXT, image: jpeg(900 * 1024) });
    expect(wayOver.status).toBe(413);
    expect((await wayOver.json()).error.code).toBe('RECEIPT_TOO_LARGE');

    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0]);
    const notJpeg = await upload({ text: RECEIPT_TEXT, image: png });
    expect(notJpeg.status).toBe(415);
    expect((await upload({ text: '   ' })).status).toBe(400);
    expect((await pending()).items).toHaveLength(0);
  });

  it('a full disk answers a friendly 507 and keeps nothing; text-only scanning still works', async () => {
    const { upload, pending } = await setup();
    disk.freeBytes = 100 * 1024; // below the store's 1 MiB headroom
    const res = await upload({ text: RECEIPT_TEXT, image: jpeg(200 * 1024) });
    expect(res.status).toBe(507);
    expect((await res.json()).error).toEqual({
      code: 'STORAGE_FULL',
      title: 'Penyimpanan foto server penuh',
      message: 'Penyimpanan struk di server sedang penuh. Kamu tetap bisa mencatat tanpa lampiran foto.',
    });
    expect((await pending()).items).toHaveLength(0);

    const textOnly = await upload({ text: RECEIPT_TEXT });
    expect(textOnly.status).toBe(201);
    expect((await textOnly.json()).item).toMatchObject({ amount: '22500.00', hasReceipt: false });
  });

  it('an unreadable receipt still becomes a candidate with the photo attached', async () => {
    const { upload } = await setup();
    const res = await upload({ text: '', image: jpeg(10 * 1024) });
    expect(res.status).toBe(201);
    const body = await res.json();
    expect(body.parsed).toEqual({ amountFound: false });
    expect(body.item).toMatchObject({ amount: null, hasReceipt: true });
  });
});

describe('receipt downloads are row-level authorised', () => {
  it("only the owner gets the photo, through the candidate and the approved transaction", async () => {
    const a = await setup();
    const b = await setup();
    const bca = await a.account('BCA');
    const item = (await (await a.upload({ text: RECEIPT_TEXT, image: jpeg(20 * 1024) })).json()).item as Item;
    const approved = await a.call('POST', `/inbox/${item.id}/approve`, { accountId: bca });
    expect(approved.status).toBe(200);
    const txId = approved.body.transaction.id as number;
    expect(approved.body.transaction).toMatchObject({ source: 'ocr', hasReceipt: true, merchant: 'INDOMARET' });

    expect((await api('GET', `/transactions/${txId}/receipt`, { token: a.u.accessToken })).status).toBe(200);
    expect((await api('GET', `/inbox/${item.id}/receipt`, { token: a.u.accessToken })).status).toBe(200);
    for (const path of [`/transactions/${txId}/receipt`, `/inbox/${item.id}/receipt`]) {
      expect((await api('GET', path, { token: b.u.accessToken })).status).toBe(404);
      expect((await api('GET', path)).status).toBe(401);
    }
    // No static route exposes the folder.
    const [row] = await db.select().from(transactions).where(eq(transactions.id, txId));
    expect((await api('GET', `/${row.receiptPath}`)).status).toBe(404);
  });

  it('deleting a transaction with a photo deletes the file and the shared reference', async () => {
    const { call, account, upload, u } = await setup();
    const bca = await account('BCA');
    const item = (await (await upload({ text: RECEIPT_TEXT, image: jpeg(20 * 1024) })).json()).item as Item;
    const txId = (await call('POST', `/inbox/${item.id}/approve`, { accountId: bca })).body.transaction.id as number;
    const [row] = await db.select().from(transactions).where(eq(transactions.id, txId));
    const file = join(receiptsDir, row.receiptPath!);
    expect(existsSync(file)).toBe(true);

    expect((await call('DELETE', `/transactions/${txId}`)).status).toBe(204);
    expect(existsSync(file)).toBe(false);
    const [after] = await db.select().from(inboxItems).where(eq(inboxItems.id, item.id));
    expect(after).toMatchObject({ receiptPath: null, transactionId: null, status: 'approved' });
    expect((await api('GET', `/inbox/${item.id}/receipt`, { token: u.accessToken })).status).toBe(404);
  });

  it('the daily cleanup deletes photos of candidates rejected more than 30 days ago only', async () => {
    const { call, upload } = await setup();
    const ids: number[] = [];
    for (let i = 0; i < 3; i++) ids.push((await (await upload({ text: RECEIPT_TEXT, image: jpeg(4 * 1024) })).json()).item.id);
    const [old, recent, stillPending] = ids;
    await call('POST', `/inbox/${old}/reject`);
    await call('POST', `/inbox/${recent}/reject`);
    const now = new Date();
    await db.update(inboxItems).set({ resolvedAt: new Date(now.getTime() - 31 * 86_400_000) }).where(eq(inboxItems.id, old));
    await db.update(inboxItems).set({ resolvedAt: new Date(now.getTime() - 10 * 86_400_000) }).where(eq(inboxItems.id, recent));
    const paths = Object.fromEntries(
      (await Promise.all(ids.map((id) => db.select().from(inboxItems).where(eq(inboxItems.id, id))))).map(([r]) => [r.id, r.receiptPath!]),
    );

    await cleanupRejectedReceipts(db, receipts, now);

    const [oldRow] = await db.select().from(inboxItems).where(eq(inboxItems.id, old));
    expect(oldRow.receiptPath).toBeNull();
    expect(existsSync(join(receiptsDir, paths[old]))).toBe(false);
    expect(existsSync(join(receiptsDir, paths[recent]))).toBe(true);
    expect(existsSync(join(receiptsDir, paths[stillPending]))).toBe(true);
  });
});

describe('notification detection paused (v1.0.1 fail-closed)', () => {
  it('default app ignores notifications without storing anything, even malformed bodies', async () => {
    const { u, call, pending } = await setup();
    const body = { packageName: BCA, title: 'BCA', text: 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.', postedAt: new Date().toISOString() };
    for (let i = 0; i < 2; i++) {
      const res = await api('POST', '/inbox/notifications', { token: u.accessToken, body });
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ status: 'ignored', reason: 'notification_detection_paused' });
    }
    // A body that would fail validation when enabled is still just ignored.
    const malformed = await api('POST', '/inbox/notifications', { token: u.accessToken, body: { packageName: 42 } });
    expect(malformed.status).toBe(200);
    expect(await malformed.json()).toEqual({ status: 'ignored', reason: 'notification_detection_paused' });
    // Even syntactically broken JSON is ignored before any parsing.
    const broken = await app.request('/inbox/notifications', {
      method: 'POST',
      headers: { Authorization: `Bearer ${u.accessToken}`, 'Content-Type': 'application/json' },
      body: '{bukan json',
    });
    expect(broken.status).toBe(200);
    expect(await broken.json()).toEqual({ status: 'ignored', reason: 'notification_detection_paused' });
    // Auth still comes first.
    expect((await api('POST', '/inbox/notifications', { body })).status).toBe(401);
    expect((await pending()).items).toHaveLength(0);
    expect(await db.select().from(inboxItems).where(eq(inboxItems.userId, u.user.id))).toHaveLength(0);
    expect((await call('GET', '/dashboard/summary')).body.pendingInboxCount).toBe(0);
  });
});
