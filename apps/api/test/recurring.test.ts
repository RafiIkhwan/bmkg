import { asc, eq } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { inboxItems, recurringRules, transactions } from '../src/db/schema.ts';
import { addDays, jakartaDate, nextOccurrence } from '../src/lib/calendar.ts';
import { runDueRecurring } from '../src/routes/recurring.ts';
import { api, db, registerUser } from './helpers.ts';

async function setup() {
  const u = await registerUser();
  const call = async (method: string, path: string, body?: unknown) => {
    const res = await api(method, path, { token: u.accessToken, body });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  };
  const account = async (name: string, initialBalance = '1000000.00') =>
    (await call('POST', '/accounts', { name, type: 'bank', initialBalance })).body.account.id as number;
  const { body } = await call('GET', '/categories');
  const cat = (name: string, type: string) =>
    (body.categories as { id: number; name: string; type: string }[]).find((k) => k.name === name && k.type === type)!.id;
  const balance = async (accountId: number) =>
    ((await call('GET', '/accounts')).body.accounts as { id: number; balance: string }[]).find((a) => a.id === accountId)!.balance;
  const rule = async (b: Record<string, unknown>) => {
    const res = await call('POST', '/recurring', b);
    if (res.status !== 201) throw new Error(`create failed: ${JSON.stringify(res.body)}`);
    return res.body.rule as { id: number; nextRunDate: string; anchorDay: number; isActive: boolean };
  };
  return { u, call, account, cat, balance, rule };
}

const today = () => jakartaDate(new Date());
// Midnight at the start of a Jakarta date, i.e. the moment the scheduler would see that day.
const onJakartaDay = (date: string) => new Date(`${date}T00:05:00+07:00`);
const inboxOf = (ruleId: number) =>
  db.select().from(inboxItems).where(eq(inboxItems.recurringRuleId, ruleId)).orderBy(asc(inboxItems.occurrenceDate));
const recurringTxOf = (userId: number) =>
  db.select().from(transactions).where(eq(transactions.userId, userId)).orderBy(asc(transactions.transactedAt));
const jakartaDay = (d: Date) => jakartaDate(d);

