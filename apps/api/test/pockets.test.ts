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
    // Spending is still allowed past Saldo Bebas (the client only warns).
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

    // Finishing the goal drops it from the dashboard.
    await call('PATCH', `/pockets/${laptop}`, { status: 'completed' });
    expect((await call('GET', '/dashboard/summary')).body.priorityGoal).toBeNull();
  });

  it('validates pocket fields', async () => {
    const { call } = await setup();
    expect((await call('POST', '/pockets', { name: 'Laptop', kind: 'goal' })).body.error.code).toBe('VALIDATION');
    expect((await call('POST', '/pockets', { name: '  ', kind: 'pocket' })).status).toBe(400);
    expect((await call('POST', '/pockets', { name: 'X', kind: 'goal', targetAmount: 0 })).status).toBe(400);
    expect((await call('POST', '/pockets', { name: 'X', kind: 'goal', targetAmount: 1000, targetDate: '31-08-2027' })).status).toBe(400);
    expect((await call('POST', '/pockets', { name: 'X', kind: 'tabungan' })).status).toBe(400);
  });

  it('estimate: under 30 days uses the monthly saving target, and says so when it is missing', async () => {
    const { call, account, pocket } = await setup();
    await account('BCA', '1000000.00');
    const goal = await pocket({ name: 'Laptop', kind: 'goal', targetAmount: '8000000' });

    let res = (await call('GET', '/pockets')).body;
    expect(res.summary).toMatchObject({ monthlySurplus: null, surplusSource: null, monthlySavingTarget: null });
    expect(res.pockets[0].estimate).toMatchObject({ status: 'no_data', months: null });

    const saved = await call('PATCH', '/auth/me', { monthlySavingTarget: 1000000 });
    expect(saved).toMatchObject({ status: 200, body: { monthlySavingTarget: '1000000.00' } });
    expect((await call('PATCH', '/auth/me', { monthlySavingTarget: -1 })).status).toBe(400);

    res = (await call('GET', '/pockets')).body;
    expect(res.summary).toMatchObject({ monthlySurplus: '1000000.00', surplusSource: 'target' });
    expect(res.pockets.find((p: { id: number }) => p.id === goal).estimate).toMatchObject({ status: 'estimated', months: 8 });
  });

  it('estimate: with 30+ days of history uses the average monthly surplus (transfers excluded)', async () => {
    const { call, account, cat, pocket } = await setup();
    const bca = await account('BCA', '0.00');
    const gopay = await account('GoPay', '0.00');
    await call('PATCH', '/auth/me', { monthlySavingTarget: 1 }); // ignored once history is long enough
    await call('POST', '/transactions', { type: 'income', amount: '3000000', accountId: bca, categoryId: cat('Gaji & Freelance', 'income'), transactedAt: daysAgo(60) });
    await call('POST', '/transactions', { type: 'expense', amount: '600000', accountId: bca, categoryId: cat('Belanja', 'expense'), transactedAt: daysAgo(20) });
    await call('POST', '/transactions', { type: 'transfer', amount: '1000000', adminFee: '0', accountId: bca, destinationAccountId: gopay, transactedAt: daysAgo(5) });
    const goal = await pocket({ name: 'Motor', kind: 'goal', targetAmount: '6500000' });

    const res = (await call('GET', '/pockets')).body;
    expect(res.summary.surplusSource).toBe('history');
    // (3.000.000 - 600.000) over ~60 days = ~1.200.000 per 30 days
    const surplus = Number(res.summary.monthlySurplus);
    expect(surplus).toBeGreaterThan(1_199_000);
    expect(surplus).toBeLessThan(1_201_000); // datetime rounding can shift the window by a second
    expect(res.pockets.find((p: { id: number }) => p.id === goal).estimate).toMatchObject({ status: 'estimated', months: 6 });
    // Both endpoints use the same formula; the requests run milliseconds apart, so allow one cent.
    const dash = (await call('GET', '/dashboard/summary')).body;
    expect(dash.surplusSource).toBe('history');
    const sen = (v: string) => Math.round(Number(v) * 100);
    expect(Math.abs(sen(dash.monthlySurplus) - sen(res.summary.monthlySurplus))).toBeLessThanOrEqual(1);
  });

  it('estimate: surplus <= 0 reports "insufficient" with the monthly need instead of Infinity', async () => {
    const { call, account, cat, pocket } = await setup();
    const bca = await account('BCA', '5000000.00');
    await call('POST', '/transactions', { type: 'income', amount: '500000', accountId: bca, categoryId: cat('Uang Saku', 'income'), transactedAt: daysAgo(45) });
    await call('POST', '/transactions', { type: 'expense', amount: '900000', accountId: bca, categoryId: cat('Hiburan', 'expense'), transactedAt: daysAgo(2) });
    const target = new Date(Date.now() + 200 * DAY).toISOString().slice(0, 10);
    const goal = await pocket({ name: 'Bali', kind: 'goal', targetAmount: '5000000', targetDate: target });

    const res = (await call('GET', '/pockets')).body;
    expect(Number(res.summary.monthlySurplus)).toBeLessThan(0);
    const est = res.pockets.find((p: { id: number }) => p.id === goal).estimate;
    expect(est).toMatchObject({ status: 'insufficient', months: null, reachMonth: null });
    expect(Number(est.requiredMonthly)).toBeGreaterThan(0);
  });

  it('archiving needs an empty pocket; Cairkan releases everything and completes the goal', async () => {
    const { call, account, pocket, move, summary } = await setup();
    await account('BCA', '1000000.00');
    const sepatu = await pocket({ name: 'Sepatu Lari', kind: 'goal', targetAmount: '600000', isPriority: true });
    await move(sepatu, 'allocate', '600000');
    expect((await call('GET', '/pockets')).body.pockets[0].estimate.status).toBe('reached');

    const archive = await call('PATCH', `/pockets/${sepatu}`, { status: 'archived' });
    expect(archive.status).toBe(409);
    expect(archive.body.error.code).toBe('POCKET_NOT_EMPTY');

    const out = await call('POST', `/pockets/${sepatu}/cash-out`);
    expect(out.status).toBe(200);
    expect(out.body.pocket).toMatchObject({ status: 'completed', allocatedAmount: '0.00', isPriority: false, estimate: null });
    expect(await summary()).toMatchObject({ allocated: '0.00', freeBalance: '1000000.00' });
    expect((await call('GET', `/pockets/${sepatu}/allocations`)).body.allocations[0]).toMatchObject({ direction: 'withdraw', amount: '600000.00', note: 'Dicairkan' });
    // Completed pockets take no new money until reactivated.
    expect((await move(sepatu, 'allocate', '1')).body.error.code).toBe('POCKET_INACTIVE');

    expect((await call('PATCH', `/pockets/${sepatu}`, { status: 'archived' })).status).toBe(200);
    expect((await call('GET', '/pockets')).body.pockets).toEqual([]);
    expect((await move(sepatu, 'withdraw', '1')).status).toBe(404);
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
