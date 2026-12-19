import { describe, expect, it } from 'vitest';
import { api, registerUser } from './helpers.ts';

const DAY = 86_400_000;
const daysAgo = (n: number) => new Date(Date.now() - n * DAY).toISOString();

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
  const pocket = async (body: Record<string, unknown>) => (await call('POST', '/pockets', body)).body.pocket.id as number;
  const move = (id: number, direction: string, amount: unknown) => call('POST', `/pockets/${id}/allocations`, { direction, amount });
  const summary = async () => (await call('GET', '/pockets')).body.summary;
  return { u, call, account, cat, balances, pocket, move, summary };
}

describe('pockets & goals (FR-004)', () => {
  it('allocating and withdrawing is virtual: Saldo Bebas moves, account balances never do', async () => {
    const { call, account, balances, pocket, move, summary } = await setup();
    await account('BCA', '3000000.00');
    await account('GoPay', '1850000.00');
    const laptop = await pocket({ name: 'Laptop Baru', kind: 'goal', targetAmount: '8000000', targetDate: '2027-08-31' });
    const makan = await pocket({ name: 'Uang Makan Bulanan', kind: 'pocket' });

    expect((await move(laptop, 'allocate', '1200000')).status).toBe(201);
    const m = await move(makan, 'allocate', 800000);
    expect(m).toMatchObject({ status: 201, body: { allocatedAmount: '800000.00' } });
    expect(await summary()).toMatchObject({ totalBalance: '4850000.00', allocated: '2000000.00', freeBalance: '2850000.00' });
    expect(await balances()).toEqual({ BCA: '3000000.00', GoPay: '1850000.00' });

    expect((await move(makan, 'withdraw', '300000.50')).body.allocatedAmount).toBe('499999.50');
    expect(await summary()).toMatchObject({ allocated: '1699999.50', freeBalance: '3150000.50' });
    expect(await balances()).toEqual({ BCA: '3000000.00', GoPay: '1850000.00' });

    const history = (await call('GET', `/pockets/${makan}/allocations`)).body.allocations;
    expect(history.map((a: { direction: string; amount: string }) => [a.direction, a.amount])).toEqual([
      ['withdraw', '300000.50'],
      ['allocate', '800000.00'],
    ]);

    // Dashboard shows the real split too.
    const dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash).toMatchObject({ totalBalance: '4850000.00', allocated: '1699999.50', freeBalance: '3150000.50' });
  });

  it('rejects allocating more than Saldo Bebas and withdrawing more than the pocket holds', async () => {
    const { account, pocket, move, summary } = await setup();
    await account('BCA', '1000000.00');
    const a = await pocket({ name: 'Dana Darurat', kind: 'pocket' });
    const b = await pocket({ name: 'Sepatu', kind: 'goal', targetAmount: 600000 });

    expect((await move(a, 'allocate', '700000')).status).toBe(201);
    const over = await move(b, 'allocate', '300000.01'); // only 300.000 is free
    expect(over.status).toBe(400);
    expect(over.body.error.code).toBe('EXCEEDS_FREE_BALANCE');
    expect((await move(b, 'allocate', '300000')).status).toBe(201);

    const tooMuch = await move(a, 'withdraw', '700000.01');
    expect(tooMuch.body.error.code).toBe('EXCEEDS_POCKET');
    expect((await move(a, 'allocate', 0)).status).toBe(400);
    expect((await move(a, 'allocate', -5)).status).toBe(400);
    expect((await move(a, 'pindah', 5)).status).toBe(400);
    expect(await summary()).toMatchObject({ allocated: '1000000.00', freeBalance: '0.00' });
  });

  it('emergency spending can push allocations past real balances (Alokasi Defisit)', async () => {
    const { call, account, cat, pocket, move, summary } = await setup();
    const bca = await account('BCA', '1000000.00');
    const p = await pocket({ name: 'Liburan', kind: 'pocket' });
    await move(p, 'allocate', '900000');
    // Spending is still allowed past free balance (the client only warns).
    const spent = await call('POST', '/transactions', { type: 'expense', amount: '250000', accountId: bca, categoryId: cat('Kesehatan', 'expense') });
    expect(spent.status).toBe(201);

    expect(await summary()).toMatchObject({ totalBalance: '750000.00', allocated: '900000.00', freeBalance: '-150000.00' });
    expect((await call('GET', '/dashboard/summary')).body.freeBalance).toBe('-150000.00');
    // No new allocations while in deficit; withdrawing to fix it works.
    expect((await move(p, 'allocate', '1')).body.error.code).toBe('EXCEEDS_FREE_BALANCE');
    expect((await move(p, 'withdraw', '150000')).status).toBe(201);
    expect(await summary()).toMatchObject({ freeBalance: '0.00' });
  });

  it('keeps a single priority goal and shows it on the dashboard', async () => {
    const { call, account, pocket, move } = await setup();
    await account('BCA', '5000000.00');
    const laptop = await pocket({ name: 'Laptop', kind: 'goal', targetAmount: '8000000', isPriority: true });
    const bali = await pocket({ name: 'Bali', kind: 'goal', targetAmount: '5000000', isPriority: true });
    // A plain pocket can never be the priority.
    const plain = await call('POST', '/pockets', { name: 'Makan', kind: 'pocket', isPriority: true, targetAmount: '1000' });
    expect(plain.body.pocket).toMatchObject({ isPriority: false, targetAmount: null });
    await move(laptop, 'allocate', '1200000');

    let list = (await call('GET', '/pockets')).body.pockets;
    expect(list.filter((p: { isPriority: boolean }) => p.isPriority).map((p: { id: number }) => p.id)).toEqual([bali]);
    expect(list[0].id).toBe(bali); // priority first

    await call('PATCH', `/pockets/${laptop}`, { isPriority: true });
    list = (await call('GET', '/pockets')).body.pockets;
    expect(list.filter((p: { isPriority: boolean }) => p.isPriority).map((p: { id: number }) => p.id)).toEqual([laptop]);
    const dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash.priorityGoal).toMatchObject({ id: laptop, name: 'Laptop', allocatedAmount: '1200000.00', targetAmount: '8000000.00' });

    // Finishing the priority goal falls back to the earliest active goal (Bali).
    await call('PATCH', `/pockets/${laptop}`, { status: 'completed' });
    expect((await call('GET', '/dashboard/summary')).body.priorityGoal).toMatchObject({ id: bali, isPriority: false });
  });

  it('validates pocket fields', async () => {
    const { call } = await setup();
    expect((await call('POST', '/pockets', { name: 'Laptop', kind: 'goal' })).body.error.code).toBe('VALIDATION');
    expect((await call('POST', '/pockets', { name: '  ', kind: 'pocket' })).status).toBe(400);
    expect((await call('POST', '/pockets', { name: 'X', kind: 'goal', targetAmount: 0 })).status).toBe(400);
    expect((await call('POST', '/pockets', { name: 'X', kind: 'goal', targetAmount: 1000, targetDate: '31-08-2027' })).status).toBe(400);
    expect((await call('POST', '/pockets', { name: 'X', kind: 'tabungan' })).status).toBe(400);
  });

  it('estimate: no monthlyTarget and no targetDate means no estimate; surplus is only a reference', async () => {
    const { call, account, pocket } = await setup();
    await account('BCA', '1000000.00');
    const goal = await pocket({ name: 'Laptop', kind: 'goal', targetAmount: '8000000' });

    let res = (await call('GET', '/pockets')).body;
    expect(res.summary).toMatchObject({ monthlySurplus: null, surplusSource: null, monthlySavingTarget: null });
    expect(res.pockets[0].estimate).toBeNull();
    expect(res.pockets[0]).toMatchObject({ monthlyTarget: null, lockedAt: null, accounts: [] });

    const saved = await call('PATCH', '/auth/me', { monthlySavingTarget: 1000000 });
    expect(saved).toMatchObject({ status: 200, body: { monthlySavingTarget: '1000000.00' } });
    expect((await call('PATCH', '/auth/me', { monthlySavingTarget: -1 })).status).toBe(400);

    // The saving target feeds monthlySurplus but never becomes the goal estimate.
    res = (await call('GET', '/pockets')).body;
    expect(res.summary).toMatchObject({ monthlySurplus: '1000000.00', surplusSource: 'target' });
    expect(res.pockets.find((p: { id: number }) => p.id === goal).estimate).toBeNull();

    // Setting monthlyTarget computes and locks targetDate on the backend.
    const patched = await call('PATCH', `/pockets/${goal}`, { monthlyTarget: '1000000', targetDate: '2030-01-01' });
    expect(patched.body.pocket.monthlyTarget).toBe('1000000.00');
    expect(patched.body.pocket.targetDate).not.toBe('2030-01-01');
    expect(patched.body.pocket.estimate).toMatchObject({ status: 'estimated', basis: 'monthlyTarget', months: 8, exceedsSurplus: false });
  });

  it('estimate: history surplus stays a reference and only flags exceedsSurplus', async () => {
    const { call, account, cat, pocket } = await setup();
    const bca = await account('BCA', '0.00');
    const gopay = await account('GoPay', '0.00');
    await call('PATCH', '/auth/me', { monthlySavingTarget: 1 }); // ignored once history is long enough
    await call('POST', '/transactions', { type: 'income', amount: '3000000', accountId: bca, categoryId: cat('Gaji & Freelance', 'income'), transactedAt: daysAgo(60) });
    await call('POST', '/transactions', { type: 'expense', amount: '600000', accountId: bca, categoryId: cat('Belanja', 'expense'), transactedAt: daysAgo(20) });
    await call('POST', '/transactions', { type: 'transfer', amount: '1000000', adminFee: '0', accountId: bca, destinationAccountId: gopay, transactedAt: daysAgo(5) });
    const goal = await pocket({ name: 'Motor', kind: 'goal', targetAmount: '6500000', monthlyTarget: '2000000' });

    const res = (await call('GET', '/pockets')).body;
    expect(res.summary.surplusSource).toBe('history');
    // (3.000.000 - 600.000) over ~60 days = ~1.200.000 per 30 days
    const surplus = Number(res.summary.monthlySurplus);
    expect(surplus).toBeGreaterThan(1_199_000);
    expect(surplus).toBeLessThan(1_201_000); // datetime rounding can shift the window by a second
    // Estimate comes from monthlyTarget (ceil 6.5jt / 2jt = 4), warning because it beats surplus.
    expect(res.pockets.find((p: { id: number }) => p.id === goal).estimate).toMatchObject({
      status: 'estimated', basis: 'monthlyTarget', months: 4, exceedsSurplus: true,
    });
    const dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash.surplusSource).toBe('history');
    const sen = (v: string) => Math.round(Number(v) * 100);
    expect(Math.abs(sen(dash.monthlySurplus) - sen(res.summary.monthlySurplus))).toBeLessThanOrEqual(1);
  });

  it('estimate: manual targetDate gives months-left and the monthly need, surplus aside', async () => {
    const { call, account, cat, pocket } = await setup();
    const bca = await account('BCA', '5000000.00');
    await call('POST', '/transactions', { type: 'income', amount: '500000', accountId: bca, categoryId: cat('Uang Saku', 'income'), transactedAt: daysAgo(45) });
    await call('POST', '/transactions', { type: 'expense', amount: '900000', accountId: bca, categoryId: cat('Hiburan', 'expense'), transactedAt: daysAgo(2) });
    const target = new Date(Date.now() + 200 * DAY).toISOString().slice(0, 10);
    const goal = await pocket({ name: 'Bali', kind: 'goal', targetAmount: '5000000', targetDate: target });

    const res = (await call('GET', '/pockets')).body;
    expect(Number(res.summary.monthlySurplus)).toBeLessThan(0);
    const est = res.pockets.find((p: { id: number }) => p.id === goal).estimate;
    expect(est).toMatchObject({ status: 'estimated', basis: 'targetDate', exceedsSurplus: true });
    expect(est.months).toBeGreaterThanOrEqual(6);
    expect(Number(est.requiredMonthly)).toBeGreaterThan(0);
  });

  it('archiving auto-withdraws; Cairkan creates expense transactions and locks the goal', async () => {
    const { call, account, pocket, move, summary, balances } = await setup();
    const bca = await account('BCA', '1000000.00');
    const sepatu = await pocket({ name: 'Sepatu Lari', kind: 'goal', targetAmount: '600000', targetDate: '2027-06-30', isPriority: true });
    await move(sepatu, 'allocate', '600000');
    expect((await call('GET', '/pockets')).body.pockets[0].estimate.status).toBe('reached');

    // Archiving a filled pocket returns the money to free balance and stays listed.
    const archive = await call('PATCH', `/pockets/${sepatu}`, { status: 'archived' });
    expect(archive.status).toBe(200);
    expect(archive.body.pocket).toMatchObject({ status: 'archived', allocatedAmount: '0.00', accounts: [] });
    expect(await summary()).toMatchObject({ allocated: '0.00', freeBalance: '1000000.00' });
    expect((await call('GET', '/pockets')).body.pockets.map((p: { status: string }) => p.status)).toEqual(['archived']);
    expect((await call('GET', `/pockets/${sepatu}/allocations`)).body.allocations[0]).toMatchObject({
      direction: 'withdraw', amount: '600000.00', note: 'Dikembalikan saat diarsipkan',
    });
    expect((await move(sepatu, 'withdraw', '1')).status).toBe(404);

    // Restore, refill, then cash out: a real expense transaction and a permanent lock.
    await call('PATCH', `/pockets/${sepatu}`, { status: 'active' });
    await move(sepatu, 'allocate', '600000');
    const out = await call('POST', `/pockets/${sepatu}/cash-out`);
    expect(out.status).toBe(200);
    expect(out.body.pocket).toMatchObject({ status: 'completed', allocatedAmount: '0.00', isPriority: false, estimate: null, accounts: [] });
    expect(out.body.pocket.lockedAt).not.toBeNull();
    expect(out.body.createdTransactionIds).toHaveLength(1);
    expect(await balances()).toEqual({ BCA: '400000.00' });
    expect(await summary()).toMatchObject({ allocated: '0.00', totalBalance: '400000.00', freeBalance: '400000.00' });
    const txs = (await call('GET', `/transactions?pocketId=${sepatu}`)).body.transactions;
    expect(txs).toHaveLength(1);
    expect(txs[0]).toMatchObject({ type: 'expense', amount: '600000.00', accountId: bca, pocketId: sepatu, pocketDeductionAmount: '600000.00', note: 'Pencairan Goal: Sepatu Lari' });
    expect((await call('GET', `/pockets/${sepatu}/allocations`)).body.allocations[0]).toMatchObject({
      direction: 'withdraw', amount: '600000.00', note: 'Dicairkan ke transaksi keluar',
    });
    // Locked forever: no refill, no edit, no second cash-out, no archive.
    expect((await move(sepatu, 'allocate', '1')).body.error.code).toBe('GOAL_LOCKED');
    expect((await call('PATCH', `/pockets/${sepatu}`, { name: 'Baru' })).body.error.code).toBe('GOAL_LOCKED');
    expect((await call('POST', `/pockets/${sepatu}/cash-out`)).body.error.code).toBe('GOAL_LOCKED');
    expect((await call('PATCH', `/pockets/${sepatu}`, { status: 'archived' })).body.error.code).toBe('GOAL_LOCKED');
    expect((await call('GET', '/pockets')).body.pockets).toHaveLength(1);
  });

  it('serialises concurrent allocations so Saldo Bebas is never overspent', async () => {
    const { account, pocket, move, summary } = await setup();
    await account('BCA', '1000000.00');
    const ids = await Promise.all([1, 2, 3, 4].map((i) => pocket({ name: `P${i}`, kind: 'pocket' })));
    const results = await Promise.all(ids.flatMap((id) => [move(id, 'allocate', '200000'), move(id, 'allocate', '200000')]));
    expect(results.filter((r) => r.status === 201)).toHaveLength(5);
    expect(results.filter((r) => r.status === 400)).toHaveLength(3);
    expect(await summary()).toMatchObject({ allocated: '1000000.00', freeBalance: '0.00' });
  });

  it("isolates users: other users' pockets are invisible and untouchable", async () => {
    const a = await setup();
    const b = await setup();
    await a.account('BCA', '1000000.00');
    await b.account('BCA', '1000000.00');
    const mine = await a.pocket({ name: 'Rahasia', kind: 'pocket' });
    await a.move(mine, 'allocate', '400000');

    expect((await b.call('GET', '/pockets')).body.pockets).toEqual([]);
    expect((await b.move(mine, 'withdraw', '1')).status).toBe(404);
    expect((await b.move(mine, 'allocate', '1')).status).toBe(404);
    expect((await b.call('PATCH', `/pockets/${mine}`, { name: 'Diambil' })).status).toBe(404);
    expect((await b.call('POST', `/pockets/${mine}/cash-out`)).status).toBe(404);
    expect((await b.call('GET', `/pockets/${mine}/allocations`)).status).toBe(404);
    expect(await b.summary()).toMatchObject({ allocated: '0.00', freeBalance: '1000000.00' });
    expect(await a.summary()).toMatchObject({ allocated: '400000.00', freeBalance: '600000.00' });
    expect((await api('GET', '/pockets')).status).toBe(401);
  });
});

