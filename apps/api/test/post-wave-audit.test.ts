import { describe, expect, it } from 'vitest';
import { transactions } from '../src/db/schema.ts';
import { monthlySurplus } from '../src/lib/finance.ts';
import { parseNotification } from '../src/lib/parsers/notification.ts';
import { ruleById } from '../src/lib/parsers/notification-rules.ts';
import { MAX_EXPORT_ROWS } from '../src/routes/reports.ts';
import { api, db, registerUser } from './helpers.ts';

// The exact probe matrix from the adversarial audit, plus the valid wordings that already worked.
// The same matrix runs on-device in apps/mobile/test/notification_filter_test.dart.
const BLOCKED = [
  'Pembayaran Rp 32.000 gagal',
  'Pembayaran kamu gagal Rp 32.000',
  'Transfer ke ANDI sebesar Rp 150.000 gagal',
  'Transaksi tidak berhasil Rp 50.000',
  'Pembayaran belum berhasil Rp 50.000',
  'Saldo Anda tidak cukup untuk pembayaran Rp 50.000',
  'Saldo Anda tidak mencukupi Rp50.000',
  'Dibatalkan: pembayaran Rp50.000',
  'Payment failed Rp50.000',
  'Insufficient balance Rp50.000',
  'Top up sekarang Rp 100.000 dan nikmati kemudahan',
  'Dapatkan cashback Rp 10.000 untuk pembayaran berikutnya',
  'Your card limits are increasing to Rp 10.000.000',
  'Pembayaran gagal Rp 32.000 karena saldonya kurang',
  'Gak bisa bayar Rp 20.000, saldo tidak cukup',
  'Yuk top up Rp 100.000 sekarang',
  'Promo spesial! Cashback hingga Rp 50.000 untuk transaksi QRIS pakai BCA mobile.',
];
const VALID: [string, string][] = [
  ['Pembayaran QRIS Rp 25.000 di KOPI berhasil. Saldo kurang dari Rp 50.000', '25000.00'],
  ['Pembayaran Rp 25.000 berhasil. Yuk top up saldo sekarang', '25000.00'],
  ['Transfer Rp 150.000 ke ANDI berhasil, jangan lupa top up e-money', '150000.00'],
  ['Uang masuk Rp 100.000, card limit tetap', '100000.00'],
  ['Transfer berhasil Rp100.000, card limit tersisa Rp5.000.000', '100000.00'],
  ['Transfer Rp 150.000,00 ke ANDI SUSANTO berhasil. Saldo Rp 2.350.000,00', '150000.00'],
  ['Dana masuk Rp 500.000,00 dari BUDI SANTOSO ke rekening 123xxx890. Saldo Rp 2.850.000,00', '500000.00'],
  ['Top Up GoPay Rp 100.000 berhasil', '100000.00'],
  ['Financial Diary: Pengeluaran sebesar IDR 11,000.00 di kategori Belanja.', '11000.00'],
];

describe('audit notification matrix (clause semantics)', () => {
  it.each(BLOCKED)('blocks %s', (text) => {
    expect(parseNotification(ruleById('bca')!, 'BCA', text).kind).toBe('blocked');
  });
  it.each(VALID)('keeps %s', (text, amount) => {
    expect(parseNotification(ruleById('bca')!, 'BCA', text)).toMatchObject({ kind: 'candidate', amount });
  });
  it('a completed top-up is valid, a top-up call to action is not', () => {
    expect(parseNotification(ruleById('gopay')!, 'Top up berhasil', 'Top up Rp10.000 via BCA Mobile banking udah masuk.')).toMatchObject({ kind: 'candidate', type: 'income' });
    expect(parseNotification(ruleById('gopay')!, 'GoPay', 'Top up Rp100.000 sekarang').kind).toBe('blocked');
  });
  it('security text still blocks even next to a completed transaction', () => {
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Pembayaran Rp 25.000 berhasil. Kode OTP kamu 123456')).toEqual({ kind: 'blocked', reason: 'security' });
  });
});

