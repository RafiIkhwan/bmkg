import { describe, expect, it } from 'vitest';
import { api, registerUser } from './helpers.ts';

async function setup() {
  const u = await registerUser();
  const call = async (method: string, path: string, body?: unknown) => {
    const res = await api(method, path, { token: u.accessToken, body });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  };
  const account = async (name: string, initialBalance = '0.00') =>
    (await call('POST', '/accounts', { name, type: 'bank', initialBalance })).body.account.id as number;
  const { body } = await call('GET', '/categories');
  const cat = (name: string, type: string) =>
    (body.categories as { id: number; name: string; type: string }[]).find((k) => k.name === name && k.type === type)!.id;
  const tx = async (b: Record<string, unknown>) => {
    const res = await call('POST', '/transactions', b);
    if (res.status !== 201) throw new Error(`create failed: ${JSON.stringify(res.body)}`);
    return res.body.transaction.id as number;
  };
  return { u, call, account, cat, tx };
}

// Jakarta wall-clock time as an ISO instant.
const wib = (local: string) => `${local}+07:00`;

describe('cashflow report (FR-009)', () => {
  it('custom range: income, expense, net surplus and the category breakdown on the Jakarta calendar', async () => {
    const { call, account, cat, tx } = await setup();
    const bca = await account('BCA', '1000000.00');
    const gopay = await account('GoPay');
    await tx({ type: 'income', amount: '1500000', accountId: bca, categoryId: cat('Uang Saku', 'income'), transactedAt: wib('2026-03-01T00:00:00') });
    await tx({ type: 'expense', amount: '200000', accountId: bca, categoryId: cat('Makan & Minum', 'expense'), transactedAt: wib('2026-03-10T12:00:00') });
    // Fund GoPay via transfer before recording an expense on it so wallet balance stays non-negative.
    await tx({ type: 'transfer', amount: '400000', adminFee: '2500', accountId: bca, destinationAccountId: gopay, transactedAt: wib('2026-03-12T09:00:00') });
    await tx({ type: 'transfer', amount: '100000', accountId: gopay, destinationAccountId: bca, transactedAt: wib('2026-03-13T09:00:00') });
    await tx({ type: 'expense', amount: '50000.50', accountId: gopay, categoryId: cat('Makan & Minum', 'expense'), transactedAt: wib('2026-03-31T23:59:00') });
    await tx({ type: 'expense', amount: '300000', accountId: bca, categoryId: cat('Kos & Tagihan', 'expense'), transactedAt: wib('2026-03-15T08:00:00') });
    // Outside the range on either side (Jakarta midnight boundaries).
    await tx({ type: 'expense', amount: '999', accountId: bca, categoryId: cat('Belanja', 'expense'), transactedAt: wib('2026-02-28T23:59:59') });
    await tx({ type: 'income', amount: '777', accountId: bca, categoryId: cat('Lainnya', 'income'), transactedAt: wib('2026-04-01T00:00:00') });

    const res = await call('GET', '/reports/cashflow?period=custom&from=2026-03-01&to=2026-03-31');
    expect(res.status).toBe(200);
    expect(res.body).toMatchObject({
      period: { from: '2026-03-01', to: '2026-03-31' },
      income: '1500000.00',
      expense: '552500.50', // 200.000 + 50.000,50 + 300.000 + 2.500 admin
      netSurplus: '947499.50',
    });
    expect(res.body.categories).toEqual([
      { categoryId: cat('Kos & Tagihan', 'expense'), name: 'Kos & Tagihan', icon: 'kos', amount: '300000.00' },
      { categoryId: cat('Makan & Minum', 'expense'), name: 'Makan & Minum', icon: 'makan', amount: '250000.50' },
      { categoryId: cat('Biaya Admin', 'expense'), name: 'Biaya Admin', icon: 'admin', amount: '2500.00' },
    ]);
    // The breakdown always adds up to total expense.
    const sum = (res.body.categories as { amount: string }[]).reduce((s, k) => s + Math.round(Number(k.amount) * 100), 0);
    expect(sum).toBe(55250050);
  });

  it('a period without transactions returns zeros and an empty breakdown', async () => {
    const { call } = await setup();
    for (const period of ['week', 'month', '3months']) {
      const res = await call('GET', `/reports/cashflow?period=${period}`);
      expect(res.status).toBe(200);
      expect(res.body).toMatchObject({ income: '0.00', expense: '0.00', netSurplus: '0.00', categories: [], monthlySurplus: null });
    }
  });

  it('defaults to this month and reports a deficit as a negative surplus', async () => {
    const { call, account, cat, tx } = await setup();
    const bca = await account('BCA', '500000.00');
    await tx({ type: 'income', amount: '100000', accountId: bca, categoryId: cat('Uang Saku', 'income') });
    await tx({ type: 'expense', amount: '250000', accountId: bca, categoryId: cat('Hiburan', 'expense') });
    const res = await call('GET', '/reports/cashflow');
    expect(res.status).toBe(200);
    expect(res.body.period.from.endsWith('-01')).toBe(true);
    expect(res.body).toMatchObject({ income: '100000.00', expense: '250000.00', netSurplus: '-150000.00' });
  });

  it('rejects an end date before the start date and an incomplete custom range', async () => {
    const { call } = await setup();
    const bad = await call('GET', '/reports/cashflow?period=custom&from=2026-03-31&to=2026-03-01');
    expect(bad).toMatchObject({ status: 400, body: { error: { code: 'VALIDATION', message: 'Tanggal akhir tidak boleh sebelum tanggal awal.' } } });
    expect((await call('GET', '/reports/cashflow?period=custom&from=2026-03-01')).status).toBe(400);
    expect((await call('GET', '/reports/cashflow?period=year')).status).toBe(400);
    expect((await call('GET', '/reports/cashflow?period=custom&from=2026-02-30&to=2026-03-01')).status).toBe(400);
    // A single day is a valid range.
    expect((await call('GET', '/reports/cashflow?period=custom&from=2026-03-01&to=2026-03-01')).status).toBe(200);
  });

  it("only counts the signed-in user's transactions and requires auth", async () => {
    const a = await setup();
    const b = await setup();
    const bca = await a.account('BCA', '100000.00');
    await a.tx({ type: 'expense', amount: '40000', accountId: bca, categoryId: a.cat('Belanja', 'expense') });
    expect((await b.call('GET', '/reports/cashflow')).body).toMatchObject({ expense: '0.00', categories: [] });
    expect((await a.call('GET', '/reports/cashflow')).body).toMatchObject({ expense: '40000.00' });
    expect((await api('GET', '/reports/cashflow')).status).toBe(401);
  });
});

