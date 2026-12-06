import { describe, expect, it } from 'vitest';
import { api, registerUser } from './helpers.ts';

async function setup() {
  const u = await registerUser();
  const call = async (method: string, path: string, body?: unknown) => {
    const res = await api(method, path, { token: u.accessToken, body });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  };
  const account = async (name: string, initialBalance: string) =>
    (await call('POST', '/accounts', { name, type: 'bank', initialBalance })).body.account.id as number;
  const { body } = await call('GET', '/categories');
  const cat = (name: string, type: string) =>
    (body.categories as { id: number; name: string; type: string }[]).find((k) => k.name === name && k.type === type)!.id;
  const balances = async () => {
    const list = (await call('GET', '/accounts')).body;
    return Object.fromEntries((list.accounts as { name: string; balance: string }[]).map((a) => [a.name, a.balance]));
  };
  return { u, call, account, cat, balances };
}

describe('transactions (FR-003)', () => {
  it('expense lowers and income raises the account balance', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '100000.00');

    const out = await call('POST', '/transactions', { type: 'expense', amount: '25000.50', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), note: 'Kopi' });
    expect(out.status).toBe(201);
    expect(out.body.transaction).toMatchObject({ type: 'expense', amount: '25000.50', adminFee: '0.00', note: 'Kopi', source: 'manual', destinationAccountId: null });
    expect(await balances()).toEqual({ BCA: '74999.50' });

    const inc = await call('POST', '/transactions', { type: 'income', amount: 500000, accountId: bca, categoryId: cat('Uang Saku', 'income') });
    expect(inc.status).toBe(201);
    expect(await balances()).toEqual({ BCA: '574999.50' });
  });

  it('rejects expenses and transfers that would make the wallet balance negative', async () => {
    const { call, account, cat, balances } = await setup();
    const gopay = await account('GoPay', '450000.00');
    const bca = await account('BCA', '100000.00');

    const exp = await call('POST', '/transactions', { type: 'expense', amount: '600000', accountId: gopay, categoryId: cat('Belanja', 'expense') });
    expect(exp.status).toBe(400);
    expect(exp.body.error.code).toBe('INSUFFICIENT_BALANCE');

    const tr = await call('POST', '/transactions', { type: 'transfer', amount: '450000', adminFee: '2500', accountId: gopay, destinationAccountId: bca });
    expect(tr.status).toBe(400);
    expect(tr.body.error.code).toBe('INSUFFICIENT_BALANCE');

    expect(await balances()).toEqual({ GoPay: '450000.00', BCA: '100000.00' });
  });

  it('transfer moves amount, charges admin fee to the source and books it under Biaya Admin', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay', '0.00');

    const res = await call('POST', '/transactions', { type: 'transfer', amount: '200000', adminFee: '1000', accountId: bca, destinationAccountId: gopay, categoryId: cat('Belanja', 'expense') });
    expect(res.status).toBe(201);
    expect(res.body.transaction).toMatchObject({ type: 'transfer', amount: '200000.00', adminFee: '1000.00', categoryId: cat('Biaya Admin', 'expense') });
    expect(await balances()).toEqual({ BCA: '799000.00', GoPay: '200000.00' });

    // Without a fee there is no category at all.
    const free = await call('POST', '/transactions', { type: 'transfer', amount: '50000', accountId: gopay, destinationAccountId: bca });
    expect(free.body.transaction).toMatchObject({ adminFee: '0.00', categoryId: null });
    expect(await balances()).toEqual({ BCA: '849000.00', GoPay: '150000.00' });
  });

  it('dashboard cashflow ignores transfers except their admin fee', async () => {
    const { call, account, cat } = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay', '0.00');
    await call('POST', '/transactions', { type: 'income', amount: '300000', accountId: bca, categoryId: cat('Gaji & Freelance', 'income') });
    await call('POST', '/transactions', { type: 'transfer', amount: '200000', adminFee: '2500', accountId: bca, destinationAccountId: gopay });
    await call('POST', '/transactions', { type: 'expense', amount: '45000', accountId: gopay, categoryId: cat('Makan & Minum', 'expense') });
    // Last month: outside the current-month cashflow window.
    await call('POST', '/transactions', { type: 'income', amount: '999', accountId: bca, categoryId: cat('Lainnya', 'income'), transactedAt: new Date(Date.now() - 40 * 86_400_000).toISOString() });

    const { status, body } = await call('GET', '/dashboard/summary');
    expect(status).toBe(200);
    expect(body).toMatchObject({
      totalBalance: '1253499.00', // 1.000.000 + 300.000 + 999 - 45.000 - 2.500
      allocated: '0.00',
      freeBalance: '1253499.00',
      cashflow: { income: '300000.00', expense: '47500.00' },
    });
    expect(body.recentTransactions).toHaveLength(4);
    expect(body.recentTransactions[0].type).toBe('expense');
  });

  it('editing amount, type and account re-applies balances exactly', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '100000.00');
    const jago = await account('Jago', '50000.00');
    const { body } = await call('POST', '/transactions', { type: 'expense', amount: '30000', accountId: bca, categoryId: cat('Belanja', 'expense') });
    const txId = body.transaction.id;
    expect(await balances()).toEqual({ BCA: '70000.00', Jago: '50000.00' });

    expect((await call('PATCH', `/transactions/${txId}`, { amount: '10000.25' })).status).toBe(200);
    expect(await balances()).toEqual({ BCA: '89999.75', Jago: '50000.00' });

    await call('PATCH', `/transactions/${txId}`, { accountId: jago });
    expect(await balances()).toEqual({ BCA: '100000.00', Jago: '39999.75' });

    const toIncome = await call('PATCH', `/transactions/${txId}`, { type: 'income', categoryId: cat('Hadiah & Bonus', 'income') });
    expect(toIncome.status).toBe(200);
    expect(await balances()).toEqual({ BCA: '100000.00', Jago: '60000.25' });

    const toTransfer = await call('PATCH', `/transactions/${txId}`, { type: 'transfer', accountId: bca, destinationAccountId: jago, amount: '20000', adminFee: '500' });
    expect(toTransfer.status).toBe(200);
    expect(toTransfer.body.transaction.categoryId).toBe(cat('Biaya Admin', 'expense'));
    expect(await balances()).toEqual({ BCA: '79500.00', Jago: '70000.00' });

    const toExpense = await call('PATCH', `/transactions/${txId}`, { type: 'expense', categoryId: cat('Makan & Minum', 'expense') });
    expect(toExpense.body.transaction).toMatchObject({ destinationAccountId: null, adminFee: '0.00' });
    expect(await balances()).toEqual({ BCA: '80000.00', Jago: '50000.00' });
  });

  it('deleting restores balances, including a transfer with admin fee', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '100000.00');
    const ovo = await account('OVO', '10000.00');
    const e = await call('POST', '/transactions', { type: 'expense', amount: '15000', accountId: bca, categoryId: cat('Hiburan', 'expense') });
    const t = await call('POST', '/transactions', { type: 'transfer', amount: '40000', adminFee: '2500', accountId: bca, destinationAccountId: ovo });
    expect(await balances()).toEqual({ BCA: '42500.00', OVO: '50000.00' });

    expect((await call('DELETE', `/transactions/${t.body.transaction.id}`)).status).toBe(204);
    expect(await balances()).toEqual({ BCA: '85000.00', OVO: '10000.00' });
    expect((await call('DELETE', `/transactions/${e.body.transaction.id}`)).status).toBe(204);
    expect(await balances()).toEqual({ BCA: '100000.00', OVO: '10000.00' });
    expect((await call('DELETE', `/transactions/${e.body.transaction.id}`)).status).toBe(404);
  });

  it('rejects zero/negative amounts, same-account transfers and missing fields', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '100000.00');
    const makan = cat('Makan & Minum', 'expense');
    const post = (body: unknown) => call('POST', '/transactions', body);

    expect((await post({ type: 'expense', amount: 0, accountId: bca, categoryId: makan })).status).toBe(400);
    expect((await post({ type: 'expense', amount: '0.00', accountId: bca, categoryId: makan })).status).toBe(400);
    expect((await post({ type: 'expense', amount: -5000, accountId: bca, categoryId: makan })).status).toBe(400);
    expect((await post({ type: 'expense', amount: '1.005', accountId: bca, categoryId: makan })).status).toBe(400);
    // A missing category is no longer an error: the Auto-Category Engine fills it in (see auto-category.test.ts).
    expect((await post({ type: 'income', amount: 1000, accountId: bca, categoryId: makan })).body.error.code).toBe('INVALID_CATEGORY');
    expect((await post({ type: 'transfer', amount: 1000, accountId: bca })).status).toBe(400);
    const same = await post({ type: 'transfer', amount: 1000, accountId: bca, destinationAccountId: bca });
    expect(same.status).toBe(400);
    expect(same.body.error.code).toBe('SAME_ACCOUNT');
    expect((await post({ type: 'transfer', amount: 1000, adminFee: -1, accountId: bca, destinationAccountId: bca })).status).toBe(400);
    expect((await post({ type: 'expense', amount: 1000, accountId: bca, categoryId: makan, transactedAt: 'kemarin' })).status).toBe(400);
    expect(await balances()).toEqual({ BCA: '100000.00' }); // nothing was applied
  });

  it('rejects archived accounts for new transactions', async () => {
    const { call, account, cat } = await setup();
    const bca = await account('BCA', '100000.00');
    await call('PATCH', `/accounts/${bca}`, { isArchived: true });
    const res = await call('POST', '/transactions', { type: 'expense', amount: 1000, accountId: bca, categoryId: cat('Belanja', 'expense') });
    expect(res.status).toBe(400);
    expect(res.body.error.code).toBe('INVALID_ACCOUNT');
  });

  it("isolates users: other users' accounts, categories and transactions are off-limits", async () => {
    const a = await setup();
    const b = await setup();
    const aBca = await a.account('BCA', '100000.00');
    const bBca = await b.account('BCA', '100000.00');
    const aMakan = a.cat('Makan & Minum', 'expense');
    const bMakan = b.cat('Makan & Minum', 'expense');

    const foreignAccount = await a.call('POST', '/transactions', { type: 'expense', amount: 1000, accountId: bBca, categoryId: aMakan });
    expect(foreignAccount.status).toBe(400);
    expect(foreignAccount.body.error.code).toBe('INVALID_ACCOUNT');
    const foreignCategory = await a.call('POST', '/transactions', { type: 'expense', amount: 1000, accountId: aBca, categoryId: bMakan });
    expect(foreignCategory.body.error.code).toBe('INVALID_CATEGORY');
    const foreignDest = await a.call('POST', '/transactions', { type: 'transfer', amount: 1000, accountId: aBca, destinationAccountId: bBca });
    expect(foreignDest.body.error.code).toBe('INVALID_ACCOUNT');

    const mine = await a.call('POST', '/transactions', { type: 'expense', amount: 1000, accountId: aBca, categoryId: aMakan });
    const txId = mine.body.transaction.id;
    expect((await b.call('PATCH', `/transactions/${txId}`, { amount: 1 })).status).toBe(404);
    expect((await b.call('DELETE', `/transactions/${txId}`)).status).toBe(404);
    expect((await b.call('GET', '/transactions')).body.transactions).toEqual([]);
    // Moving my transaction onto someone else's account is rejected too.
    expect((await a.call('PATCH', `/transactions/${txId}`, { accountId: bBca })).body.error.code).toBe('INVALID_ACCOUNT');

    expect(await a.balances()).toEqual({ BCA: '99000.00' });
    expect(await b.balances()).toEqual({ BCA: '100000.00' });
  });

  it('keeps balances consistent under concurrent writes to the same account', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '0.00');
    const gaji = cat('Gaji & Freelance', 'income');
    const results = await Promise.all(
      Array.from({ length: 10 }, () => call('POST', '/transactions', { type: 'income', amount: '1000.10', accountId: bca, categoryId: gaji })),
    );
    expect(results.every((r) => r.status === 201)).toBe(true);
    expect(await balances()).toEqual({ BCA: '10001.00' });
  });

  it('lists newest first with a limit and requires auth', async () => {
    const { call, account, cat } = await setup();
    const bca = await account('BCA', '0.00');
    const gaji = cat('Gaji & Freelance', 'income');
    for (const day of [3, 1, 2]) {
      await call('POST', '/transactions', { type: 'income', amount: day * 1000, accountId: bca, categoryId: gaji, transactedAt: `2026-11-0${day}T10:00:00+07:00` });
    }
    const list = (await call('GET', '/transactions?limit=2')).body.transactions;
    expect(list.map((t: { amount: string }) => t.amount)).toEqual(['3000.00', '2000.00']);
    expect((await api('GET', '/transactions')).status).toBe(401);
    expect((await api('GET', '/dashboard/summary')).status).toBe(401);
  });
});