// Iteration 2 probes: bare card/bill context, title status + body amount with footers and every
// punctuation, not-yet-finished money, cancellation after success, and the "berhasil" promo
// wordings that must stay blocked. Same matrix on-device in notification_filter_test.dart.
const BLOCKED_2: [string, string][] = [
  ['BCA', 'Tagihan kartu kredit Rp500.000 jatuh tempo'],
  ['BCA', 'Kartu kredit limit Rp5.000.000'],
  ['BCA', 'Kartu debit Anda Rp5.000.000'],
  ['BCA', 'Limit kartu kredit Anda naik menjadi Rp10.000.000'],
  ['BCA', 'Menunggu pembayaran Rp50.000 di Tokopedia'],
  ['BCA', 'Pembayaran Rp50.000 sedang diproses'],
  ['BCA', 'Pembayaran Rp50.000 dalam proses'],
  ['BCA', 'Tagihan Rp100.000 belum dibayar'],
  ['BCA', 'Tagihan Rp100.000 belum lunas'],
  ['BCA', 'Tagihan Rp100.000 jatuh tempo besok, bayar sekarang'],
  ['BCA', 'Pembayaran Rp50.000 tidak disetujui'],
  ['BCA', 'Transfer Rp150.000 ke ANDI belum terkirim'],
  ['BCA', 'Pembayaran Rp50.000 kedaluwarsa'],
  ['BCA', 'Refund Rp50.000 akan diterima dalam 3 hari kerja'],
  ['BCA', 'Refund Rp50.000 akan masuk dalam 3 hari'],
  ['BCA', 'Pengembalian dana Rp50.000 sedang diproses'],
  ['BCA', 'Transfer Rp100.000 berhasil. Transaksi dibatalkan'],
  ['BCA', 'Promo berhasil diaktifkan Rp50.000'],
  ['BCA', 'Berhasil! Promo cashback hingga Rp10.000 untuk kamu'],
  ['BCA', 'Kamu berhasil mendapatkan voucher Rp25.000'],
  ['BCA', 'Voucher Rp25.000 berhasil diklaim'],
  ['BCA', 'Berhasil! Voucher Rp25.000 untuk kamu'],
  ['BCA', 'Yuk top up Rp100.000 sekarang biar transaksi berhasil'],
  ['BCA', 'Pembayaran berhasil. Promo cashback hingga Rp10.000'],
];
const VALID_2: [string, string, string][] = [
  ['Pembayaran Berhasil', 'Rp50.000 di KOPI. Promo cashback hingga Rp10.000 menantimu', '50000.00'],
  ['Transfer Berhasil', 'Rp150.000 ke ANDI. Jangan lupa top up e-money', '150000.00'],
  ['BCA', 'Pembayaran berhasil\nRp50.000 di KOPI\nYuk top up sekarang', '50000.00'],
  ['BCA', 'Pembayaran berhasil; Rp25.000 di KOPI; promo cashback hingga Rp10.000', '25000.00'],
  ['BCA', 'Pembayaran berhasil, Rp25.000 di KOPI. Promo spesial untuk kamu', '25000.00'],
  ['BCA', 'Berhasil! Pembayaran Rp25.000 di KOPI. Dapatkan cashback Rp10.000', '25000.00'],
  ['BCA', 'Pembayaran QRIS Rp25.000 berhasil dengan potongan harga untuk member', '25000.00'],
  ['BCA', 'Transaksi Berhasil\nRp50.000 di KOPI. Promo cashback hingga Rp10.000', '50000.00'],
  ['BCA', 'Pembayaran berhasil Rp25.000 dengan voucher', '25000.00'],
  ['BCA', 'Rp50.000 di KOPI. Pembayaran berhasil. Promo cashback hingga Rp10.000', '50000.00'],
  ['BCA', 'Saldo kurang dari Rp50.000. Pembayaran Rp25.000 berhasil', '25000.00'],
  ['BCA', 'Debit IDR 15,000.00 at ALFAMART', '15000.00'],
  ['BCA', 'Kredit Rp500.000 dari BUDI', '500000.00'],
  ['BCA', 'Pembayaran tagihan kartu kredit Rp500.000 berhasil', '500000.00'],
  ['BCA', 'Transaksi kartu kredit Rp250.000 di TOKO berhasil', '250000.00'],
  ['BCA', 'Pembayaran tagihan Rp100.000 berhasil sebelum jatuh tempo', '100000.00'],
  ['BCA', 'Pembayaran Rp25.000 berhasil. Tagihan berikutnya jatuh tempo besok', '25000.00'],
  ['BCA', 'Refund Rp50.000 diterima dari TOKO', '50000.00'],
];

