import { describe, expect, it } from 'vitest';
import { expenseCategoryHint, incomeCategoryHint, resolveAutoCategory } from '../src/lib/parsers/category-hints.ts';
import { api, apiOn, notificationApp, registerUser } from './helpers.ts';

describe('Auto-Category Engine: hints', () => {
  it('recognises current Indonesian merchants and everyday words', () => {
    expect(expenseCategoryHint('Kopi Kenangan Sudirman')).toBe('makan');
    expect(expenseCategoryHint('nasi padang')).toBe('makan');
    expect(expenseCategoryHint('Gojek ke kampus')).toBe('transportasi');
    expect(expenseCategoryHint('Tiket.com Jakarta Bali')).toBe('transportasi');
    expect(expenseCategoryHint('bayar wifi IndiHome')).toBe('kos');
    expect(expenseCategoryHint('Tokopedia')).toBe('belanja');
    expect(expenseCategoryHint('Top up diamond Mobile Legends')).toBe('hiburan');
    expect(expenseCategoryHint('K24 beli obat')).toBe('kesehatan');
    expect(expenseCategoryHint('Ruangguru')).toBe('pendidikan');
    // ShopeeFood is food before Shopee is shopping; GrabFood before Grab.
    expect(expenseCategoryHint('ShopeeFood')).toBe('makan');
    expect(expenseCategoryHint('GrabFood')).toBe('makan');
    expect(expenseCategoryHint('Grab')).toBe('transportasi');
  });

  it('recognises income words with the new Cashback & Refund', () => {
    expect(incomeCategoryHint('Gaji Mei')).toBe('gaji');
    expect(incomeCategoryHint('freelance desain logo')).toBe('gaji');
    expect(incomeCategoryHint('Cashback Shopee')).toBe('cashback');
    expect(incomeCategoryHint('refund tiket')).toBe('cashback');
    expect(incomeCategoryHint('Bonus akhir tahun')).toBe('hadiah');
    expect(incomeCategoryHint('uang saku dari mama')).toBe('uang-saku');
    expect(incomeCategoryHint('entah apa')).toBeNull();
    expect(incomeCategoryHint(null)).toBeNull();
  });

  it('resolveAutoCategory: merchant beats note, and nothing recognised is "lainnya", never null', () => {
    expect(resolveAutoCategory('expense', 'makan siang', 'Indomaret')).toBe('belanja');
    expect(resolveAutoCategory('expense', 'makan siang', null)).toBe('makan');
    expect(resolveAutoCategory('expense', 'zzz', 'qqq')).toBe('lainnya');
    expect(resolveAutoCategory('expense')).toBe('lainnya');
    expect(resolveAutoCategory('income', 'THR lebaran')).toBe('gaji');
    expect(resolveAutoCategory('income', 'misterius')).toBe('lainnya');
  });
});

async function setup() {
  const u = await registerUser();
  const call = (method: string, path: string, body?: unknown) =>
    path === '/inbox/notifications' ? apiOn(notificationApp, method, path, { token: u.accessToken, body }) : api(method, path, { token: u.accessToken, body });
  const { account } = await (await call('POST', '/accounts', { name: 'GoPay', type: 'ewallet', initialBalance: 1_000_000 })).json();
  const { categories } = await (await call('GET', '/categories')).json();
  const named = (name: string, type: string) => categories.find((k: { name: string; type: string }) => k.name === name && k.type === type).id as number;
  const post = async (body: Record<string, unknown>) => {
    const res = await call('POST', '/transactions', { accountId: account.id, amount: 10000, ...body });
    return { status: res.status, body: await res.json() };
  };
  return { u, call, account, named, post };
}

describe('POST /transactions without categoryId', () => {
  it('fills the category from the note, falling back to Lainnya', async () => {
    const { post, named } = await setup();
    expect((await post({ type: 'expense', note: 'nasi padang' })).body.transaction.categoryId).toBe(named('Makan & Minum', 'expense'));
    expect((await post({ type: 'expense', note: 'Gojek' })).body.transaction.categoryId).toBe(named('Transportasi', 'expense'));
    expect((await post({ type: 'expense', note: 'sesuatu yang aneh' })).body.transaction.categoryId).toBe(named('Lainnya', 'expense'));
    expect((await post({ type: 'expense' })).body.transaction.categoryId).toBe(named('Lainnya', 'expense'));
    expect((await post({ type: 'income', note: 'cashback ShopeePay' })).body.transaction.categoryId).toBe(named('Cashback & Refund', 'income'));
    expect((await post({ type: 'income', note: 'gaji Mei' })).body.transaction.categoryId).toBe(named('Gaji & Freelance', 'income'));
    expect((await post({ type: 'income', note: 'dikasih' })).body.transaction.categoryId).toBe(named('Lainnya', 'income'));
  });

  it('never overrides a category the user picked, and still checks it against the type', async () => {
    const { post, named } = await setup();
    const picked = await post({ type: 'expense', note: 'nasi padang', categoryId: named('Hiburan', 'expense') });
    expect(picked.body.transaction.categoryId).toBe(named('Hiburan', 'expense'));
    const wrongType = await post({ type: 'expense', categoryId: named('Uang Saku', 'income') });
    expect(wrongType).toMatchObject({ status: 400, body: { error: { code: 'INVALID_CATEGORY' } } });
  });

  it('re-chooses on edit when only the type changes, and leaves transfers category-free', async () => {
    const { post, named, call, account } = await setup();
    const created = await post({ type: 'expense', note: 'cashback voucher', categoryId: named('Belanja', 'expense') });
    const id = created.body.transaction.id;
    const edited = await (await call('PATCH', `/transactions/${id}`, { type: 'income' })).json();
    expect(edited.transaction).toMatchObject({ type: 'income', categoryId: named('Cashback & Refund', 'income') });

    const { account: other } = await (await call('POST', '/accounts', { name: 'Jago', type: 'bank', initialBalance: 0 })).json();
    const transfer = await post({ type: 'transfer', destinationAccountId: other.id, accountId: account.id });
    expect(transfer.body.transaction.categoryId).toBeNull();
  });
});

describe('inbox candidates', () => {
  it('suggest Lainnya for an unknown merchant, so the 1-tap approve works', async () => {
    const { call, named } = await setup();
    const notify = (text: string) => call('POST', '/inbox/notifications', { packageName: 'com.gojek.gopay', title: '', text, postedAt: new Date().toISOString() });

    const unknown = await (await notify('Pembayaran Rp 32.000 ke Zxq Mnb berhasil.')).json();
    expect(unknown.item).toMatchObject({ type: 'expense', categoryId: named('Lainnya', 'expense') });
    const ok = await call('POST', `/inbox/${unknown.item.id}/approve`, {});
    expect(ok.status).toBe(200);
    expect((await ok.json()).transaction).toMatchObject({ categoryId: named('Lainnya', 'expense'), pocketId: null, pocketDeductionAmount: '0.00' });
  });

  it('an approve that clears the category lets the engine choose from the merchant and note', async () => {
    const { call, named } = await setup();
    const sent = await (
      await call('POST', '/inbox/notifications', { packageName: 'com.gojek.gopay', title: '', text: 'Pembayaran Rp 12.000 ke Warung Bu Siti berhasil.', postedAt: new Date().toISOString() })
    ).json();
    const ok = await call('POST', `/inbox/${sent.item.id}/approve`, { categoryId: null, note: 'sarapan' });
    expect(ok.status).toBe(200);
    expect((await ok.json()).transaction.categoryId).toBe(named('Makan & Minum', 'expense'));
  });
});