describe('recurring CRUD (FR-008)', () => {
  it('a monthly Inbox schedule starting today queues one pending candidate and shows the next due date', async () => {
    const { u, rule, account, cat, balance, call } = await setup();
    const bca = await account('BCA');
    const r = await rule({ type: 'expense', amount: '1200000', accountId: bca, categoryId: cat('Kos & Tagihan', 'expense'), note: 'Uang Kos', frequency: 'monthly', startDate: today(), executionMode: 'inbox' });
    expect(r).toMatchObject({ isActive: true, anchorDay: Number(today().slice(8)), nextRunDate: nextOccurrence(today(), 'monthly', Number(today().slice(8))) });

    const items = await inboxOf(r.id);
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({ userId: u.user.id, source: 'recurring', status: 'pending', suggestedType: 'expense', suggestedAmount: '1200000.00', suggestedNote: 'Uang Kos', suggestedAccountId: bca, occurrenceDate: today() });
    expect(await balance(bca)).toBe('1000000.00'); // Inbox mode never touches the balance

    const list = await call('GET', '/recurring');
    expect(list.body.rules).toHaveLength(1);
    expect(list.body.rules[0]).toMatchObject({ id: r.id, note: 'Uang Kos', amount: '1200000.00', executionMode: 'inbox', frequency: 'monthly' });
  });

  it('an "auto" schedule starting today records the transaction and moves the balance', async () => {
    const { u, rule, account, cat, balance } = await setup();
    const bca = await account('BCA', '100000.00');
    const r = await rule({ type: 'income', amount: '1500000', accountId: bca, categoryId: cat('Uang Saku', 'income'), note: 'Uang Saku', frequency: 'daily', startDate: today(), executionMode: 'auto' });
    expect(r.nextRunDate).toBe(addDays(today(), 1));
    expect(await balance(bca)).toBe('1600000.00');
    const txs = await recurringTxOf(u.user.id);
    expect(txs).toHaveLength(1);
    expect(txs[0]).toMatchObject({ type: 'income', amount: '1500000.00', source: 'recurring', note: 'Uang Saku' });
    expect(jakartaDay(txs[0].transactedAt)).toBe(today());
    expect(await inboxOf(r.id)).toHaveLength(0);
  });

  it('validates amount, dates, references and ownership', async () => {
    const a = await setup();
    const b = await setup();
    const bca = await a.account('BCA');
    const base = { type: 'expense', amount: '50000', accountId: bca, categoryId: a.cat('Hiburan', 'expense'), note: 'Musik', frequency: 'monthly', startDate: addDays(today(), 1), executionMode: 'inbox' };
    const post = (over: Record<string, unknown>) => a.call('POST', '/recurring', { ...base, ...over });

    expect((await post({ amount: '0' })).body.error.message).toBe('Nominal harus lebih dari 0.');
    expect((await post({ amount: '-5' })).status).toBe(400);
    expect((await post({ startDate: addDays(today(), -1) })).body.error.message).toBe('Tanggal mulai tidak boleh sebelum hari ini.');
    expect((await post({ startDate: '2027-02-30' })).status).toBe(400);
    expect((await post({ frequency: 'yearly' })).status).toBe(400);
    expect((await post({ executionMode: 'later' })).status).toBe(400);
    expect((await post({ note: '  ' })).status).toBe(400);
    expect((await post({ categoryId: a.cat('Uang Saku', 'income') })).body.error.code).toBe('INVALID_CATEGORY');

    // Another user's account or category is "not found", never usable.
    const theirs = await b.account('Milik B');
    expect((await post({ accountId: theirs })).body.error.code).toBe('INVALID_ACCOUNT');
    expect((await post({ categoryId: b.cat('Hiburan', 'expense') })).body.error.code).toBe('INVALID_CATEGORY');

    // Archived references cannot be picked for a new schedule.
    const old = await a.account('Lama');
    await a.call('PATCH', `/accounts/${old}`, { isArchived: true });
    expect((await post({ accountId: old })).body.error.message).toBe('Akun Lama sudah diarsipkan.');

    expect((await post({})).status).toBe(201);
  });

  it("isolates users: no listing, editing or deleting someone else's schedule", async () => {
    const a = await setup();
    const b = await setup();
    const r = await a.rule({ type: 'expense', amount: '150000', accountId: await a.account('Jago'), categoryId: a.cat('Kos & Tagihan', 'expense'), note: 'Internet', frequency: 'monthly', startDate: addDays(today(), 3), executionMode: 'inbox' });
    expect((await b.call('GET', '/recurring')).body.rules).toEqual([]);
    expect((await b.call('PATCH', `/recurring/${r.id}`, { isActive: false })).status).toBe(404);
    expect((await b.call('DELETE', `/recurring/${r.id}`)).status).toBe(404);
    expect((await a.call('GET', '/recurring')).body.rules[0]).toMatchObject({ id: r.id, isActive: true });
    expect((await api('GET', '/recurring')).status).toBe(401);
  });

  it('editing the start date moves the anchor day and next due date', async () => {
    const { rule, call, account, cat } = await setup();
    const r = await rule({ type: 'expense', amount: '150000', accountId: await account('Jago'), categoryId: cat('Kos & Tagihan', 'expense'), note: 'Internet', frequency: 'monthly', startDate: addDays(today(), 3), executionMode: 'inbox' });
    const res = await call('PATCH', `/recurring/${r.id}`, { startDate: '2030-01-31', amount: '175000', executionMode: 'auto' });
    expect(res).toMatchObject({ status: 200, body: { rule: { anchorDay: 31, nextRunDate: '2030-01-31', amount: '175000.00', executionMode: 'auto' } } });
    expect((await call('PATCH', `/recurring/${r.id}`, {})).status).toBe(400);
    expect((await call('PATCH', `/recurring/${r.id}`, { type: 'income' })).body.error.code).toBe('INVALID_CATEGORY');
  });
});

