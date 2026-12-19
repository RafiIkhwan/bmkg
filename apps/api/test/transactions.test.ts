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

describe('pocket-sourced expenses (v1.0.1)', () => {
  async function pocketSetup() {
    const s = await setup();
    const bca = await s.account('BCA', '2000000.00');
    const gopay = await s.account('GoPay', '1000000.00');
    const created = await s.call('POST', '/pockets', {
      name: 'Dana Makan', kind: 'pocket',
      allocations: [{ accountId: bca, amount: '300000' }, { accountId: gopay, amount: '100000' }],
    });
    const pocketId = created.body.pocket.id as number;
    const pocketState = async () =>
      (await s.call('GET', '/pockets')).body.pockets.find((p: { id: number }) => p.id === pocketId);
    const history = async () => (await s.call('GET', `/pockets/${pocketId}/allocations`)).body.allocations;
    return { ...s, bca, gopay, pocketId, pocketState, history };
  }

  it('spec example: partial deduction, edit down returns then re-deducts, move to empty account refused', async () => {
    const { call, cat, bca, gopay, pocketId, pocketState, history, balances } = await pocketSetup();
    const created = await call('POST', '/transactions', {
      type: 'expense', amount: '400000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'),
      pocketId, note: 'Belanja bulanan',
    });
    expect(created.status).toBe(201);
    expect(created.body.transaction).toMatchObject({ pocketId, pocketDeductionAmount: '300000.00', amount: '400000.00' });
    expect(await balances()).toEqual({ BCA: '1600000.00', GoPay: '1000000.00' });
    let state = await pocketState();
    expect(state.allocatedAmount).toBe('100000.00');
    expect(state.accounts).toEqual([{ accountId: gopay, accountName: 'GoPay', allocatedAmount: '100000.00' }]);
    expect((await history())[0]).toMatchObject({ direction: 'withdraw', amount: '300000.00', note: 'Transaksi keluar: Belanja bulanan' });

    const txId = created.body.transaction.id;
    const edited = await call('PATCH', `/transactions/${txId}`, { amount: '250000' });
    expect(edited.status).toBe(200);
    expect(edited.body.transaction.pocketDeductionAmount).toBe('250000.00');
    state = await pocketState();
    expect(state.allocatedAmount).toBe('150000.00');
    expect(state.accounts).toEqual([
      { accountId: gopay, accountName: 'GoPay', allocatedAmount: '100000.00' },
      { accountId: bca, accountName: 'BCA', allocatedAmount: '50000.00' },
    ]);
    const entries = (await history()).slice(0, 2);
    expect(entries.map((a: { direction: string; amount: string }) => [a.direction, a.amount])).toEqual([
      ['withdraw', '250000.00'], ['allocate', '300000.00'],
    ]);

    // GoPay holds the pocket too, so moving there works; a third account without it does not.
    const moved = await call('PATCH', `/transactions/${txId}`, { accountId: gopay });
    expect(moved.status).toBe(200);
    expect(moved.body.transaction.pocketDeductionAmount).toBe('100000.00');
    const cash = await call('POST', '/accounts', { name: 'Tunai', type: 'cash', initialBalance: '500000' });
    const refused = await call('PATCH', `/transactions/${txId}`, { accountId: cash.body.account.id });
    expect(refused.status).toBe(400);
    expect(refused.body.error).toMatchObject({
      code: 'INVALID_POCKET', field: 'pocketId',
      message: 'Kantong ini tidak menyimpan saldo di dompet terpilih. Pilih dompet sumber kantong itu atau pakai saldo bebas.',
    });
    const after = await call('GET', `/transactions/${txId}`);
    expect(after.body.transaction.accountId).toBe(gopay);
  });

  it('create validation: type, goal, inactive, empty row, foreign pocket, insufficient balance', async () => {
    const { call, cat, bca, gopay, pocketId, pocketState } = await pocketSetup();
    const other = await setup();
    const income = await call('POST', '/transactions', { type: 'income', amount: '1000', accountId: bca, pocketId });
    expect(income.body.error).toMatchObject({ code: 'VALIDATION', field: 'pocketId', message: 'Sumber alokasi kantong hanya untuk transaksi keluar.' });

    const goal = (await call('POST', '/pockets', { name: 'Goal', kind: 'goal', targetAmount: '100000', allocations: [{ accountId: bca, amount: '50000' }] })).body.pocket.id;
    const goalTx = await call('POST', '/transactions', { type: 'expense', amount: '1000', accountId: bca, pocketId: goal });
    expect(goalTx.body.error).toMatchObject({ code: 'INVALID_POCKET', message: 'Goal tidak bisa dipakai langsung untuk transaksi keluar. Cairkan Goal atau pakai Kantong aktif.' });

    const foreignTx = await other.call('POST', '/transactions', {
      type: 'expense', amount: '1000', accountId: await other.account('BCA', '100000.00'), pocketId,
    });
    expect(foreignTx.body.error).toMatchObject({ code: 'INVALID_POCKET', message: 'Kantong tidak ditemukan.' });

    const cash = await call('POST', '/accounts', { name: 'Tunai', type: 'cash', initialBalance: '500000' });
    const emptyRow = await call('POST', '/transactions', { type: 'expense', amount: '1000', accountId: cash.body.account.id, pocketId });
    expect(emptyRow.body.error.code).toBe('INVALID_POCKET');

    const tooBig = await call('POST', '/transactions', {
      type: 'expense', amount: '9999999', accountId: gopay, categoryId: cat('Belanja', 'expense'), pocketId,
    });
    expect(tooBig.body.error.code).toBe('INSUFFICIENT_BALANCE');
    expect((await pocketState()).allocatedAmount).toBe('400000.00');

    await call('PATCH', `/pockets/${pocketId}`, { status: 'completed' });
    const inactive = await call('POST', '/transactions', { type: 'expense', amount: '1000', accountId: bca, pocketId });
    expect(inactive.body.error).toMatchObject({ code: 'POCKET_INACTIVE', message: 'Kantong ini tidak aktif. Pilih kantong aktif lain atau pakai saldo bebas.' });
  });

  it('edit: detach, switch pocket, type change away from expense, note-only after archive', async () => {
    const { call, cat, bca, pocketId, pocketState } = await pocketSetup();
    const created = await call('POST', '/transactions', {
      type: 'expense', amount: '200000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), pocketId, note: 'Awal',
    });
    const txId = created.body.transaction.id;
    expect((await pocketState()).allocatedAmount).toBe('200000.00');

    const detached = await call('PATCH', `/transactions/${txId}`, { pocketId: null });
    expect(detached.body.transaction).toMatchObject({ pocketId: null, pocketDeductionAmount: '0.00' });
    expect((await pocketState()).allocatedAmount).toBe('400000.00');

    const reattached = await call('PATCH', `/transactions/${txId}`, { pocketId });
    expect(reattached.body.transaction.pocketDeductionAmount).toBe('200000.00');
    expect((await pocketState()).allocatedAmount).toBe('200000.00');

    const typeAway = await call('PATCH', `/transactions/${txId}`, { type: 'income', categoryId: cat('Uang Saku', 'income') });
    expect(typeAway.body.transaction).toMatchObject({ type: 'income', pocketId: null, pocketDeductionAmount: '0.00' });
    expect((await pocketState()).allocatedAmount).toBe('400000.00');

    const explicitBad = await call('PATCH', `/transactions/${txId}`, { pocketId });
    expect(explicitBad.body.error).toMatchObject({ code: 'VALIDATION', field: 'pocketId' });

    // Back to expense with the pocket, archive the pocket, then note-only edit still works.
    await call('PATCH', `/transactions/${txId}`, { type: 'expense', categoryId: cat('Makan & Minum', 'expense'), pocketId });
    expect((await pocketState()).allocatedAmount).toBe('200000.00');
    await call('PATCH', `/pockets/${pocketId}`, { status: 'archived' });
    expect((await pocketState()).allocatedAmount).toBe('0.00');
    const noteOnly = await call('PATCH', `/transactions/${txId}`, { note: 'Catatan baru' });
    expect(noteOnly.status).toBe(200);
    expect(noteOnly.body.transaction.pocketDeductionAmount).toBe('200000.00');
    const amountEdit = await call('PATCH', `/transactions/${txId}`, { amount: '150000' });
    expect(amountEdit.body.error.code).toBe('POCKET_INACTIVE');
    const detachedEdit = await call('PATCH', `/transactions/${txId}`, { amount: '150000', pocketId: null });
    expect(detachedEdit.status).toBe(200);
    expect(detachedEdit.body.transaction).toMatchObject({ amount: '150000.00', pocketId: null, pocketDeductionAmount: '0.00' });
    expect((await pocketState()).allocatedAmount).toBe('0.00');
  });

  it('delete returns the deduction; delete after archive does not revive the pocket', async () => {
    const { call, cat, bca, pocketId, pocketState, history, balances } = await pocketSetup();
    const first = await call('POST', '/transactions', {
      type: 'expense', amount: '120000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), pocketId, note: 'Kopi',
    });
    expect((await pocketState()).allocatedAmount).toBe('280000.00');
    expect((await call('DELETE', `/transactions/${first.body.transaction.id}`)).status).toBe(204);
    expect((await pocketState()).allocatedAmount).toBe('400000.00');
    expect((await history())[0]).toMatchObject({ direction: 'allocate', amount: '120000.00', note: 'Transaksi keluar dihapus: Kopi' });
    expect((await call('DELETE', `/transactions/${first.body.transaction.id}`)).status).toBe(404);

    const second = await call('POST', '/transactions', {
      type: 'expense', amount: '100000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), pocketId, note: 'Teh',
    });
    await call('PATCH', `/pockets/${pocketId}`, { status: 'archived' });
    const balanceBefore = (await balances()).BCA;
    expect((await call('DELETE', `/transactions/${second.body.transaction.id}`)).status).toBe(204);
    expect((await pocketState())).toMatchObject({ status: 'archived', allocatedAmount: '0.00' });
    expect(Number((await balances()).BCA)).toBe(Number(balanceBefore) + 100000);
  });

  it('cash-out transaction edits as plain history; adjustment rejects pockets; filter works', async () => {
    const { call, cat, bca, pocketId } = await pocketSetup();
    const goal = (await call('POST', '/pockets', { name: 'Sepatu', kind: 'goal', targetAmount: '300000', allocations: [{ accountId: bca, amount: '300000' }] })).body.pocket.id;
    const out = await call('POST', `/pockets/${goal}/cash-out`, {});
    const cashTxId = out.body.createdTransactionIds[0];
    const edited = await call('PATCH', `/transactions/${cashTxId}`, { amount: '250000' });
    expect(edited.status).toBe(200);
    expect(edited.body.transaction).toMatchObject({ amount: '250000.00', pocketId: goal, pocketDeductionAmount: '300000.00' });
    const detached = await call('PATCH', `/transactions/${cashTxId}`, { pocketId: null });
    expect(detached.body.transaction).toMatchObject({ pocketId: null, pocketDeductionAmount: '0.00' });

    await call('PATCH', `/accounts/${bca}/balance`, { balance: '1500000.00' });
    const adjustments = (await call('GET', '/transactions?limit=100')).body.transactions
      .filter((t: { source: string }) => t.source === 'adjustment');
    expect(adjustments).toHaveLength(1);
    expect(adjustments[0]).toMatchObject({ pocketId: null, pocketDeductionAmount: '0.00' });
    const badAdjust = await call('PATCH', `/transactions/${adjustments[0].id}`, { pocketId });
    expect(badAdjust.body.error).toMatchObject({ code: 'VALIDATION', field: 'pocketId', message: 'Transaksi penyesuaian saldo tidak bisa memakai kantong.' });

    const plain = await call('POST', '/transactions', { type: 'expense', amount: '50000', accountId: bca, categoryId: cat('Belanja', 'expense') });
    expect(plain.body.transaction).toMatchObject({ pocketId: null, pocketDeductionAmount: '0.00' });
    expect((await call('GET', `/transactions?pocketId=${pocketId}`)).body.transactions).toEqual([]);
    expect((await call('GET', '/transactions?pocketId=999999999')).body.transactions).toEqual([]);
  });

  it('returning a deduction at the DECIMAL(15,2) ceiling is 400 OUT_OF_RANGE, never 500', async () => {
    const { call, account, cat, balances } = await setup();
    const MAX = '9999999999999.99';
    const bca = await account('BCA', MAX);
    const createdPocket = await call('POST', '/pockets', {
      name: 'Plafon', kind: 'pocket', allocations: [{ accountId: bca, amount: MAX }],
    });
    const pocketId = createdPocket.body.pocket.id as number;
    const state = async () =>
      (await call('GET', '/pockets')).body.pockets.find((p: { id: number }) => p.id === pocketId);
    const expense = await call('POST', '/transactions', {
      type: 'expense', amount: '100', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), pocketId,
    });
    expect(expense.body.transaction.pocketDeductionAmount).toBe('100.00');
    // Refill both the balance and the allocation to the ceiling, so returning the
    // stored deduction would overflow pocket_accounts, pockets and accounts alike.
    await call('POST', '/transactions', { type: 'income', amount: '100', accountId: bca, categoryId: cat('Uang Saku', 'income') });
    const refill = await call('POST', `/pockets/${pocketId}/allocations`, { direction: 'allocate', accountId: bca, amount: '100' });
    expect(refill.status).toBe(201);
    expect((await state()).allocatedAmount).toBe(MAX);
    const historyBefore = (await call('GET', `/pockets/${pocketId}/allocations`)).body.allocations;

    const deleted = await call('DELETE', `/transactions/${expense.body.transaction.id}`);
    expect(deleted.status).toBe(400);
    expect(deleted.body.error.code).toBe('OUT_OF_RANGE');

    const detached = await call('PATCH', `/transactions/${expense.body.transaction.id}`, { pocketId: null });
    expect(detached.status).toBe(400);
    expect(detached.body.error.code).toBe('OUT_OF_RANGE');

    // Nothing moved: allocation, balance, history and the transaction itself are intact.
    expect((await state()).allocatedAmount).toBe(MAX);
    expect(await balances()).toEqual({ BCA: MAX });
    expect((await call('GET', `/pockets/${pocketId}/allocations`)).body.allocations).toHaveLength(historyBefore.length);
    expect((await call('GET', `/transactions/${expense.body.transaction.id}`)).body.transaction.amount).toBe('100.00');

    // An edit whose intermediate return overflows but whose final allocation fits succeeds:
    // return 100 (ceiling + 100 in memory only), then deduct 200.
    const edited = await call('PATCH', `/transactions/${expense.body.transaction.id}`, { amount: '200' });
    expect(edited.status).toBe(200);
    expect(edited.body.transaction.pocketDeductionAmount).toBe('200.00');
    expect((await state()).allocatedAmount).toBe('9999999999899.99');
    expect(await balances()).toEqual({ BCA: '9999999999899.99' });
  });

  it('A3 sweep: giant cursor is 400 VALIDATION field cursor, never 500; valid future cursor and round-trip work', async () => {
    const { call, account, cat } = await setup();
    const bca = await account('BCA', '1000000');
    // Both sides of the MySQL DATETIME ceiling: 9999-12-31T23:59:59.999Z is
    // 253402300799999 ms; +1 ms is year 10000 and must be rejected, as must the
    // JS Date maximum and anything beyond it. Id 0 names no real row.
    for (const cursor of [
      'abc',
      '99999999999999999999_1',
      '1_99999999999999999999',
      '253402300800000_1',
      '253402300800001_2147483647',
      '8640000000000000_1',
      '8640000000000001_1',
      '1_0',
      '253402300799999_0',
      '1_2147483648',
      '253402300799999_2147483648',
    ]) {
      const res = await call('GET', `/transactions?cursor=${cursor}`);
      expect(res.status, cursor).toBe(400);
      expect(res.body.error).toMatchObject({ code: 'VALIDATION', message: 'Cursor tidak valid.', field: 'cursor' });
    }
    const future = await call('GET', '/transactions?cursor=4102444800000_2147483647');
    expect(future.status).toBe(200);
    expect(future.body.transactions).toEqual([]);
    const ceiling = await call('GET', '/transactions?cursor=253402300799999_2147483647');
    expect(ceiling.status).toBe(200);
    expect(ceiling.body.transactions).toEqual([]);
    const leadingZeros = await call('GET', '/transactions?cursor=0004102444800000_0002147483647');
    expect(leadingZeros.status).toBe(200);
    expect(leadingZeros.body.transactions).toEqual([]);
    const epoch = await call('GET', '/transactions?cursor=0_1');
    expect(epoch.status).toBe(200);
    expect(epoch.body.transactions).toEqual([]);

    await call('POST', '/transactions', { type: 'expense', amount: '1000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), note: 'Satu' });
    await call('POST', '/transactions', { type: 'expense', amount: '2000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), note: 'Dua' });
    const first = await call('GET', '/transactions?limit=1');
    expect(first.status).toBe(200);
    expect(first.body.nextCursor).toMatch(/^\d+_\d+$/);
    const second = await call('GET', `/transactions?limit=1&cursor=${first.body.nextCursor}`);
    expect(second.status).toBe(200);
    expect(second.body.transactions).toHaveLength(1);
    expect(second.body.transactions[0].id).not.toBe(first.body.transactions[0].id);
  });
});
