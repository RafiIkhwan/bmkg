import { describe, expect, it } from 'vitest';
import { categories, transactions } from '../src/db/schema.ts';
import { api, db, registerUser } from './helpers.ts';

describe('accounts (FR-002)', () => {
  it('adds new accounts to Total Saldo Nyata; zero balance is valid', async () => {
    const u = await registerUser();
    const empty = await (await api('GET', '/accounts', { token: u.accessToken })).json();
    expect(empty).toEqual({ accounts: [], totalBalance: '0.00' });

    const bca = await api('POST', '/accounts', { token: u.accessToken, body: { name: 'BCA', type: 'bank', initialBalance: '1500000.50' } });
    expect(bca.status).toBe(201);
    expect((await bca.json()).account.balance).toBe('1500000.50');
    const cash = await api('POST', '/accounts', { token: u.accessToken, body: { name: 'Tunai', type: 'cash', initialBalance: 0 } });
    expect(cash.status).toBe(201);
    await api('POST', '/accounts', { token: u.accessToken, body: { name: 'GoPay', type: 'ewallet', initialBalance: 0.1 } });

    const list = await (await api('GET', '/accounts', { token: u.accessToken })).json();
    expect(list.accounts).toHaveLength(3);
    expect(list.totalBalance).toBe('1500000.60'); // exact decimal sum, no float drift
  });

  it('validates input and rejects duplicate names per user', async () => {
    const u = await registerUser();
    const post = (body: unknown) => api('POST', '/accounts', { token: u.accessToken, body });
    expect((await post({ name: 'BCA', type: 'bank', initialBalance: -1 })).status).toBe(400);
    expect((await post({ name: 'BCA', type: 'crypto', initialBalance: 0 })).status).toBe(400);
    expect((await post({ name: '  ', type: 'bank', initialBalance: 0 })).status).toBe(400);
    expect((await post({ name: 'BCA', type: 'bank', initialBalance: 0 })).status).toBe(201);
    const dup = await post({ name: 'BCA', type: 'ewallet', initialBalance: 0 });
    expect(dup.status).toBe(409);

    const other = await registerUser(); // another user may reuse the name
    expect((await api('POST', '/accounts', { token: other.accessToken, body: { name: 'BCA', type: 'bank', initialBalance: 0 } })).status).toBe(201);
  });

  it('archives an account and excludes it from the total', async () => {
    const u = await registerUser();
    const { account } = await (await api('POST', '/accounts', { token: u.accessToken, body: { name: 'Jago', type: 'bank', initialBalance: 50000 } })).json();
    const res = await api('PATCH', `/accounts/${account.id}`, { token: u.accessToken, body: { isArchived: true } });
    expect(res.status).toBe(200);
    expect((await res.json()).account.isArchived).toBe(true);
    const list = await (await api('GET', '/accounts', { token: u.accessToken })).json();
    expect(list.totalBalance).toBe('0.00');
    expect(list.accounts).toHaveLength(1);
  });

  it('deletes an unused account but blocks deleting one with history', async () => {
    const u = await registerUser();
    const mk = async (name: string) =>
      (await (await api('POST', '/accounts', { token: u.accessToken, body: { name, type: 'bank', initialBalance: 0 } })).json()).account;
    const unused = await mk('Kosong');
    const used = await mk('Dipakai');
    await db.insert(transactions).values({ userId: u.user.id, accountId: used.id, type: 'expense', amount: '10000.00', transactedAt: new Date() });

    expect((await api('DELETE', `/accounts/${unused.id}`, { token: u.accessToken })).status).toBe(204);
    const blocked = await api('DELETE', `/accounts/${used.id}`, { token: u.accessToken });
    expect(blocked.status).toBe(409);
    expect((await blocked.json()).error.code).toBe('IN_USE');
  });

  it("isolates users: another user's account is invisible and untouchable", async () => {
    const owner = await registerUser();
    const intruder = await registerUser();
    const { account } = await (await api('POST', '/accounts', { token: owner.accessToken, body: { name: 'Rahasia', type: 'bank', initialBalance: 999 } })).json();

    const list = await (await api('GET', '/accounts', { token: intruder.accessToken })).json();
    expect(list.accounts).toEqual([]);
    expect((await api('PATCH', `/accounts/${account.id}`, { token: intruder.accessToken, body: { name: 'Dicuri' } })).status).toBe(404);
    expect((await api('DELETE', `/accounts/${account.id}`, { token: intruder.accessToken })).status).toBe(404);

    const mine = await (await api('GET', '/accounts', { token: owner.accessToken })).json();
    expect(mine.accounts[0].name).toBe('Rahasia');
  });
});

