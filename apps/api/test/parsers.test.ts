import { describe, expect, it } from 'vitest';
import { expenseCategoryHint } from '../src/lib/parsers/category-hints.ts';
import { parseNotification, type NotificationParse } from '../src/lib/parsers/notification.ts';
import { APP_RULES, ruleById, ruleForPackage, type AppId } from '../src/lib/parsers/notification-rules.ts';
import { parseReceipt } from '../src/lib/parsers/receipt.ts';
import { findTransactionAmount, normalizeRupiah } from '../src/lib/parsers/rupiah.ts';

describe('Rupiah normalisation', () => {
  it.each([
    ['15.000', '15000.00'],
    ['15.000,00', '15000.00'],
    ['15,000.00', '15000.00'],
    ['15000', '15000.00'],
    ['1.500.000,5', '1500000.50'],
    ['1,250,000', '1250000.00'],
    ['250', '250.00'],
  ])('%s -> %s', (raw, expected) => expect(normalizeRupiah(raw)).toBe(expected));

  it.each(['0', '0,00', '1.50.000', 'abc', '12345678901234'])('rejects %s', (raw) => expect(normalizeRupiah(raw)).toBeNull());

  it('reads Rp, Rp. and IDR prefixes, skipping balances and fees', () => {
    expect(findTransactionAmount('Transfer Rp15.000 berhasil')).toBe('15000.00');
    expect(findTransactionAmount('Bayar Rp 15.000,00 sukses')).toBe('15000.00');
    expect(findTransactionAmount('Debit IDR 15,000.00 at ALFAMART')).toBe('15000.00');
    expect(findTransactionAmount('Saldo Rp 2.000.000. Transfer Rp. 50.000 ke Andi')).toBe('50000.00');
    expect(findTransactionAmount('Biaya admin Rp2.500, transfer Rp100.000')).toBe('100000.00');
    expect(findTransactionAmount('Pesanan kamu sudah dikirim')).toBeNull();
  });
});

type Case = { title: string; text: string };
type Expect = { type: 'income' | 'expense' | null; amount: string; merchant?: string | null; categoryIcon?: string | null };