describe('recurring scheduler (FR-008)', () => {
  it('monthly on the 31st catches up missed cycles on the last day of short months, exactly once', async () => {
    const { u, rule, account, cat, balance, call } = await setup();
    const bca = await account('BCA', '1000000.00');
    const r = await rule({ type: 'expense', amount: '100000', accountId: bca, categoryId: cat('Kos & Tagihan', 'expense'), note: 'Kos', frequency: 'monthly', startDate: '2028-01-31', executionMode: 'auto' });
    expect(r).toMatchObject({ anchorDay: 31, nextRunDate: '2028-01-31' });

    // Server was down from January until 1 May: every missed cycle runs once, in order.
    expect(await runDueRecurring(db, onJakartaDay('2028-05-01'), r.id)).toBe(4);
    const txs = await recurringTxOf(u.user.id);
    expect(txs.map((t) => jakartaDay(t.transactedAt))).toEqual(['2028-01-31', '2028-02-29', '2028-03-31', '2028-04-30']);
    expect(txs.every((t) => t.source === 'recurring' && t.amount === '100000.00')).toBe(true);
    expect(await balance(bca)).toBe('600000.00');

    // Running again the same day, or twice at once later, never duplicates a cycle.
    expect(await runDueRecurring(db, onJakartaDay('2028-05-01'), r.id)).toBe(0);
    const ran = await Promise.all([runDueRecurring(db, onJakartaDay('2028-08-01'), r.id), runDueRecurring(db, onJakartaDay('2028-08-01'), r.id)]);
    expect(ran[0] + ran[1]).toBe(3);
    expect((await recurringTxOf(u.user.id)).map((t) => jakartaDay(t.transactedAt)).slice(4)).toEqual(['2028-05-31', '2028-06-30', '2028-07-31']);
    expect(await balance(bca)).toBe('300000.00');
    expect((await call('GET', '/recurring')).body.rules[0].nextRunDate).toBe('2028-08-31');
  });

  it('weekly Inbox catch-up creates one pending candidate per cycle, even with concurrent runners', async () => {
    const { rule, account, cat, balance } = await setup();
    const jago = await account('Jago', '500000.00');
    const r = await rule({ type: 'expense', amount: '55000', accountId: jago, categoryId: cat('Hiburan', 'expense'), note: 'Langganan Musik', frequency: 'weekly', startDate: '2028-01-03', executionMode: 'inbox' });
    const ran = await Promise.all([1, 2, 3].map(() => runDueRecurring(db, onJakartaDay('2028-01-24'), r.id)));
    expect(ran.reduce((s, n) => s + n, 0)).toBe(4);
    const items = await inboxOf(r.id);
    expect(items.map((i) => i.occurrenceDate)).toEqual(['2028-01-03', '2028-01-10', '2028-01-17', '2028-01-24']);
    expect(items.every((i) => i.status === 'pending' && i.source === 'recurring')).toBe(true);
    expect(await balance(jago)).toBe('500000.00');
  });

  it('daily runs every day, and an archived account sends "auto" cycles to the Inbox instead of losing them', async () => {
    const { u, rule, account, cat, balance, call } = await setup();
    const cash = await account('Dompet', '200000.00');
    const r = await rule({ type: 'expense', amount: '15000', accountId: cash, categoryId: cat('Makan & Minum', 'expense'), note: 'Makan siang', frequency: 'daily', startDate: '2028-03-01', executionMode: 'auto' });
    expect(await runDueRecurring(db, onJakartaDay('2028-03-03'), r.id)).toBe(3);
    expect(await balance(cash)).toBe('155000.00');

    await call('PATCH', `/accounts/${cash}`, { isArchived: true });
    expect(await runDueRecurring(db, onJakartaDay('2028-03-05'), r.id)).toBe(2);
    expect(await recurringTxOf(u.user.id)).toHaveLength(3);
    expect((await inboxOf(r.id)).map((i) => i.occurrenceDate)).toEqual(['2028-03-04', '2028-03-05']);
    expect(await balance(cash)).toBe('155000.00');
  });

  it('a paused schedule creates nothing; resuming skips the cycles that fell inside the pause', async () => {
    const { rule, call, account, cat } = await setup();
    const r = await rule({ type: 'expense', amount: '150000', accountId: await account('Jago'), categoryId: cat('Kos & Tagihan', 'expense'), note: 'Internet', frequency: 'weekly', startDate: addDays(today(), 1), executionMode: 'inbox' });
    const paused = await call('PATCH', `/recurring/${r.id}`, { isActive: false });
    expect(paused.body.rule.isActive).toBe(false);
    expect(await runDueRecurring(db, onJakartaDay(addDays(today(), 30)), r.id)).toBe(0);
    expect(await inboxOf(r.id)).toHaveLength(0);

    // Simulate a long pause: two cycles have passed by the time the user resumes.
    await db.update(recurringRules).set({ nextRunDate: addDays(today(), -14) }).where(eq(recurringRules.id, r.id));
    const resumed = await call('PATCH', `/recurring/${r.id}`, { isActive: true });
    expect(resumed.body.rule).toMatchObject({ isActive: true, nextRunDate: addDays(today(), 7) });
    // Only today's cycle ran; the two inside the pause were skipped.
    expect((await inboxOf(r.id)).map((i) => i.occurrenceDate)).toEqual([today()]);
  });

  it('deleting a schedule stops future cycles but keeps past transactions and Inbox data', async () => {
    const { u, rule, call, account, cat } = await setup();
    const bca = await account('BCA');
    const auto = await rule({ type: 'income', amount: '1500000', accountId: bca, categoryId: cat('Uang Saku', 'income'), note: 'Uang Saku', frequency: 'daily', startDate: today(), executionMode: 'auto' });
    const inbox = await rule({ type: 'expense', amount: '1200000', accountId: bca, categoryId: cat('Kos & Tagihan', 'expense'), note: 'Uang Kos', frequency: 'monthly', startDate: today(), executionMode: 'inbox' });
    const [item] = await inboxOf(inbox.id);

    expect((await call('DELETE', `/recurring/${auto.id}`)).status).toBe(204);
    expect((await call('DELETE', `/recurring/${inbox.id}`)).status).toBe(204);
    expect((await call('DELETE', `/recurring/${inbox.id}`)).status).toBe(404);
    expect((await call('GET', '/recurring')).body.rules).toEqual([]);
    expect(await runDueRecurring(db, onJakartaDay(addDays(today(), 60)), auto.id)).toBe(0);

    expect(await recurringTxOf(u.user.id)).toHaveLength(1);
    const [kept] = await db.select().from(inboxItems).where(eq(inboxItems.id, item.id));
    expect(kept).toMatchObject({ status: 'pending', suggestedNote: 'Uang Kos', recurringRuleId: null });
  });
});