describe('categories (FR-002, daftar sistem read-only)', () => {
  it('lists the 14 system categories and filters by type', async () => {
    const u = await registerUser();
    const all = await (await api('GET', '/categories', { token: u.accessToken })).json();
    expect(all.categories).toHaveLength(14);
    const income = await (await api('GET', '/categories?type=income', { token: u.accessToken })).json();
    expect(income.categories.map((k: { name: string }) => k.name)).toEqual(['Uang Saku', 'Gaji & Freelance', 'Hadiah & Bonus', 'Cashback & Refund', 'Lainnya']);
    const expense = await (await api('GET', '/categories?type=expense', { token: u.accessToken })).json();
    expect(expense.categories.map((k: { icon: string }) => k.icon)).toEqual([
      'makan', 'transportasi', 'kos', 'belanja', 'hiburan', 'pendidikan', 'kesehatan', 'admin', 'lainnya',
    ]);
    expect(all.categories.every((k: { isDefault: boolean }) => k.isDefault)).toBe(true);
  });

  it('closes create, rename and delete with 403 CATEGORY_MANAGED_BY_SYSTEM', async () => {
    const u = await registerUser();
    const { categories: own } = await (await api('GET', '/categories', { token: u.accessToken })).json();
    const attempts = [
      api('POST', '/categories', { token: u.accessToken, body: { name: 'Langganan', type: 'expense' } }),
      api('PATCH', `/categories/${own[0].id}`, { token: u.accessToken, body: { name: 'Makan' } }),
      api('DELETE', `/categories/${own[1].id}`, { token: u.accessToken }),
    ];
    for (const res of await Promise.all(attempts)) {
      expect(res.status).toBe(403);
      const { error } = await res.json();
      expect(error).toMatchObject({ code: 'CATEGORY_MANAGED_BY_SYSTEM', title: 'Kategori dikelola sistem' });
    }
    const after = await (await api('GET', '/categories', { token: u.accessToken })).json();
    expect(after.categories).toHaveLength(14);
    expect(after.categories[0].name).toBe(own[0].name);
  });

  it('needs a signed-in user, even to be told no', async () => {
    expect((await api('POST', '/categories', { body: { name: 'X', type: 'expense' } })).status).toBe(401);
  });

  it('keeps a legacy custom category readable and usable by the history that already points to it', async () => {
    const u = await registerUser();
    const [{ id }] = await db.insert(categories).values({ userId: u.user.id, name: 'Langganan', type: 'expense', icon: 'lainnya' }).$returningId();
    const { account } = await (await api('POST', '/accounts', { token: u.accessToken, body: { name: 'BCA', type: 'bank', initialBalance: 100000 } })).json();
    const res = await api('POST', '/transactions', { token: u.accessToken, body: { type: 'expense', amount: 25000, accountId: account.id, categoryId: id } });
    expect(res.status).toBe(201);
    const list = await (await api('GET', '/categories?type=expense', { token: u.accessToken })).json();
    expect(list.categories.find((k: { id: number }) => k.id === id)).toMatchObject({ name: 'Langganan', isDefault: false });
  });

  it("isolates users: another user's categories are never listed", async () => {
    const owner = await registerUser();
    const intruder = await registerUser();
    const { categories: own } = await (await api('GET', '/categories', { token: owner.accessToken })).json();
    const theirs = await (await api('GET', '/categories', { token: intruder.accessToken })).json();
    const ownIds = new Set(own.map((k: { id: number }) => k.id));
    expect(theirs.categories.some((k: { id: number }) => ownIds.has(k.id))).toBe(false);
  });
});