// skill notification-parser-pattern: per app (a) outgoing, (b) incoming, (c) promo ignored, (d) OTP blocked.
const CASES: Record<AppId, { out: [Case, Expect]; in: [Case, Expect]; promo: Case; otp: Case }> = {
  bca: {
    out: [
      { title: 'm-Transfer BCA', text: 'Transfer Rp 150.000,00 ke ANDI SUSANTO berhasil. Saldo Rp 2.350.000,00' },
      { type: 'expense', amount: '150000.00', merchant: 'ANDI SUSANTO' },
    ],
    in: [
      { title: 'BCA', text: 'Dana masuk Rp 500.000,00 dari BUDI SANTOSO ke rekening 123xxx890. Saldo Rp 2.850.000,00' },
      { type: 'income', amount: '500000.00', merchant: 'BUDI SANTOSO' },
    ],
    promo: { title: 'BCA mobile', text: 'Promo spesial! Cashback hingga Rp 50.000 untuk transaksi QRIS pakai BCA mobile.' },
    otp: { title: 'BCA', text: 'Kode OTP BCA kamu 123456. RAHASIAKAN, jangan berikan kode ini ke siapa pun termasuk petugas BCA.' },
  },
  mandiri: {
    out: [
      { title: "Livin' by Mandiri", text: 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.' },
      { type: 'expense', amount: '25000.00', merchant: 'KOPI KENANGAN', categoryIcon: 'makan' },
    ],
    in: [
      { title: "Livin' by Mandiri", text: 'Kamu menerima transfer Rp 1.000.000 dari SITI AMINAH.' },
      { type: 'income', amount: '1000000.00', merchant: 'SITI AMINAH' },
    ],
    promo: { title: "Livin' by Mandiri", text: "Diskon 50% pakai Livin' Sukha! Voucher terbatas, buruan." },
    otp: { title: "Livin' by Mandiri", text: 'Kode verifikasi kamu 482913. Jangan bagikan kode ini kepada siapa pun.' },
  },
  jago: {
    out: [
      { title: 'Pembayaran berhasil', text: 'Uang keluar Rp35.000 ke GOJEK dari Kantong Utama.' },
      { type: 'expense', amount: '35000.00', merchant: 'GOJEK', categoryIcon: 'transportasi' },
    ],
    in: [
      { title: 'Uang masuk', text: 'Kamu menerima Rp200.000 dari RINA WIJAYA ke Kantong Utama.' },
      { type: 'income', amount: '200000.00', merchant: 'RINA WIJAYA' },
    ],
    promo: { title: 'Jago', text: 'Bunga hingga 4%? Cek promo Kantong Jago sekarang!' },
    otp: { title: 'Jago', text: 'Jangan berikan PIN dan OTP kepada siapa pun. Kode: 5521' },
  },
  gopay: {
    out: [
      { title: 'Pembayaran berhasil', text: 'Pembayaran Rp 32.000 ke Warung Bu Siti berhasil.' },
      { type: 'expense', amount: '32000.00', merchant: 'Warung Bu Siti', categoryIcon: 'makan' },
    ],
    in: [{ title: 'GoPay', text: 'Kamu terima Rp50.000 dari Dimas Pratama.' }, { type: 'income', amount: '50000.00', merchant: 'Dimas Pratama' }],
    promo: { title: 'GoPay', text: 'Voucher GoFood diskon s.d. Rp 25.000 khusus hari ini!' },
    otp: { title: 'GoPay', text: 'Kode OTP GoPay kamu: 9182. Jangan kasih kode ini ke siapa pun, termasuk Gojek.' },
  },
  ovo: {
    out: [
      { title: 'OVO', text: 'Pembayaran Rp 15.000 di Indomaret Margonda berhasil.' },
      { type: 'expense', amount: '15000.00', merchant: 'Indomaret Margonda', categoryIcon: 'belanja' },
    ],
    in: [{ title: 'OVO', text: 'Top Up OVO Cash Rp 200.000 berhasil.' }, { type: 'income', amount: '200000.00', merchant: null }],
    promo: { title: 'OVO', text: 'Cashback hingga 60% pakai OVO di merchant favoritmu!' },
    otp: { title: 'OVO', text: 'JANGAN BERIKAN kode ini kepada siapa pun. Kode verifikasi OVO: 4412' },
  },
  dana: {
    out: [
      { title: 'DANA', text: 'Kamu berhasil bayar Rp20.000 ke Alfamart pakai DANA.' },
      { type: 'expense', amount: '20000.00', merchant: 'Alfamart', categoryIcon: 'belanja' },
    ],
    in: [{ title: 'DANA', text: 'Kamu menerima Rp75.000 dari Rizky lewat DANA.' }, { type: 'income', amount: '75000.00', merchant: 'Rizky' }],
    promo: { title: 'DANA', text: 'Ada voucher DANA Deals buat kamu, cek sekarang!' },
    otp: { title: 'DANA', text: 'Kode OTP DANA kamu 662781, berlaku 2 menit. Jangan bagikan ke siapa pun.' },
  },
  shopeepay: {
    out: [
      { title: 'ShopeePay', text: 'Pembayaran ShopeePay Rp 45.000 di Kopi Janji Jiwa berhasil.' },
      { type: 'expense', amount: '45000.00', merchant: 'Kopi Janji Jiwa', categoryIcon: 'makan' },
    ],
    in: [{ title: 'ShopeePay', text: 'Isi saldo ShopeePay Rp100.000 berhasil.' }, { type: 'income', amount: '100000.00' }],
    promo: { title: 'Shopee', text: 'Flash Sale 12.12! Gratis Ongkir + Cashback s.d. Rp 100.000' },
    otp: { title: 'Shopee', text: '[Shopee] Kode verifikasi: 381920. JANGAN BERIKAN kode ini kepada siapa pun.' },
  },
};

describe.each(APP_RULES.map((r) => [r.label, r] as const))('notification rule %s (FR-006)', (_label, rule) => {
  const c = CASES[rule.id];
  const parse = (x: Case) => parseNotification(rule, x.title, x.text);

  it('(a) reads a valid outgoing transaction', () => {
    expect(parse(c.out[0])).toMatchObject({ kind: 'candidate', ...c.out[1] });
  });

  it('(b) reads a valid incoming transaction', () => {
    expect(parse(c.in[0])).toMatchObject({ kind: 'candidate', ...c.in[1] });
  });

  it('(c) ignores a promo message', () => {
    expect(parse(c.promo)).toEqual<NotificationParse>({ kind: 'blocked', reason: 'promo' });
  });

  it('(d) blocks an OTP / security message', () => {
    expect(parse(c.otp)).toEqual<NotificationParse>({ kind: 'blocked', reason: 'security' });
  });

  it('maps every package back to the rule', () => {
    for (const p of rule.packages) expect(ruleForPackage(p)?.id).toBe(rule.id);
    expect(ruleById(rule.id)).toBe(rule);
  });
});

describe('notification fallback', () => {
  const bca = ruleById('bca')!;

  it('keeps an amount with an unclear direction as a candidate without type or merchant', () => {
    expect(parseNotification(bca, 'BCA', 'Transaksi Rp 99.000 BERHASIL')).toEqual({ kind: 'candidate', type: null, amount: '99000.00', merchant: null, categoryIcon: null });
  });

  it('wording that says both ways has no type', () => {
    expect(parseNotification(ruleById('gopay')!, 'GoPay', 'Kamu menerima pembayaran Rp 10.000 dari Toko Rina')).toMatchObject({ type: null, amount: '10000.00' });
  });

  it('ignores a notification without an amount', () => {
    expect(parseNotification(ruleById('shopeepay')!, 'Shopee', 'Pesanan kamu sudah dikirim')).toEqual({ kind: 'ignored', reason: 'no_amount' });
  });

  it('a bank top-up to an e-wallet is money out', () => {
    expect(parseNotification(bca, 'BCA', 'Top Up GoPay Rp 100.000 berhasil')).toMatchObject({ type: 'expense' });
  });

  it('reads BCA mobile Financial Diary expense and GoPay Top up notifications', () => {
    expect(parseNotification(bca, 'BCA mobile', 'Financial Diary: Pengeluaran sebesar IDR 11,000.00 di kategori Belanja.')).toEqual({
      kind: 'candidate',
      type: 'expense',
      amount: '11000.00',
      merchant: null,
      categoryIcon: 'belanja',
    });
    expect(parseNotification(ruleById('gopay')!, 'Top up berhasil', 'Top up Rp10.000 via BCA Mobile banking udah masuk.')).toEqual({
      kind: 'candidate',
      type: 'income',
      amount: '10000.00',
      merchant: null,
      categoryIcon: null,
    });
  });

  it('unknown packages have no rule', () => expect(ruleForPackage('com.whatsapp')).toBeNull());
});

describe('receipt parser (FR-007)', () => {
  const now = new Date('2026-12-13T03:00:00Z');

  it('reads total, merchant, printed date/time and category from a minimarket receipt', () => {
    const text = [
      'INDOMARET',
      'JL. MARGONDA RAYA NO 1',
      'DEPOK',
      '12/12/2026 14:32',
      'AQUA 600ML      2    7.000',
      'ROTI TAWAR      1   15.500',
      'SUBTOTAL            22.500',
      'TOTAL               22.500',
      'TUNAI               50.000',
      'KEMBALI             27.500',
    ].join('\n');
    expect(parseReceipt(text, now)).toEqual({
      amount: '22500.00',
      merchant: 'INDOMARET',
      transactedAt: new Date('2026-12-12T07:32:00Z'),
      categoryIcon: 'belanja',
    });
  });

  it('prefers Grand Total and reads an Indonesian month name', () => {
    const text = 'KOPI KENANGAN\nRuko Margonda Blok A\n12 Des 2026\nKopi Susu 2x 18.000\nTotal 36.000\nPPN 10% 3.600\nGrand Total Rp 39.600\nCash Rp 50.000';
    expect(parseReceipt(text, now)).toMatchObject({ amount: '39600.00', merchant: 'KOPI KENANGAN', categoryIcon: 'makan' });
    expect(parseReceipt(text, now).transactedAt).toEqual(new Date('2026-12-12T05:00:00Z')); // noon WIB without a printed time
  });

  it('takes the figure from the next line when OCR splits a row', () => {
    expect(parseReceipt('Warung Sate Pak Kumis\nTOTAL BAYAR\n38,000', now).amount).toBe('38000.00');
  });

  it('leaves unreadable fields empty so the user can fill them in', () => {
    expect(parseReceipt('#### ~~~ 12\n@@@', now)).toEqual({ amount: null, merchant: null, transactedAt: null, categoryIcon: null });
  });

  it('ignores impossible and far-away dates', () => {
    expect(parseReceipt('TOKO\n31/02/2026\nTOTAL 10.000', now).transactedAt).toBeNull();
    expect(parseReceipt('TOKO\n01/01/2019\nTOTAL 10.000', now).transactedAt).toBeNull();
  });

  it('category hints', () => {
    expect(expenseCategoryHint('ShopeeFood - Ayam Geprek')).toBe('makan');
    expect(expenseCategoryHint('GRAB')).toBe('transportasi');
    expect(expenseCategoryHint('Token PLN')).toBe('kos');
    expect(expenseCategoryHint('Toko Sinar')).toBeNull();
  });
});