describe('transaction history (FR-009)', () => {
  async function history() {
    const s = await setup();
    const bca = await s.account('BCA', '5000000.00');
    const gopay = await s.account('GoPay', '100000.00');
    const makan = s.cat('Makan & Minum', 'expense');
    const ids = {
      kopi: await s.tx({ type: 'expense', amount: '28000', accountId: gopay, categoryId: makan, note: 'Kopi Kenangan', transactedAt: wib('2026-05-03T12:30:00') }),
      saku: await s.tx({ type: 'income', amount: '1500000', accountId: bca, categoryId: s.cat('Uang Saku', 'income'), note: 'Uang Saku Mei', transactedAt: wib('2026-05-02T08:00:00') }),
      topup: await s.tx({ type: 'transfer', amount: '200000', adminFee: '1000', accountId: bca, destinationAccountId: gopay, note: 'Top up', transactedAt: wib('2026-05-01T10:00:00') }),
      nasi: await s.tx({ type: 'expense', amount: '15000', accountId: bca, categoryId: makan, note: 'Nasi 100% pedas', transactedAt: wib('2026-04-30T19:00:00') }),
    };
    const list = async (qs: string) => {
      const res = await s.call('GET', `/transactions?${qs}`);
      expect(res.status).toBe(200);
      return res.body as { transactions: { id: number }[]; nextCursor: string | null };
    };
    const idsOf = async (qs: string) => (await list(qs)).transactions.map((t) => t.id);
    return { ...s, bca, gopay, makan, ids, list, idsOf };
  }

  it('filters by text, category, account (either side of a transfer), type and dates', async () => {
    const { ids, idsOf, makan, gopay } = await history();
    expect(await idsOf('q=kopi')).toEqual([ids.kopi]); // case-insensitive
    expect(await idsOf('q=uang%20saku')).toEqual([ids.saku]);
    expect(await idsOf(`categoryId=${makan}`)).toEqual([ids.kopi, ids.nasi]);
    expect(await idsOf(`accountId=${gopay}`)).toEqual([ids.kopi, ids.topup]);
    expect(await idsOf('type=transfer')).toEqual([ids.topup]);
    expect(await idsOf('from=2026-05-01&to=2026-05-02')).toEqual([ids.saku, ids.topup]);
    expect(await idsOf(`from=2026-05-01&categoryId=${makan}`)).toEqual([ids.kopi]);
    expect(await idsOf('q=tidak-ada')).toEqual([]);
  });

  it('treats % and _ in the search text literally', async () => {
    const { ids, idsOf } = await history();
    expect(await idsOf('q=100%25')).toEqual([ids.nasi]);
    expect(await idsOf('q=%25')).toEqual([ids.nasi]);
    expect(await idsOf('q=_')).toEqual([]);
  });

  it('pages newest first with a cursor, without gaps or repeats', async () => {
    const { ids, list } = await history();
    const first = await list('limit=3');
    expect(first.transactions.map((t) => t.id)).toEqual([ids.kopi, ids.saku, ids.topup]);
    expect(first.nextCursor).toMatch(/^\d+_\d+$/);
    const second = await list(`limit=3&cursor=${first.nextCursor}`);
    expect(second.transactions.map((t) => t.id)).toEqual([ids.nasi]);
    expect(second.nextCursor).toBeNull();
  });

  it('keeps paging stable for transactions at the same time', async () => {
    const s = await setup();
    const bca = await s.account('BCA', '100000.00');
    const at = wib('2026-06-01T10:00:00');
    const made: number[] = [];
    for (let i = 0; i < 5; i++) made.push(await s.tx({ type: 'expense', amount: '1000', accountId: bca, categoryId: s.cat('Belanja', 'expense'), transactedAt: at }));
    const seen: number[] = [];
    let cursor: string | null = null;
    do {
      const res: { body: { transactions: { id: number }[]; nextCursor: string | null } } = await s.call('GET', `/transactions?limit=2${cursor ? `&cursor=${cursor}` : ''}`);
      seen.push(...res.body.transactions.map((t) => t.id));
      cursor = res.body.nextCursor;
    } while (cursor);
    expect(seen).toEqual([...made].reverse());
  });

  it('validates filters', async () => {
    const { call } = await history();
    expect((await call('GET', '/transactions?from=2026-05-02&to=2026-05-01')).status).toBe(400);
    expect((await call('GET', '/transactions?limit=0')).status).toBe(400);
    expect((await call('GET', '/transactions?limit=101')).status).toBe(400);
    expect((await call('GET', '/transactions?type=refund')).status).toBe(400);
    expect((await call('GET', '/transactions?cursor=abc')).status).toBe(400);
    expect((await call('GET', '/transactions?categoryId=-1')).status).toBe(400);
  });

  it("detail returns one transaction and never another user's", async () => {
    const a = await history();
    const b = await setup();
    const detail = await a.call('GET', `/transactions/${a.ids.topup}`);
    expect(detail).toMatchObject({
      status: 200,
      body: { transaction: { id: a.ids.topup, type: 'transfer', amount: '200000.00', adminFee: '1000.00', note: 'Top up', source: 'manual', hasReceipt: false } },
    });
    expect(detail.body.transaction.receiptPath).toBeUndefined(); // the file path never leaves the server
    expect((await b.call('GET', `/transactions/${a.ids.topup}`)).status).toBe(404);
    expect((await b.call('GET', `/transactions?q=kopi`)).body.transactions).toEqual([]);
    expect((await b.call('GET', `/transactions?accountId=${a.bca}`)).body.transactions).toEqual([]);
  });

  it('deleting from history restores the balance and updates the report', async () => {
    const { call, ids } = await history();
    const before = await call('GET', '/reports/cashflow?period=custom&from=2026-05-01&to=2026-05-31');
    expect(before.body.expense).toBe('29000.00'); // kopi 28.000 + admin 1.000
    expect((await call('DELETE', `/transactions/${ids.kopi}`)).status).toBe(204);
    const after = await call('GET', '/reports/cashflow?period=custom&from=2026-05-01&to=2026-05-31');
    expect(after.body.expense).toBe('1000.00');
    const accounts = (await call('GET', '/accounts')).body.accounts as { name: string; balance: string }[];
    expect(accounts.find((a) => a.name === 'GoPay')!.balance).toBe('300000.00'); // 100.000 + 200.000 top up
  });
});