describe('audit notification matrix, iteration 2', () => {
  it.each(BLOCKED_2)('blocks %s / %s', (title, text) => {
    expect(parseNotification(ruleById('bca')!, title, text).kind).toBe('blocked');
  });
  it.each(VALID_2)('keeps %s / %s', (title, text, amount) => {
    expect(parseNotification(ruleById('bca')!, title, text)).toMatchObject({ kind: 'candidate', amount });
  });
  it('statement mutasi keeps its direction; a credit card is not money in', () => {
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Debit IDR 15,000.00 at ALFAMART')).toMatchObject({ kind: 'candidate', type: 'expense' });
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Kredit Rp500.000 dari BUDI')).toMatchObject({ kind: 'candidate', type: 'income' });
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Pembayaran tagihan kartu kredit Rp500.000 berhasil')).toMatchObject({ kind: 'candidate', type: 'expense' });
  });
});

// Iteration 3 probes: approved card transactions (never an approved application, loan, limit or
// refund), bare diproses / kami proses / diajukan / dalam N hari, and an issued invoice. Same
// matrix on-device in notification_filter_test.dart.
const BLOCKED_3: [string, string][] = [
  ['BCA', 'Transaksi kartu kredit Rp250.000 tidak disetujui'],
  ['BCA', 'Transaksi kartu kredit Rp250.000 belum disetujui'],
  ['BCA', 'Pengajuan kartu kredit disetujui limit Rp5.000.000'],
  ['BCA', 'Pengajuan kartu kredit Anda telah disetujui dengan limit Rp5.000.000'],
  ['BCA', 'Pinjaman Rp5.000.000 disetujui'],
  ['BCA', 'Kenaikan limit kartu kredit disetujui menjadi Rp10.000.000'],
  ['BCA', 'Aplikasi kartu kredit disetujui, limit Rp5.000.000'],
  ['BCA', 'Pengajuan refund Rp50.000 disetujui'],
  ['BCA', 'Transfer Rp500.000 ke BUDI sedang kami proses'],
  ['BCA', 'Pembayaran Rp50.000 diproses'],
  ['BCA', 'Transfer Rp100.000 ke ANDI kami proses'],
  ['BCA', 'Pembayaran Rp50.000 masih kami proses'],
  ['BCA', 'Refund Rp50.000 diproses, dana kembali dalam 3 hari kerja'],
  ['BCA', 'Pengembalian dana Rp50.000 disetujui, dana kembali dalam 7 hari'],
  ['BCA', 'Refund Rp50.000 diajukan'],
  ['BCA', 'Refund Rp50.000 disetujui'],
  ['BCA', 'Refund Rp50.000 kembali dalam 3-5 hari kerja'],
  ['BCA', 'Dana Rp50.000 akan kembali dalam beberapa hari'],
  ['BCA', 'Refund Rp50.000 belum kembali'],
  ['BCA', 'Transfer Rp100.000 ke ANDI tertunda'],
  ['BCA', 'Transaksi Rp50.000 memerlukan persetujuan'],
  ['BCA', 'Permintaan pembayaran Rp50.000 dari ANDI'],
  ['BCA', 'Payment Rp50.000 being processed'],
  ['BCA', 'Invoice pembayaran Rp100.000 berhasil diterbitkan. Bayar sebelum jatuh tempo'],
  ['BCA', 'Tagihan kartu kredit Rp500.000 diterbitkan, jatuh tempo 25 Des'],
];
const VALID_3: [string, string, string][] = [
  ['BCA', 'Transaksi kartu kredit Rp250.000 di TOKO disetujui', '250000.00'],
  ['BCA', 'Pembelian dengan kartu debit Rp75.000 di ALFAMART disetujui', '75000.00'],
  ['BCA', 'Transaksi kartu kredit Rp250.000 telah disetujui', '250000.00'],
  ['BCA', 'Pembayaran kartu kredit Rp250.000 approved', '250000.00'],
  ['BCA', 'Transaksi kartu debit Rp75.000 di ALFAMART telah tercatat', '75000.00'],
  ['BCA', 'Transaksi kartu debit Rp75.000 tercatat di ALFAMART', '75000.00'],
  ['Transaksi Disetujui', 'Rp250.000 di TOKO. Promo cashback hingga Rp10.000', '250000.00'],
  ['BCA', 'Card transaction Rp250.000 approved', '250000.00'],
  ['BCA', 'Pembayaran Rp50.000 telah diproses', '50000.00'],
  ['BCA', 'Transfer Rp100.000 ke ANDI sudah diproses', '100000.00'],
  ['BCA', 'Pembayaran Rp50.000 berhasil diproses', '50000.00'],
  ['BCA', 'Refund Rp50.000 sudah masuk ke saldo', '50000.00'],
  ['BCA', 'Pengembalian dana Rp50.000 berhasil', '50000.00'],
  ['BCA', 'Refund Rp50.000 telah diterima', '50000.00'],
  ['BCA', 'Saldo kurang dari Rp100.000. Uang masuk Rp500.000 dari IBU', '500000.00'],
  ['BCA', 'Pembayaran pinjaman Rp500.000 berhasil', '500000.00'],
];