describe('multi-wallet pockets & goals (v1.0.1)', () => {
  it('create with explicit multi-account allocation; account shape and totals follow', async () => {
    const { call, account } = await setup();
    const bca = await account('BCA', '3000000.00');
    const gopay = await account('GoPay', '1000000.00');
    const created = await call('POST', '/pockets', {
      name: 'Dana Makan & Kos', kind: 'pocket',
      allocations: [{ accountId: bca, amount: '1000000' }, { accountId: gopay, amount: '250000' }],
    });
    expect(created.status).toBe(201);
    expect(created.body.pocket).toMatchObject({
      allocatedAmount: '1250000.00', monthlyTarget: null, lockedAt: null,
      accounts: [
        { accountId: bca, accountName: 'BCA', allocatedAmount: '1000000.00' },
        { accountId: gopay, accountName: 'GoPay', allocatedAmount: '250000.00' },
      ],
    });
    const list = (await call('GET', '/accounts')).body;
    expect(list).toMatchObject({ totalBalance: '4000000.00', totalAllocated: '1250000.00', totalUnallocated: '2750000.00' });
    expect(list.accounts.find((a: { id: number }) => a.id === bca)).toMatchObject({
      allocatedAmount: '1000000.00', unallocatedAmount: '2000000.00',
      pockets: [{ id: created.body.pocket.id, name: 'Dana Makan & Kos', kind: 'pocket', allocatedAmount: '1000000.00' }],
    });
    const history = (await call('GET', `/pockets/${created.body.pocket.id}/allocations`)).body.allocations;
    expect(history).toHaveLength(1);
    expect(history[0]).toMatchObject({ direction: 'allocate', amount: '1250000.00', note: null });
  });

  it('distribution fills in the order sent, skipping empty free balances', async () => {
    const { call, account } = await setup();
    const a = await account('A', '100000.00');
    const b = await account('B', '500000.00');
    const c = await account('C', '0.00');
    const created = await call('POST', '/pockets', {
      name: 'Liburan', kind: 'goal', targetAmount: '2000000',
      allocation: { amount: '400000', accountIds: [c, a, b] },
    });
    expect(created.status).toBe(201);
    expect(created.body.pocket.accounts).toEqual([
      { accountId: b, accountName: 'B', allocatedAmount: '300000.00' },
      { accountId: a, accountName: 'A', allocatedAmount: '100000.00' },
    ]);
  });

  it('EXCEEDS_ACCOUNT_FREE_BALANCE: exact free balance passes, one sen over fails atomically', async () => {
    const { call, account, pocket } = await setup();
    const bca = await account('BCA', '500000.00');
    const gopay = await account('GoPay', '500000.00');
    const p = await pocket({ name: 'Makan', kind: 'pocket' });
    const exact = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '500000', accountId: bca });
    expect(exact.status).toBe(201);
    expect(exact.body).toEqual({
      allocatedAmount: '500000.00',
      accounts: [{ accountId: bca, accountName: 'BCA', allocatedAmount: '500000.00' }],
    });
    const over = await call('POST', `/pockets/${p}/allocations`, {
      direction: 'allocate',
      allocations: [{ accountId: gopay, amount: '100000' }, { accountId: bca, amount: '0.01' }],
    });
    expect(over.status).toBe(400);
    expect(over.body.error).toMatchObject({
      code: 'EXCEEDS_ACCOUNT_FREE_BALANCE', title: 'Saldo bebas dompet tidak cukup', field: 'allocations',
      message: 'Saldo bebas BCA hanya Rp 0. Kurangi nominal untuk dompet ini atau pilih dompet lain.',
      details: [{ field: 'allocations', message: 'Maksimal Rp 0 dari saldo bebas BCA.' }],
    });
    // Nothing partial: GoPay was not touched.
    const after = (await call('GET', '/pockets')).body.pockets[0];
    expect(after.allocatedAmount).toBe('500000.00');
    expect(after.accounts).toEqual([{ accountId: bca, accountName: 'BCA', allocatedAmount: '500000.00' }]);

    const distOver = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '500000.01', accountIds: [gopay] });
    expect(distOver.body.error).toMatchObject({
      code: 'EXCEEDS_ACCOUNT_FREE_BALANCE', field: 'amount',
      message: 'Total saldo bebas dompet terpilih hanya Rp 500.000. Kurangi nominal atau pilih dompet lain.',
    });
    // Create that exceeds creates no pocket at all.
    const badCreate = await call('POST', '/pockets', { name: 'Gagal', kind: 'pocket', allocations: [{ accountId: gopay, amount: '500000.01' }] });
    expect(badCreate.status).toBe(400);
    expect((await call('GET', '/pockets')).body.pockets).toHaveLength(1);
  });

  it('rejects duplicate accounts, mixed forms, foreign and archived allocate targets', async () => {
    const { call, account, pocket } = await setup();
    const other = await setup();
    const bca = await account('BCA', '1000000.00');
    const foreign = await other.account('Asing', '1000000.00');
    const p = await pocket({ name: 'Makan', kind: 'pocket' });
    const dup = await call('POST', `/pockets/${p}/allocations`, {
      direction: 'allocate', allocations: [{ accountId: bca, amount: '1' }, { accountId: bca, amount: '2' }],
    });
    expect(dup.body.error).toMatchObject({ code: 'VALIDATION', field: 'allocations', message: 'Dompet yang sama tidak boleh muncul dua kali dalam satu alokasi.' });
    const mixed = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '1', accountId: bca, accountIds: [bca] });
    expect(mixed.body.error).toMatchObject({ code: 'VALIDATION', message: 'Pilih satu cara alokasi: per dompet, satu dompet, atau distribusi otomatis.' });
    const foreignRes = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '1', accountId: foreign });
    expect(foreignRes.body.error).toMatchObject({ code: 'INVALID_ACCOUNT', field: 'accountId', message: 'Akun tidak ditemukan.' });
    const mismatch = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '999', allocations: [{ accountId: bca, amount: '100' }] });
    expect(mismatch.body.error).toMatchObject({ code: 'VALIDATION', field: 'amount', message: 'Total nominal tidak sama dengan jumlah alokasi per dompet.' });
    const empty = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', allocations: [] });
    expect(empty.body.error).toMatchObject({ code: 'VALIDATION', field: 'allocations', message: 'Pilih minimal satu dompet untuk alokasi ini.' });

    // Legacy allocation sitting on an archived account: withdraw works, allocate does not.
    await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '200000', accountId: bca });
    const { db } = await import('./helpers.ts');
    const { accounts: accountsTable } = await import('../src/db/schema.ts');
    const { eq } = await import('drizzle-orm');
    await db.update(accountsTable).set({ isArchived: true }).where(eq(accountsTable.id, bca));
    const allocArchived = await call('POST', `/pockets/${p}/allocations`, { direction: 'allocate', amount: '1', accountId: bca });
    expect(allocArchived.body.error).toMatchObject({ code: 'INVALID_ACCOUNT', message: 'Akun BCA sudah diarsipkan.' });
    const withdraw = await call('POST', `/pockets/${p}/allocations`, { direction: 'withdraw', amount: '200000', accountId: bca });
    expect(withdraw.status).toBe(201);
    expect(withdraw.body.accounts).toEqual([{ accountId: bca, accountName: 'BCA', allocatedAmount: '0.00' }]);
  });

  it('PATCH absolute allocations: up, down, pure redistribution writes no history entry', async () => {
    const { call, account } = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay', '1000000.00');
    const created = await call('POST', '/pockets', { name: 'Makan', kind: 'pocket', allocations: [{ accountId: bca, amount: '400000' }] });
    const p = created.body.pocket.id;
    const redistributed = await call('PATCH', `/pockets/${p}`, {
      allocations: [{ accountId: bca, amount: '100000' }, { accountId: gopay, amount: '300000' }],
    });
    expect(redistributed.body.pocket.allocatedAmount).toBe('400000.00');
    let history = (await call('GET', `/pockets/${p}/allocations`)).body.allocations;
    expect(history).toHaveLength(1); // only the create entry; net delta was zero

    const raised = await call('PATCH', `/pockets/${p}`, { allocations: [{ accountId: gopay, amount: '500000' }] });
    expect(raised.body.pocket.allocatedAmount).toBe('600000.00');
    const lowered = await call('PATCH', `/pockets/${p}`, { allocations: [{ accountId: bca, amount: '0' }] });
    expect(lowered.body.pocket.accounts).toEqual([{ accountId: gopay, accountName: 'GoPay', allocatedAmount: '500000.00' }]);
    history = (await call('GET', `/pockets/${p}/allocations`)).body.allocations;
    expect(history.map((a: { direction: string; amount: string }) => [a.direction, a.amount])).toEqual([
      ['withdraw', '100000.00'], ['allocate', '200000.00'], ['allocate', '400000.00'],
    ]);
    // Raising beyond free balance is refused with the per-account error.
    const over = await call('PATCH', `/pockets/${p}`, { allocations: [{ accountId: gopay, amount: '1000000.01' }] });
    expect(over.body.error.code).toBe('EXCEEDS_ACCOUNT_FREE_BALANCE');
  });

  it('kind is immutable; same kind is a no-op; locked check comes first', async () => {
    const { call, account, pocket } = await setup();
    await account('BCA', '1000000.00');
    const p = await pocket({ name: 'Makan', kind: 'pocket' });
    const bad = await call('PATCH', `/pockets/${p}`, { kind: 'goal', targetAmount: '1000' });
    expect(bad.status).toBe(400);
    expect(bad.body.error).toMatchObject({
      code: 'KIND_IMMUTABLE', title: 'Jenis tidak bisa diubah', field: 'kind',
      message: 'Jenis Kantong/Goal tidak bisa diubah setelah dibuat. Buat kantong atau goal baru bila jenisnya berbeda.',
    });
    expect((await call('PATCH', `/pockets/${p}`, { kind: 'pocket', name: 'Makan 2' })).status).toBe(200);
  });

  it('completed goal withdraw reactivates; plain pocket does not; explicit status wins', async () => {
    const { call, account, pocket, move } = await setup();
    const bca = await account('BCA', '2000000.00');
    const goal = await pocket({ name: 'Sepatu', kind: 'goal', targetAmount: '600000', isPriority: true });
    await move(goal, 'allocate', '600000');
    await call('PATCH', `/pockets/${goal}`, { status: 'completed' });
    const withdrawn = await call('POST', `/pockets/${goal}/allocations`, { direction: 'withdraw', amount: '100000', accountId: bca });
    expect(withdrawn.status).toBe(201);
    let list = (await call('GET', '/pockets')).body.pockets;
    expect(list.find((x: { id: number }) => x.id === goal)).toMatchObject({ status: 'active', allocatedAmount: '500000.00', isPriority: false, lockedAt: null });

    const plain = await pocket({ name: 'Makan', kind: 'pocket' });
    await move(plain, 'allocate', '100000');
    await call('PATCH', `/pockets/${plain}`, { status: 'completed' });
    await move(plain, 'withdraw', '50000');
    list = (await call('GET', '/pockets')).body.pockets;
    expect(list.find((x: { id: number }) => x.id === plain).status).toBe('completed');

    // PATCH decrease on a completed goal reactivates unless status is explicit.
    await call('PATCH', `/pockets/${goal}`, { status: 'completed' });
    const explicit = await call('PATCH', `/pockets/${goal}`, { status: 'completed', allocations: [{ accountId: bca, amount: '400000' }] });
    expect(explicit.body.pocket.status).toBe('completed');
    const implicit = await call('PATCH', `/pockets/${goal}`, { allocations: [{ accountId: bca, amount: '300000' }] });
    expect(implicit.body.pocket.status).toBe('active');
    // Raising a completed pocket is refused.
    await call('PATCH', `/pockets/${goal}`, { status: 'completed' });
    expect((await move(goal, 'allocate', '1')).body.error.code).toBe('POCKET_INACTIVE');
    const raise = await call('PATCH', `/pockets/${goal}`, { allocations: [{ accountId: bca, amount: '400000' }] });
    expect(raise.body.error.code).toBe('POCKET_INACTIVE');
  });

  it('archive with a same-PATCH decrease, idempotent re-archive, restore with increase', async () => {
    const { call, account } = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay', '1000000.00');
    const created = await call('POST', '/pockets', {
      name: 'Makan', kind: 'pocket',
      allocations: [{ accountId: bca, amount: '300000' }, { accountId: gopay, amount: '200000' }],
    });
    const p = created.body.pocket.id;
    const raiseOnArchive = await call('PATCH', `/pockets/${p}`, { status: 'archived', allocations: [{ accountId: bca, amount: '400000' }] });
    expect(raiseOnArchive.body.error).toMatchObject({ code: 'VALIDATION', field: 'allocations', message: 'Tidak bisa menambah alokasi saat mengarsipkan kantong.' });

    const archived = await call('PATCH', `/pockets/${p}`, { status: 'archived', allocations: [{ accountId: bca, amount: '100000' }] });
    expect(archived.body.pocket).toMatchObject({ status: 'archived', allocatedAmount: '0.00', accounts: [] });
    const history = (await call('GET', `/pockets/${p}/allocations`)).body.allocations;
    expect(history.map((a: { direction: string; amount: string; note: string | null }) => [a.direction, a.amount, a.note])).toEqual([
      ['withdraw', '300000.00', 'Dikembalikan saat diarsipkan'],
      ['withdraw', '200000.00', null],
      ['allocate', '500000.00', null],
    ]);
    const again = await call('PATCH', `/pockets/${p}`, { status: 'archived' });
    expect(again.status).toBe(200);
    expect((await call('GET', `/pockets/${p}/allocations`)).body.allocations).toHaveLength(3);

    const restored = await call('PATCH', `/pockets/${p}`, { status: 'active', allocations: [{ accountId: gopay, amount: '150000' }] });
    expect(restored.body.pocket).toMatchObject({ status: 'active', allocatedAmount: '150000.00' });
  });

  it('monthlyTarget auto targetDate: create, lock, clear, rename keeps, retarget recomputes', async () => {
    const { call, account } = await setup();
    const bca = await account('BCA', '5000000.00');
    const created = await call('POST', '/pockets', {
      name: 'Liburan', kind: 'goal', targetAmount: '8000000', monthlyTarget: '500000', targetDate: '2030-01-01',
      allocations: [{ accountId: bca, amount: '3000000' }],
    });
    expect(created.status).toBe(201);
    const goal = created.body.pocket;
    expect(goal.monthlyTarget).toBe('500000.00');
    expect(goal.targetDate).not.toBe('2030-01-01');
    expect(goal.estimate).toMatchObject({ basis: 'monthlyTarget', months: 10 });

    const renamed = await call('PATCH', `/pockets/${goal.id}`, { name: 'Liburan Keluarga' });
    expect(renamed.body.pocket.targetDate).toBe(goal.targetDate);

    const dateSent = await call('PATCH', `/pockets/${goal.id}`, { targetDate: null });
    expect(dateSent.body.pocket.targetDate).toBe(goal.targetDate); // locked: recomputed, not cleared

    const cleared = await call('PATCH', `/pockets/${goal.id}`, { monthlyTarget: 0 });
    expect(cleared.body.pocket.monthlyTarget).toBeNull();
    expect(cleared.body.pocket.targetDate).toBe(goal.targetDate); // kept as manual date
    expect(cleared.body.pocket.estimate).toMatchObject({ basis: 'targetDate' });

    const manual = await call('PATCH', `/pockets/${goal.id}`, { targetDate: '2028-05-20' });
    expect(manual.body.pocket.targetDate).toBe('2028-05-20');

    const tooSmall = await call('POST', '/pockets', { name: 'Mustahil', kind: 'goal', targetAmount: '999999999', monthlyTarget: '1' });
    expect(tooSmall.body.error).toMatchObject({
      code: 'VALIDATION', field: 'monthlyTarget',
      message: 'Target per Bulan terlalu kecil untuk target ini. Naikkan Target per Bulan, lalu coba lagi.',
    });

    const plain = await call('POST', '/pockets', { name: 'Biasa', kind: 'pocket', monthlyTarget: '100000', targetAmount: '1000', targetDate: '2028-01-01' });
    expect(plain.body.pocket).toMatchObject({ monthlyTarget: null, targetAmount: null, targetDate: null, estimate: null });
  });

  it('archive + monthlyTarget computes targetDate from the final (zero) allocation', async () => {
    const { call, account } = await setup();
    const bca = await account('BCA', '20000000.00');
    // Reference: 8.000.000 at 1.000.000/month from zero allocation is 8 months out.
    const reference = await call('POST', '/pockets', {
      name: 'Acuan', kind: 'goal', targetAmount: '8000000', monthlyTarget: '1000000',
    });
    const created = await call('POST', '/pockets', {
      name: 'Liburan', kind: 'goal', targetAmount: '8000000', monthlyTarget: '500000',
      allocations: [{ accountId: bca, amount: '3000000' }],
    });
    const goalId = created.body.pocket.id;
    // Explicit decrease to 2.000.000, then archive auto-withdraws the rest: the final
    // allocation is 0, so the date must follow the full 8.000.000 remainder, not 6.000.000.
    const archived = await call('PATCH', `/pockets/${goalId}`, {
      status: 'archived', monthlyTarget: '1000000', allocations: [{ accountId: bca, amount: '2000000' }],
    });
    expect(archived.status).toBe(200);
    expect(archived.body.pocket).toMatchObject({
      status: 'archived', allocatedAmount: '0.00', monthlyTarget: '1000000.00',
      targetDate: reference.body.pocket.targetDate,
    });

    // A monthlyTarget sent with the archive is validated against that same final basis:
    // 1.201.000 at 1.000/month from zero is 1201 months, even though the pre-archive
    // allocation left only 1.000 remaining.
    const tight = await call('POST', '/pockets', {
      name: 'Ketat', kind: 'goal', targetAmount: '1201000', monthlyTarget: '1000',
      allocations: [{ accountId: bca, amount: '1200000' }],
    });
    const tightId = tight.body.pocket.id;
    const rejected = await call('PATCH', `/pockets/${tightId}`, { status: 'archived', monthlyTarget: '1000' });
    expect(rejected.status).toBe(400);
    expect(rejected.body.error).toMatchObject({ code: 'VALIDATION', field: 'monthlyTarget' });
    const stillActive = (await call('GET', '/pockets')).body.pockets.find((p: { id: number }) => p.id === tightId);
    expect(stillActive).toMatchObject({ status: 'active', allocatedAmount: '1200000.00' });

    // Archiving alone (or with only an explicit decrease) never recomputes the date,
    // so a small stored monthlyTarget cannot block the archive.
    const plainArchive = await call('PATCH', `/pockets/${tightId}`, {
      status: 'archived', allocations: [{ accountId: bca, amount: '0' }],
    });
    expect(plainArchive.status).toBe(200);
    expect(plainArchive.body.pocket).toMatchObject({
      status: 'archived', allocatedAmount: '0.00', targetDate: tight.body.pocket.targetDate,
    });
  });

  it('GET /pockets returns every status grouped active, completed, archived', async () => {
    const { call, pocket } = await setup();
    const a = await pocket({ name: 'Aktif', kind: 'pocket' });
    const b = await pocket({ name: 'Selesai', kind: 'goal', targetAmount: '1000' });
    const c = await pocket({ name: 'Arsip', kind: 'pocket' });
    await call('PATCH', `/pockets/${b}`, { status: 'completed' });
    await call('PATCH', `/pockets/${c}`, { status: 'archived' });
    const list = (await call('GET', '/pockets')).body.pockets;
    expect(list.map((p: { id: number; status: string }) => [p.id, p.status])).toEqual([
      [a, 'active'], [b, 'completed'], [c, 'archived'],
    ]);
  });

  it('legacy amount-only allocate/withdraw distribute by largest free balance / largest row', async () => {
    const { account, pocket, move } = await setup();
    const small = await account('Kecil', '200000.00');
    const big = await account('Besar', '1000000.00');
    const p = await pocket({ name: 'Makan', kind: 'pocket' });
    const allocated = await move(p, 'allocate', '1100000');
    expect(allocated.body.accounts).toEqual([
      { accountId: small, accountName: 'Kecil', allocatedAmount: '100000.00' },
      { accountId: big, accountName: 'Besar', allocatedAmount: '1000000.00' },
    ]);
    const withdrawn = await move(p, 'withdraw', '1050000');
    // Touched accounts come back in accountId order.
    expect(withdrawn.body.accounts).toEqual([
      { accountId: small, accountName: 'Kecil', allocatedAmount: '50000.00' },
      { accountId: big, accountName: 'Besar', allocatedAmount: '0.00' },
    ]);
  });

  it('cash-out: one transaction per account in id order, explicit category and note', async () => {
    const { call, account, cat, balances } = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay', '1000000.00');
    const created = await call('POST', '/pockets', {
      name: 'Sepatu Lari', kind: 'goal', targetAmount: '600000',
      allocations: [{ accountId: gopay, amount: '200000' }, { accountId: bca, amount: '400000' }],
    });
    const goal = created.body.pocket.id;
    const out = await call('POST', `/pockets/${goal}/cash-out`, { categoryId: cat('Belanja', 'expense'), note: 'Beli sepatu' });
    expect(out.status).toBe(200);
    expect(out.body.createdTransactionIds).toHaveLength(2);
    expect(out.body.pocket).toMatchObject({ status: 'completed', allocatedAmount: '0.00', accounts: [] });
    expect(out.body.pocket.lockedAt).not.toBeNull();
    const txs = (await call('GET', `/transactions?pocketId=${goal}&limit=100`)).body.transactions;
    const byAccount = Object.fromEntries(txs.map((t: { accountId: number; amount: string }) => [t.accountId, t.amount]));
    expect(byAccount).toEqual({ [bca]: '400000.00', [gopay]: '200000.00' });
    expect(txs.every((t: { note: string; categoryId: number }) => t.note === 'Beli sepatu' && t.categoryId === cat('Belanja', 'expense'))).toBe(true);
    // Ids are in source accountId order.
    const sorted = [...txs].sort((x: { accountId: number }, y: { accountId: number }) => x.accountId - y.accountId).map((t: { id: number }) => t.id);
    expect(out.body.createdTransactionIds).toEqual(sorted);
    expect(await balances()).toEqual({ BCA: '600000.00', GoPay: '800000.00' });
  });

  it('cash-out guards: plain pocket, archived, zero allocation, deficit 409 atomic, category guess', async () => {
    const { call, account, cat, pocket, move, balances } = await setup();
    const bca = await account('BCA', '1000000.00');
    const plain = await pocket({ name: 'Makan', kind: 'pocket' });
    const plainOut = await call('POST', `/pockets/${plain}/cash-out`, {});
    expect(plainOut.body.error).toMatchObject({
      code: 'INVALID_POCKET',
      message: 'Pencairan hanya untuk Goal. Kantong biasa bisa ditarik atau dipakai langsung.',
    });
    await call('PATCH', `/pockets/${plain}`, { status: 'archived' });

    const empty = await pocket({ name: 'Kosong', kind: 'goal', targetAmount: '100000' });
    const emptyOut = await call('POST', `/pockets/${empty}/cash-out`);
    expect(emptyOut.status).toBe(200);
    expect(emptyOut.body.createdTransactionIds).toEqual([]);
    expect(emptyOut.body.pocket.lockedAt).not.toBeNull();
    expect((await call('GET', `/pockets/${empty}/allocations`)).body.allocations).toEqual([]);

    const goal = await pocket({ name: 'Motor', kind: 'goal', targetAmount: '900000' });
    await move(goal, 'allocate', '900000');
    await call('POST', '/transactions', { type: 'expense', amount: '200000', accountId: bca, categoryId: cat('Belanja', 'expense') });
    const deficit = await call('POST', `/pockets/${goal}/cash-out`, {});
    expect(deficit.status).toBe(409);
    expect(deficit.body.error).toMatchObject({
      code: 'INSUFFICIENT_BALANCE', title: 'Saldo dompet tidak cukup',
      message: 'Saldo BCA tidak cukup untuk mencairkan alokasi Rp 900.000. Saldo dompet itu Rp 800.000. Tambah saldo atau tarik sebagian alokasi dulu, lalu coba lagi.',
    });
    // Atomic: goal untouched, no cash-out transaction.
    const list = (await call('GET', '/pockets')).body.pockets;
    expect(list.find((p: { id: number }) => p.id === goal)).toMatchObject({ status: 'active', allocatedAmount: '900000.00', lockedAt: null });
    expect((await call('GET', `/transactions?pocketId=${goal}`)).body.transactions).toEqual([]);
    expect(await balances()).toEqual({ BCA: '800000.00' });

    const archivedGoal = await pocket({ name: 'ArsipGoal', kind: 'goal', targetAmount: '1000' });
    await call('PATCH', `/pockets/${archivedGoal}`, { status: 'archived' });
    expect((await call('POST', `/pockets/${archivedGoal}/cash-out`, {})).status).toBe(404);
  });

  it('anomalous allocation rows: derived totals over DECIMAL(15,2) are 400 OUT_OF_RANGE, never 500', async () => {
    const { call, account, cat, balances } = await setup();
    const MAX = '9999999999999.99';
    const a = await account('PlafonA', MAX);
    const b = await account('PlafonB', MAX);
    const created = await call('POST', '/pockets', {
      name: 'Anomali', kind: 'goal', targetAmount: MAX,
      allocations: [{ accountId: a, amount: '50' }, { accountId: b, amount: '50' }],
    });
    const goal = created.body.pocket.id as number;
    const { db } = await import('./helpers.ts');
    const { pocketAccounts, pockets: pocketsTable, accounts: accountsTable } = await import('../src/db/schema.ts');
    const { and, eq } = await import('drizzle-orm');
    const goalState = async () =>
      (await call('GET', '/pockets')).body.pockets.find((p: { id: number }) => p.id === goal);
    const historyLength = async () => (await call('GET', `/pockets/${goal}/allocations`)).body.allocations.length;
    const historyBefore = await historyLength();

    // Manual-data anomaly: rows sum past DECIMAL(15,2) while allocated_amount stays 100.
    await db.update(pocketAccounts).set({ allocatedAmount: MAX }).where(eq(pocketAccounts.pocketId, goal));
    // Archiving records the row sum itself, so it too is OUT_OF_RANGE, never a partial zeroing.
    const archive = await call('PATCH', `/pockets/${goal}`, { status: 'archived' });
    expect(archive.status).toBe(400);
    expect(archive.body.error.code).toBe('OUT_OF_RANGE');
    const out = await call('POST', `/pockets/${goal}/cash-out`, {});
    expect(out.status).toBe(400);
    expect(out.body.error.code).toBe('OUT_OF_RANGE');
    // State intact: goal unlocked, rows and balances untouched, no transaction or history.
    // Read paths derive the total from the rows, so the desynced stored 100 never shows.
    expect(await goalState()).toMatchObject({ status: 'active', allocatedAmount: '19999999999999.98', lockedAt: null });
    expect((await goalState()).accounts).toEqual([
      { accountId: a, accountName: 'PlafonA', allocatedAmount: MAX },
      { accountId: b, accountName: 'PlafonB', allocatedAmount: MAX },
    ]);
    expect(await balances()).toEqual({ PlafonA: MAX, PlafonB: MAX });
    expect((await call('GET', `/transactions?pocketId=${goal}`)).body.transactions).toEqual([]);
    expect(await historyLength()).toBe(historyBefore);

    // Same class, offsetting total: rows MAX + 100 with allocated_amount at the ceiling,
    // so the resulting total fits but the history entry amount (MAX + 100) does not.
    await db.update(pocketsTable).set({ allocatedAmount: MAX }).where(eq(pocketsTable.id, goal));
    await db
      .update(pocketAccounts)
      .set({ allocatedAmount: '100.00' })
      .where(and(eq(pocketAccounts.pocketId, goal), eq(pocketAccounts.accountId, b)));
    const withdrawn = await call('POST', `/pockets/${goal}/allocations`, {
      direction: 'withdraw',
      allocations: [{ accountId: a, amount: MAX }, { accountId: b, amount: '100' }],
    });
    expect(withdrawn.status).toBe(400);
    expect(withdrawn.body.error.code).toBe('OUT_OF_RANGE');
    const patched = await call('PATCH', `/pockets/${goal}`, {
      allocations: [{ accountId: a, amount: '0' }, { accountId: b, amount: '0' }],
    });
    expect(patched.status).toBe(400);
    expect(patched.body.error.code).toBe('OUT_OF_RANGE');
    expect(await goalState()).toMatchObject({ status: 'active', allocatedAmount: '10000000000099.99', lockedAt: null });
    expect((await goalState()).accounts).toEqual([
      { accountId: a, accountName: 'PlafonA', allocatedAmount: MAX },
      { accountId: b, accountName: 'PlafonB', allocatedAmount: '100.00' },
    ]);
    expect(await historyLength()).toBe(historyBefore);

    // Pocket-sourced expense against an anomalous negative allocated_amount: the total is
    // re-derived from the rows (MAX - MAX = 0), so it heals instead of overflowing.
    const plain = (await call('POST', '/pockets', { name: 'Negatif', kind: 'pocket' })).body.pocket.id as number;
    await db.insert(pocketAccounts).values({ pocketId: plain, accountId: a, allocatedAmount: MAX });
    await db.update(pocketsTable).set({ allocatedAmount: `-${MAX}` }).where(eq(pocketsTable.id, plain));
    const expense = await call('POST', '/transactions', {
      type: 'expense', amount: MAX, accountId: a, categoryId: cat('Belanja', 'expense'), pocketId: plain,
    });
    expect(expense.status).toBe(201);
    expect(expense.body.transaction.pocketDeductionAmount).toBe(MAX);
    const plainState = (await call('GET', '/pockets')).body.pockets.find((x: { id: number }) => x.id === plain);
    expect(plainState).toMatchObject({ allocatedAmount: '0.00', accounts: [] });
    expect(await balances()).toEqual({ PlafonA: '0.00', PlafonB: MAX });
    expect((await call('GET', `/transactions?pocketId=${plain}`)).body.transactions).toHaveLength(1);

    // Balance adjustment from an anomalous negative balance: |delta| overflows.
    await db.update(accountsTable).set({ balance: `-${MAX}` }).where(eq(accountsTable.id, a));
    const adjusted = await call('PATCH', `/accounts/${a}/balance`, { balance: MAX });
    expect(adjusted.status).toBe(400);
    expect(adjusted.body.error.code).toBe('OUT_OF_RANGE');
    expect(await balances()).toEqual({ PlafonA: `-${MAX}`, PlafonB: MAX });
  });

  it('concurrent cash-out: exactly one succeeds', async () => {
    const { call, account, pocket, move } = await setup();
    await account('BCA', '1000000.00');
    const goal = await pocket({ name: 'Sepatu', kind: 'goal', targetAmount: '500000' });
    await move(goal, 'allocate', '500000');
    const results = await Promise.all([
      call('POST', `/pockets/${goal}/cash-out`, {}),
      call('POST', `/pockets/${goal}/cash-out`, {}),
    ]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 409]);
    expect(results.find((r) => r.status === 409)!.body.error.code).toBe('GOAL_LOCKED');
    expect((await call('GET', `/transactions?pocketId=${goal}`)).body.transactions).toHaveLength(1);
  });

  it('dashboard priorityGoal fallback rules', async () => {
    const { call, account, pocket } = await setup();
    await account('BCA', '1000000.00');
    expect((await call('GET', '/dashboard/summary')).body.priorityGoal).toBeNull();
    await pocket({ name: 'Biasa', kind: 'pocket' });
    expect((await call('GET', '/dashboard/summary')).body.priorityGoal).toBeNull();
    const first = await pocket({ name: 'Pertama', kind: 'goal', targetAmount: '1000000', monthlyTarget: '100000' });
    const second = await pocket({ name: 'Kedua', kind: 'goal', targetAmount: '2000000' });
    let dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash.priorityGoal).toMatchObject({ id: first, isPriority: false, monthlyTarget: '100000.00' });
    expect(dash.priorityGoal.estimate).toMatchObject({ basis: 'monthlyTarget', months: 10 });
    expect(dash.priorityGoal.accounts).toEqual([]);
    await call('PATCH', `/pockets/${second}`, { isPriority: true });
    dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash.priorityGoal).toMatchObject({ id: second, isPriority: true });
    await call('PATCH', `/pockets/${second}`, { status: 'completed' });
    dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash.priorityGoal).toMatchObject({ id: first, isPriority: false });
    await call('PATCH', `/pockets/${first}`, { status: 'archived' });
    expect((await call('GET', '/dashboard/summary')).body.priorityGoal).toBeNull();
    // Anomalous active-but-locked goal is still never the priority goal.
    const locked = await pocket({ name: 'Terkunci', kind: 'goal', targetAmount: '1000000', isPriority: true });
    const { db } = await import('./helpers.ts');
    const { pockets: pocketsTable } = await import('../src/db/schema.ts');
    const { eq } = await import('drizzle-orm');
    await db.update(pocketsTable).set({ lockedAt: new Date() }).where(eq(pocketsTable.id, locked));
    expect((await call('GET', '/dashboard/summary')).body.priorityGoal).toBeNull();
  });

  it('desynced allocated_amount heals to the row sum on archive, withdraw, PATCH, allocate and pocket expense', async () => {
    const { call, account, cat, summary } = await setup();
    const bca = await account('BCA', '1000000.00');
    const { db } = await import('./helpers.ts');
    const { pockets: pocketsTable } = await import('../src/db/schema.ts');
    const { eq } = await import('drizzle-orm');
    const desync = (id: number, allocatedAmount: string) =>
      db.update(pocketsTable).set({ allocatedAmount }).where(eq(pocketsTable.id, id));
    const state = async (id: number) =>
      (await call('GET', '/pockets')).body.pockets.find((x: { id: number }) => x.id === id);
    const funded = async (name: string) => {
      const id = (await call('POST', '/pockets', {
        name, kind: 'pocket', allocations: [{ accountId: bca, amount: '100000' }],
      })).body.pocket.id as number;
      await desync(id, '0.00'); // row holds 100000, stored total says 0
      return id;
    };

    // Archive zeroes the rows and records the row sum, not the desynced total.
    const archived = await funded('ArsipAnomali');
    const archive = await call('PATCH', `/pockets/${archived}`, { status: 'archived' });
    expect(archive.body.pocket).toMatchObject({ status: 'archived', allocatedAmount: '0.00', accounts: [] });
    const archiveHistory = (await call('GET', `/pockets/${archived}/allocations`)).body.allocations;
    expect(archiveHistory[0]).toMatchObject({ direction: 'withdraw', amount: '100000.00', note: 'Dikembalikan saat diarsipkan' });

    // Explicit withdraw of the full row ends at 0, never at -100000.
    const withdrawn = await funded('TarikAnomali');
    const withdraw = await call('POST', `/pockets/${withdrawn}/allocations`, {
      direction: 'withdraw', allocations: [{ accountId: bca, amount: '100000' }],
    });
    expect(withdraw.body).toMatchObject({ allocatedAmount: '0.00' });
    expect(await state(withdrawn)).toMatchObject({ allocatedAmount: '0.00', accounts: [] });

    // Legacy amount-only withdraw judges the row sum, not the desynced total.
    const legacy = await funded('LegacyAnomali');
    const legacyWithdraw = await call('POST', `/pockets/${legacy}/allocations`, { direction: 'withdraw', amount: '100000' });
    expect(legacyWithdraw.status).toBe(201);
    expect(legacyWithdraw.body.allocatedAmount).toBe('0.00');

    // PATCH absolute zero likewise ends at 0 with no rows left.
    const patched = await funded('PatchAnomali');
    const patch = await call('PATCH', `/pockets/${patched}`, { allocations: [{ accountId: bca, amount: '0' }] });
    expect(patch.body.pocket).toMatchObject({ allocatedAmount: '0.00', accounts: [] });

    // Allocate onto a negative desynced total lands on the row sum; freeBalance is exact.
    const negative = (await call('POST', '/pockets', { name: 'NegatifAnomali', kind: 'pocket' })).body.pocket.id as number;
    await desync(negative, '-100000.00');
    const allocate = await call('POST', `/pockets/${negative}/allocations`, {
      direction: 'allocate', allocations: [{ accountId: bca, amount: '100000' }],
    });
    expect(allocate.body.allocatedAmount).toBe('100000.00');
    expect(await state(negative)).toMatchObject({
      allocatedAmount: '100000.00',
      accounts: [{ accountId: bca, accountName: 'BCA', allocatedAmount: '100000.00' }],
    });
    expect(await summary()).toMatchObject({ totalBalance: '1000000.00', allocated: '100000.00', freeBalance: '900000.00' });

    // Pocket expense deducts from the row sum: 100000 - 50000 = 50000 everywhere.
    const spent = await funded('BelanjaAnomali');
    const note = `${'a'.repeat(236)}\u{1F600}${'b'.repeat(10)}`;
    const expense = await call('POST', '/transactions', {
      type: 'expense', amount: '50000', accountId: bca, categoryId: cat('Belanja', 'expense'), pocketId: spent, note,
    });
    expect(expense.status).toBe(201);
    expect(await state(spent)).toMatchObject({
      allocatedAmount: '50000.00',
      accounts: [{ accountId: bca, accountName: 'BCA', allocatedAmount: '50000.00' }],
    });
    // The history note is truncated without splitting the emoji's surrogate pair.
    const spentHistory = (await call('GET', `/pockets/${spent}/allocations`)).body.allocations;
    expect(spentHistory[0].note).toBe(`Transaksi keluar: ${'a'.repeat(236)}`);
    expect(spentHistory[0].note.isWellFormed()).toBe(true);

    // Editing that expense after another desync returns and re-deducts on the row sum.
    await desync(spent, '0.00');
    const edited = await call('PATCH', `/transactions/${expense.body.transaction.id}`, { amount: '30000' });
    expect(edited.status).toBe(200);
    expect(await state(spent)).toMatchObject({ allocatedAmount: '70000.00' });

    // Deleting it after another desync credits the row sum back to the full 100000.
    await desync(spent, '0.00');
    expect((await call('DELETE', `/transactions/${expense.body.transaction.id}`)).status).toBe(204);
    expect(await state(spent)).toMatchObject({
      allocatedAmount: '100000.00',
      accounts: [{ accountId: bca, accountName: 'BCA', allocatedAmount: '100000.00' }],
    });
  });
});