describe('audit notification matrix, iteration 3', () => {
  it.each(BLOCKED_3)('blocks %s / %s', (title, text) => {
    expect(parseNotification(ruleById('bca')!, title, text).kind).toBe('blocked');
  });
  it.each(VALID_3)('keeps %s / %s', (title, text, amount) => {
    expect(parseNotification(ruleById('bca')!, title, text)).toMatchObject({ kind: 'candidate', amount });
  });
  it('approved card wording keeps its merchant; an unclear card direction goes to Inbox Review', () => {
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Pembelian dengan kartu debit Rp75.000 di ALFAMART disetujui')).toMatchObject({ kind: 'candidate', type: 'expense', merchant: 'ALFAMART' });
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Transaksi kartu debit Rp75.000 di ALFAMART telah tercatat')).toMatchObject({ kind: 'candidate', type: null, merchant: 'ALFAMART' });
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Refund Rp50.000 sudah masuk ke saldo')).toMatchObject({ kind: 'candidate', type: 'income' });
  });
  it('the merchant comes from the rescuing unit, never from a balance warning', () => {
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Saldo kurang dari Rp100.000. Uang masuk Rp500.000 dari IBU')).toMatchObject({ kind: 'candidate', amount: '500000.00', merchant: 'IBU' });
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Saldo kurang dari Rp100.000. Uang masuk Rp500.000')).toMatchObject({ kind: 'candidate', amount: '500000.00', merchant: null });
  });
});

async function setup() {
  const u = await registerUser();
  const call = async (method: string, path: string, body?: unknown) => {
    const res = await api(method, path, { token: u.accessToken, body });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  };
  const account = async (name: string, initialBalance = '0.00') => (await call('POST', '/accounts', { name, type: 'bank', initialBalance })).body.account.id as number;
  const { body } = await call('GET', '/categories');
  const cat = (name: string, type: string) => (body.categories as { id: number; name: string; type: string }[]).find((k) => k.name === name && k.type === type)!.id;
  const tx = async (b: Record<string, unknown>) => {
    const res = await call('POST', '/transactions', b);
    if (res.status !== 201) throw new Error(`create failed: ${JSON.stringify(res.body)}`);
    return res.body.transaction;
  };
  const csv = async (query = '') => {
    const res = await api('GET', `/reports/export.csv${query}`, { token: u.accessToken });
    // ignoreBOM: Response.text() would strip the BOM we want to assert.
    return { status: res.status, headers: res.headers, text: new TextDecoder('utf-8', { ignoreBOM: true }).decode(await res.arrayBuffer()) };
  };
  return { u, call, account, cat, tx, csv };
}
const wib = (local: string) => `${local}+07:00`;

describe('balance adjustment (audit)', () => {
  it('moves the ledger up and down, zero delta writes nothing, and never pollutes cashflow/surplus', async () => {
    const { u, call, account, cat, tx, csv } = await setup();
    const bca = await account('BCA', '1000000.00');
    // One fixed instant for both surplus reads. The endpoint averages over (now - first
    // transaction), so its monthlySurplus legitimately drifts by cents per second of wall clock
    // and can never be compared across two requests; monthlySurplus(db, userId, now) takes the
    // instant, which makes this exact instead of a tolerance an adjustment could hide inside.
    const now = new Date();
    const longAgo = new Date(now.getTime() - 60 * 86_400_000).toISOString();
    await tx({ type: 'income', amount: '300000', accountId: bca, categoryId: cat('Uang Saku', 'income'), transactedAt: longAgo });
    await tx({ type: 'expense', amount: '50000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), transactedAt: now.toISOString() });
    // Custom ranges are capped at 366 inclusive days in v1.0.1; cover both transactions.
    const flowFrom = new Date(now.getTime() - 90 * 86_400_000).toISOString().slice(0, 10);
    const flowTo = new Date(now.getTime() + 86_400_000).toISOString().slice(0, 10);
    const flow = () => call('GET', `/reports/cashflow?period=custom&from=${flowFrom}&to=${flowTo}`).then((r) => r.body);
    const before = await flow();
    const surplusBefore = await monthlySurplus(db, u.user.id, now);
    expect(surplusBefore.source).toBe('history');
    expect(surplusBefore.cents).toBeGreaterThan(0n);

    const up = await call('PATCH', `/accounts/${bca}/balance`, { balance: '5000000.00' });
    expect(up.status).toBe(200);
    expect(up.body.account.balance).toBe('5000000.00');
    const down = await call('PATCH', `/accounts/${bca}/balance`, { balance: '4000000.00' });
    expect(down.body.account.balance).toBe('4000000.00');

    const history = (await call('GET', '/transactions?limit=100')).body.transactions;
    const adjustments = history.filter((t: { source: string }) => t.source === 'adjustment');
    expect(adjustments.map((t: { type: string; amount: string }) => [t.type, t.amount])).toEqual([
      ['expense', '1000000.00'],
      ['income', '3750000.00'],
    ]);
    // Zero delta: no new row.
    await call('PATCH', `/accounts/${bca}/balance`, { balance: '4000000.00' });
    expect((await call('GET', '/transactions?limit=100')).body.transactions).toHaveLength(history.length);

    const after = await flow();
    expect(after.income).toBe(before.income);
    expect(after.expense).toBe(before.expense);
    expect(after.categories).toEqual(before.categories);
    // Same instant, so any difference is the adjustment leaking in, however small. The two
    // adjustments net +2.750.000, which would move the average by well over a million.
    expect(await monthlySurplus(db, u.user.id, now)).toEqual(surplusBefore);
    expect(after.monthlySurplus).not.toBeNull();
    // Still visible in the export, labelled.
    expect((await csv()).text).toContain(',adjustment,');
  });

  it("another user's wallet is 404, archived is 409, negative target is 400", async () => {
    const a = await setup();
    const b = await setup();
    const mine = await a.account('BCA', '100000.00');
    expect((await b.call('PATCH', `/accounts/${mine}/balance`, { balance: '1' })).status).toBe(404);
    expect((await a.call('PATCH', `/accounts/${mine}/balance`, { balance: '-5' })).status).toBe(400);
    await a.call('PATCH', `/accounts/${mine}`, { isArchived: true });
    const archived = await a.call('PATCH', `/accounts/${mine}/balance`, { balance: '200000' });
    expect(archived.status).toBe(409);
    expect(archived.body.error.code).toBe('ACCOUNT_ARCHIVED');
  });
});

describe('CSV export (audit)', () => {
  it('auth, isolation, filters, transfer destination, Jakarta dates, BOM and formula safety', async () => {
    expect((await api('GET', '/reports/export.csv')).status).toBe(401);
    const { account, cat, tx, csv } = await setup();
    const other = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay');
    await tx({ type: 'expense', amount: '25000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), note: '=2+2', transactedAt: wib('2026-03-10T23:30:00') });
    await tx({ type: 'transfer', amount: '400000', adminFee: '2500', accountId: bca, destinationAccountId: gopay, transactedAt: wib('2026-03-12T09:00:00') });
    await tx({ type: 'income', amount: '777000', accountId: bca, categoryId: cat('Uang Saku', 'income'), transactedAt: wib('2026-04-01T00:00:00') });
    const secret = await other.account('RahasiaOrang', '500000.00');
    await other.tx({ type: 'expense', amount: '12345', accountId: secret, categoryId: other.cat('Belanja', 'expense'), note: 'milik orang lain' });

    const all = await csv();
    expect(all.status).toBe(200);
    expect(all.text.charCodeAt(0)).toBe(0xfeff);
    expect(all.headers.get('content-disposition')).toMatch(/bmkg-laporan-\d{8}\.csv/);
    expect(all.text).not.toContain('RahasiaOrang');
    expect(all.text).not.toContain('milik orang lain');
    // Jakarta wall clock with offset (23:30 WIB, not 16:30 UTC), formula neutralised.
    expect(all.text).toContain('2026-03-10T23:30:00+07:00,expense,manual,25000.00');
    expect(all.text).toContain("'=2+2");
    // Transfer keeps both wallets.
    expect(all.text).toContain('transfer,manual,400000.00,2500.00,BCA,GoPay');

    expect((await csv('?type=income')).text).toContain('777000.00');
    expect((await csv('?type=income')).text).not.toContain('25000.00');
    expect((await csv('?start_date=2026-03-01&end_date=2026-03-31')).text).not.toContain('777000.00');
    expect((await csv(`?account_id=${gopay}`)).text).toContain('transfer');
    expect((await csv(`?category_id=${cat('Makan & Minum', 'expense')}`)).text).toContain('25000.00');
    expect((await csv('?q=2%2B2')).text).toContain('25000.00');
    expect((await csv('?start_date=2026-03-31&end_date=2026-03-01')).status).toBe(400);
  });

  it('q matches %, _ and backslash literally, never as LIKE wildcards', async () => {
    const { account, cat, tx, csv } = await setup();
    const bca = await account('BCA', '10000000.00');
    const rows: [string, string][] = [
      ['111000', 'diskon 100% asli'],
      ['222000', 'diskon 1000 asli'], // a % wildcard would swallow this one too
      ['333000', 'kode_a'],
      ['444000', 'kodeXa'], // an _ wildcard would match this one too
      ['555000', 'path\file'],
      ['666000', 'pathfile'],
    ];
    for (const [amount, note] of rows) await tx({ type: 'expense', amount, accountId: bca, categoryId: cat('Belanja', 'expense'), note });
    const found = async (q: string) => (await csv(`?q=${encodeURIComponent(q)}`)).text;
    const percent = await found('100%');
    expect(percent).toContain('111000.00');
    expect(percent).not.toContain('222000.00');
    const underscore = await found('kode_a');
    expect(underscore).toContain('333000.00');
    expect(underscore).not.toContain('444000.00');
    const backslash = await found('path\file');
    expect(backslash).toContain('555000.00');
    expect(backslash).not.toContain('666000.00');
    expect(await found('%')).not.toContain('222000.00');
    expect(await found('_')).not.toContain('444000.00');
  });

  it('an export past the cap is a clear error, not an unbounded buffer', async () => {
    const { u, account, csv } = await setup();
    const bca = await account('BCA', '1000000.00');
    const row = { userId: u.user.id, accountId: bca, type: 'expense' as const, amount: '1000.00', transactedAt: new Date('2026-03-10T00:00:00Z') };
    for (let done = 0; done <= MAX_EXPORT_ROWS; done += 1000) {
      await db.insert(transactions).values(Array.from({ length: Math.min(1000, MAX_EXPORT_ROWS + 1 - done) }, () => ({ ...row })));
    }
    const res = await csv();
    expect(res.status).toBe(400);
    expect(JSON.parse(res.text).error.code).toBe('EXPORT_TOO_LARGE');
    // Narrowing the range works again.
    expect((await csv('?start_date=2027-01-01&end_date=2027-01-31')).status).toBe(200);
  });
});