describe('desynced totals and cross-user allocation anomalies', () => {
  it('read paths and legacy allocate judge the allocation rows, never the stored total', async () => {
    const { call, account, pocket, summary } = await setup();
    const bca = await account('BCA', '1000000.00');
    const goal = await pocket({
      name: 'Laptop', kind: 'goal', targetAmount: '400000', monthlyTarget: '100000',
      allocations: [{ accountId: bca, amount: '100000' }],
    });
    const { db } = await import('./helpers.ts');
    const { pockets: pocketsTable } = await import('../src/db/schema.ts');
    const { eq } = await import('drizzle-orm');
    // Stored total lies in both directions; rows hold exactly 100000.
    await db.update(pocketsTable).set({ allocatedAmount: '999999.00' }).where(eq(pocketsTable.id, goal));

    const list = (await call('GET', '/pockets')).body;
    expect(list.pockets[0]).toMatchObject({ allocatedAmount: '100000.00' });
    expect(list.pockets[0].accounts).toEqual([{ accountId: bca, accountName: 'BCA', allocatedAmount: '100000.00' }]);
    expect(list.pockets[0].estimate).toMatchObject({ months: 3 }); // (400000-100000)/100000, from rows
    expect(list.summary).toMatchObject({ totalBalance: '1000000.00', allocated: '100000.00', freeBalance: '900000.00' });
    const dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash).toMatchObject({ allocated: '100000.00', freeBalance: '900000.00' });
    expect(dash.priorityGoal).toMatchObject({ allocatedAmount: '100000.00' });
    expect(dash.priorityGoal.estimate).toMatchObject({ months: 3 });
    const accounts = (await call('GET', '/accounts')).body;
    expect(accounts.accounts[0]).toMatchObject({ allocatedAmount: '100000.00', unallocatedAmount: '900000.00' });
    expect(accounts).toMatchObject({ totalAllocated: '100000.00', totalUnallocated: '900000.00' });

    await db.update(pocketsTable).set({ allocatedAmount: '0.00' }).where(eq(pocketsTable.id, goal));
    const over = await call('POST', `/pockets/${goal}/allocations`, { direction: 'allocate', amount: '950000' });
    expect(over.status).toBe(400);
    expect(over.body.error).toMatchObject({
      code: 'EXCEEDS_FREE_BALANCE',
      message: 'Sisa Aman Dipakai hanya Rp 900.000. Kurangi nominal atau tarik dana dari kantong lain dulu.',
    });
    const exact = await call('POST', `/pockets/${goal}/allocations`, { direction: 'allocate', amount: '900000' });
    expect(exact.status).toBe(201);
    expect(exact.body.allocatedAmount).toBe('1000000.00');
    expect(await summary()).toMatchObject({ allocated: '1000000.00', freeBalance: '0.00' });
  });

  it('legacy allocate capacity ignores allocations parked on archived accounts and deficit accounts', async () => {
    const { call, account, pocket, summary } = await setup();
    const bca = await account('BCA', '1000000.00');
    const old = await account('Dompet Lama', '500000.00');
    const parked = await pocket({ name: 'Parkir', kind: 'pocket', allocations: [{ accountId: old, amount: '500000' }] });
    expect(parked).toBeGreaterThan(0);
    const { db } = await import('./helpers.ts');
    const { accounts: accountsTable } = await import('../src/db/schema.ts');
    const { eq } = await import('drizzle-orm');
    // Legacy state: the allocation sits on an archived account, so global free balance
    // (active balance - all allocated) reads 500000 while BCA alone can take 1000000.
    await db.update(accountsTable).set({ isArchived: true }).where(eq(accountsTable.id, old));
    expect(await summary()).toMatchObject({ totalBalance: '1000000.00', allocated: '500000.00', freeBalance: '500000.00' });
    const target = await pocket({ name: 'Baru', kind: 'pocket' });
    const moved = await call('POST', `/pockets/${target}/allocations`, { direction: 'allocate', amount: '800000' });
    expect(moved.status).toBe(201);
    expect(moved.body.accounts).toEqual([{ accountId: bca, accountName: 'BCA', allocatedAmount: '800000.00' }]);
    const over = await call('POST', `/pockets/${target}/allocations`, { direction: 'allocate', amount: '200000.01' });
    expect(over.body.error.code).toBe('EXCEEDS_FREE_BALANCE');
  });

  it('a cross-user allocation row is quarantined: counted unnamed, never cashed, archived or leaked', async () => {
    const a = await setup();
    const b = await setup();
    const bca = await a.account('BCA', '1000000.00');
    const foreign = await b.account('RahasiaB', '1000000.00');
    const goal = await a.pocket({
      name: 'GoalA', kind: 'goal', targetAmount: '1000000',
      allocations: [{ accountId: bca, amount: '200000' }],
    });
    const { db } = await import('./helpers.ts');
    const { pocketAccounts, pockets: pocketsTable } = await import('../src/db/schema.ts');
    const { eq } = await import('drizzle-orm');
    await db.insert(pocketAccounts).values({ pocketId: goal, accountId: foreign, allocatedAmount: '300000.00' });
    await db.update(pocketsTable).set({ allocatedAmount: '500000.00' }).where(eq(pocketsTable.id, goal));

    const aList = (await a.call('GET', '/pockets')).body;
    expect(aList.pockets[0].allocatedAmount).toBe('500000.00');
    expect(aList.pockets[0].accounts).toEqual([
      { accountId: -1, accountName: 'Dompet tidak tersedia', allocatedAmount: '300000.00' },
      { accountId: bca, accountName: 'BCA', allocatedAmount: '200000.00' },
    ]);
    expect(JSON.stringify(aList)).not.toContain('RahasiaB');
    expect(aList.summary).toMatchObject({ allocated: '500000.00', freeBalance: '500000.00' });

    const bAccounts = (await b.call('GET', '/accounts')).body;
    expect(bAccounts.accounts[0]).toMatchObject({ allocatedAmount: '300000.00', unallocatedAmount: '700000.00' });
    expect(bAccounts.accounts[0].pockets).toEqual([
      { id: -1, name: 'Kantong tidak tersedia', kind: 'pocket', allocatedAmount: '300000.00' },
    ]);
    expect(JSON.stringify(bAccounts)).not.toContain('GoalA');
    expect(bAccounts).toMatchObject({ totalAllocated: '300000.00', totalUnallocated: '700000.00' });
    // Guard agrees with the display on both archive and delete.
    expect((await b.call('PATCH', `/accounts/${foreign}`, { isArchived: true })).body.error.code).toBe('ACCOUNT_HAS_ALLOCATIONS');
    expect((await b.call('DELETE', `/accounts/${foreign}`)).body.error.code).toBe('ACCOUNT_HAS_ALLOCATIONS');

    const cashOut = await a.call('POST', `/pockets/${goal}/cash-out`, {});
    expect(cashOut.status).toBe(409);
    expect(cashOut.body.error).toMatchObject({ code: 'ALLOCATION_CONFLICT', title: 'Alokasi perlu diperiksa' });
    expect(JSON.stringify(cashOut.body)).not.toContain('RahasiaB');
    const archive = await a.call('PATCH', `/pockets/${goal}`, { status: 'archived' });
    expect(archive.status).toBe(409);
    expect(archive.body.error.code).toBe('ALLOCATION_CONFLICT');

    // Nothing moved: balances, lock state and transactions are untouched on both sides.
    expect(await a.balances()).toEqual({ BCA: '1000000.00' });
    expect(await b.balances()).toEqual({ RahasiaB: '1000000.00' });
    expect((await a.call('GET', '/transactions')).body.transactions).toEqual([]);
    expect((await a.call('GET', '/pockets')).body.pockets[0]).toMatchObject({
      status: 'active', lockedAt: null, allocatedAmount: '500000.00',
    });

    // The user's own rows stay usable; the quarantined row is not withdrawable.
    const explicit = await a.call('POST', `/pockets/${goal}/allocations`, {
      direction: 'withdraw', accountId: foreign, amount: '1',
    });
    expect(explicit.status).toBe(400);
    expect(explicit.body.error.code).toBe('INVALID_ACCOUNT');
    const withdrawn = await a.call('POST', `/pockets/${goal}/allocations`, { direction: 'withdraw', amount: '200000' });
    expect(withdrawn.status).toBe(201);
    expect(withdrawn.body.allocatedAmount).toBe('300000.00');
    const rest = await a.call('POST', `/pockets/${goal}/allocations`, { direction: 'withdraw', amount: '1' });
    expect(rest.status).toBe(400);
    expect(rest.body.error).toMatchObject({ code: 'EXCEEDS_POCKET' });
    expect(rest.body.error.message).toContain('Rp 0');
  });
});
