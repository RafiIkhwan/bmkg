import { eq } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { inboxItems, pocketAccounts, pockets as pocketsTable } from '../src/db/schema.ts';
import { releaseManifestFromEnv, validateReleaseManifest } from '../src/lib/release.ts';
import { api, apiOn, app, appWithConfig, createInvite, db, notificationApp, registerUser } from './helpers.ts';

// Regression tests for the extra Phase 4 iteration after the Wave A review:
// (1) quarantined cross-user allocation rows must agree on every derived surface,
// (2) raw invalid UTF-8 must fail closed at every ingress instead of storing U+FFFD,
// (3) malformed / null / array / scalar / wrong-type bodies share the spec message,
// (4) a lone surrogate anywhere in the release manifest fails closed.

const MALFORMED = 'Format data tidak valid. Periksa isianmu, lalu coba lagi.';
const INVALID_TEXT = 'Teks mengandung karakter yang tidak valid. Hapus karakter itu, lalu coba lagi.';
const enc = new TextEncoder();

type Target = { request(path: string, init?: RequestInit): Response | Promise<Response> };

function rawOn(target: Target, method: string, path: string, token: string | null, body: Uint8Array, contentType = 'application/json') {
  return target.request(path, {
    method,
    headers: { 'Content-Type': contentType, ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body as BodyInit,
  });
}
const raw = (method: string, path: string, token: string | null, body: Uint8Array, contentType?: string) =>
  rawOn(app, method, path, token, body, contentType);

/** JSON bytes with raw (possibly invalid UTF-8) bytes spliced into a string value. */
const jsonWithRaw = (prefix: string, bad: number[], suffix: string) =>
  new Uint8Array([...enc.encode(prefix), ...bad, ...enc.encode(suffix)]);

async function caller(token: string) {
  return async (method: string, path: string, body?: unknown) => {
    const res = await api(method, path, { token, body });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  };
}

describe('quarantined cross-user allocation: every surface agrees on one fixture', () => {
  it('wallet owner free balance is 700000 on accounts, dashboard, summary and every allocate guard', async () => {
    const a = await registerUser();
    const b = await registerUser();
    const callA = await caller(a.accessToken);
    const callB = await caller(b.accessToken);

    const bAccount = (await callB('POST', '/accounts', { name: 'DompetB', type: 'bank', initialBalance: '1000000' })).body.account.id;
    const aGoal = (await callA('POST', '/pockets', {
      name: 'GoalA', kind: 'goal', targetAmount: '1000000', monthlyTarget: '100000',
    })).body.pocket.id;
    const bPocket = (await callB('POST', '/pockets', { name: 'KantongB', kind: 'pocket' })).body.pocket.id;
    // Anomalous row only possible by manual edit: A's goal holds 300000 on B's wallet.
    // Both stored totals also lie; the rows are the only source of truth.
    await db.insert(pocketAccounts).values({ pocketId: aGoal, accountId: bAccount, allocatedAmount: '300000.00' });
    await db.update(pocketsTable).set({ allocatedAmount: '999999.00' }).where(eq(pocketsTable.id, aGoal));
    await db.update(pocketsTable).set({ allocatedAmount: '888888.00' }).where(eq(pocketsTable.id, bPocket));

    // B (wallet owner): accounts, dashboard and pockets summary all read 300000 / 700000.
    const bAccounts = (await callB('GET', '/accounts')).body;
    expect(bAccounts.accounts[0]).toMatchObject({ allocatedAmount: '300000.00', unallocatedAmount: '700000.00' });
    expect(bAccounts.accounts[0].pockets).toEqual([
      { id: -1, name: 'Kantong tidak tersedia', kind: 'pocket', allocatedAmount: '300000.00' },
    ]);
    expect(bAccounts).toMatchObject({ totalBalance: '1000000.00', totalAllocated: '300000.00', totalUnallocated: '700000.00' });
    const bDash = (await callB('GET', '/dashboard/summary')).body;
    expect(bDash).toMatchObject({ totalBalance: '1000000.00', allocated: '300000.00', freeBalance: '700000.00' });
    const bPockets = (await callB('GET', '/pockets')).body;
    expect(bPockets.summary).toMatchObject({ totalBalance: '1000000.00', allocated: '300000.00', freeBalance: '700000.00' });
    expect(bPockets.pockets[0]).toMatchObject({ allocatedAmount: '0.00' }); // desynced cache ignored
    for (const surface of [bAccounts, bDash, bPockets]) expect(JSON.stringify(surface)).not.toContain('GoalA');

    // A (pocket owner): the same row counts unnamed, including the estimate basis.
    const aPockets = (await callA('GET', '/pockets')).body;
    expect(aPockets.pockets[0]).toMatchObject({ allocatedAmount: '300000.00' });
    expect(aPockets.pockets[0].accounts).toEqual([
      { accountId: -1, accountName: 'Dompet tidak tersedia', allocatedAmount: '300000.00' },
    ]);
    expect(aPockets.pockets[0].estimate).toMatchObject({ months: 7 });
    expect(aPockets.summary).toMatchObject({ allocated: '300000.00', freeBalance: '-300000.00' });
    const aDash = (await callA('GET', '/dashboard/summary')).body;
    expect(aDash).toMatchObject({ allocated: '300000.00', freeBalance: '-300000.00' });
    expect(aDash.priorityGoal).toMatchObject({ allocatedAmount: '300000.00' });
    for (const surface of [aPockets, aDash]) expect(JSON.stringify(surface)).not.toContain('DompetB');

    // Every allocate guard for B judges the same 700000 free balance, with no partial write.
    const explicit = await callB('POST', `/pockets/${bPocket}/allocations`, { direction: 'allocate', amount: '800000', accountId: bAccount });
    expect(explicit.body.error).toMatchObject({ code: 'EXCEEDS_ACCOUNT_FREE_BALANCE' });
    expect(explicit.body.error.message).toContain('Rp 700.000');
    const distribution = await callB('POST', `/pockets/${bPocket}/allocations`, { direction: 'allocate', amount: '800000', accountIds: [bAccount] });
    expect(distribution.body.error).toMatchObject({ code: 'EXCEEDS_ACCOUNT_FREE_BALANCE' });
    const legacy = await callB('POST', `/pockets/${bPocket}/allocations`, { direction: 'allocate', amount: '800000' });
    expect(legacy.body.error).toMatchObject({ code: 'EXCEEDS_FREE_BALANCE' });
    expect(legacy.body.error.message).toContain('Rp 700.000');
    const create = await callB('POST', '/pockets', { name: 'BaruB', kind: 'pocket', allocations: [{ accountId: bAccount, amount: '800000' }] });
    expect(create.status).toBe(400);
    const patch = await callB('PATCH', `/pockets/${bPocket}`, { allocations: [{ accountId: bAccount, amount: '800000' }] });
    expect(patch.body.error).toMatchObject({ code: 'EXCEEDS_ACCOUNT_FREE_BALANCE' });
    expect((await callB('GET', '/pockets')).body.pockets).toHaveLength(1); // create rolled back
    expect((await callB('GET', '/dashboard/summary')).body).toMatchObject({ allocated: '300000.00', freeBalance: '700000.00' });

    // Account guards and the quarantined pocket's own guards agree too.
    expect((await callB('PATCH', `/accounts/${bAccount}`, { isArchived: true })).body.error.code).toBe('ACCOUNT_HAS_ALLOCATIONS');
    expect((await callB('DELETE', `/accounts/${bAccount}`)).body.error.code).toBe('ACCOUNT_HAS_ALLOCATIONS');
    expect((await callA('POST', `/pockets/${aGoal}/cash-out`, {})).body.error.code).toBe('ALLOCATION_CONFLICT');
    expect((await callA('PATCH', `/pockets/${aGoal}`, { status: 'archived' })).body.error.code).toBe('ALLOCATION_CONFLICT');
    const csv = await api('GET', '/reports/export.csv', { token: b.accessToken });
    expect(csv.status).toBe(200);
    expect(await csv.text()).not.toContain('GoalA');

    // Allocating exactly the free balance succeeds and every surface moves together.
    const exact = await callB('POST', `/pockets/${bPocket}/allocations`, { direction: 'allocate', amount: '700000', accountId: bAccount });
    expect(exact.status).toBe(201);
    expect((await callB('GET', '/accounts')).body).toMatchObject({ totalAllocated: '1000000.00', totalUnallocated: '0.00' });
    expect((await callB('GET', '/dashboard/summary')).body).toMatchObject({ allocated: '1000000.00', freeBalance: '0.00' });
    expect((await callB('GET', '/pockets')).body.summary).toMatchObject({ allocated: '1000000.00', freeBalance: '0.00' });

    // A balance edit into deficit is reported identically everywhere.
    const edited = await callB('PATCH', `/accounts/${bAccount}/balance`, { balance: '900000' });
    expect(edited.body.account).toMatchObject({ allocatedAmount: '1000000.00', unallocatedAmount: '-100000.00' });
    expect((await callB('GET', '/dashboard/summary')).body).toMatchObject({ freeBalance: '-100000.00' });
    expect((await callB('GET', '/pockets')).body.summary).toMatchObject({ freeBalance: '-100000.00' });
    expect((await callB('GET', '/accounts')).body).toMatchObject({ totalUnallocated: '-100000.00' });

    // Withdrawing B's own rows leaves exactly the quarantined row on every surface.
    const withdrawn = await callB('POST', `/pockets/${bPocket}/allocations`, { direction: 'withdraw', amount: '700000' });
    expect(withdrawn.status).toBe(201);
    expect((await callB('GET', '/accounts')).body).toMatchObject({ totalAllocated: '300000.00', totalUnallocated: '600000.00' });
    expect((await callB('GET', '/dashboard/summary')).body).toMatchObject({ allocated: '300000.00', freeBalance: '600000.00' });
    expect((await callB('GET', '/pockets')).body.summary).toMatchObject({ allocated: '300000.00', freeBalance: '600000.00' });
  });

  it('cash-out of the wallet owner\'s own goal debits only its own rows, quarantine stays counted', async () => {
    const a = await registerUser();
    const b = await registerUser();
    const callA = await caller(a.accessToken);
    const callB = await caller(b.accessToken);
    const bAccount = (await callB('POST', '/accounts', { name: 'DompetB', type: 'bank', initialBalance: '1000000' })).body.account.id;
    const aPocket = (await callA('POST', '/pockets', { name: 'KantongA', kind: 'pocket' })).body.pocket.id;
    await db.insert(pocketAccounts).values({ pocketId: aPocket, accountId: bAccount, allocatedAmount: '300000.00' });
    const bGoal = (await callB('POST', '/pockets', {
      name: 'GoalB', kind: 'goal', targetAmount: '500000', allocations: [{ accountId: bAccount, amount: '200000' }],
    })).body.pocket.id;
    expect((await callB('GET', '/dashboard/summary')).body).toMatchObject({ allocated: '500000.00', freeBalance: '500000.00' });

    const cashOut = await callB('POST', `/pockets/${bGoal}/cash-out`, {});
    expect(cashOut.status).toBe(200);
    expect(cashOut.body.createdTransactionIds).toHaveLength(1);
    // Balance 800000, only the quarantined 300000 remains allocated, on every surface.
    expect((await callB('GET', '/accounts')).body).toMatchObject({ totalBalance: '800000.00', totalAllocated: '300000.00', totalUnallocated: '500000.00' });
    expect((await callB('GET', '/dashboard/summary')).body).toMatchObject({ allocated: '300000.00', freeBalance: '500000.00' });
    expect((await callB('GET', '/pockets')).body.summary).toMatchObject({ allocated: '300000.00', freeBalance: '500000.00' });
  });
});

describe('raw invalid UTF-8 fails closed at every ingress', () => {
  it('JSON bodies: invalid bytes are rejected with the field named and nothing stored', async () => {
    const u = await registerUser();
    const call = await caller(u.accessToken);
    const cases: [string, string, Uint8Array, string][] = [
      ['POST', '/accounts', jsonWithRaw('{"name":"Rusak ', [0xff], '","type":"cash","initialBalance":"0"}'), 'name'],
      ['POST', '/pockets', jsonWithRaw('{"name":"X', [0xc0, 0xaf], '","kind":"pocket"}'), 'name'], // overlong
      ['POST', '/pockets', jsonWithRaw('{"name":"X', [0xe2, 0x82], '","kind":"pocket"}'), 'name'], // truncated
      ['POST', '/pockets', jsonWithRaw('{"name":"X', [0xed, 0xa0, 0x80], '","kind":"pocket"}'), 'name'], // CESU-8 surrogate
      ['POST', '/transactions', jsonWithRaw('{"type":"expense","amount":"1000","accountId":1,"note":"', [0x80], '"}'), 'note'],
      ['PATCH', '/auth/me', jsonWithRaw('{"name":"', [0xff], '"}'), 'name'],
      ['POST', '/recurring', jsonWithRaw('{"type":"expense","amount":"1000","accountId":1,"categoryId":1,"note":"', [0xff], '","frequency":"monthly","startDate":"2999-01-01","executionMode":"inbox"}'), 'note'],
    ];
    for (const [method, path, body, field] of cases) {
      const res = await raw(method, path, u.accessToken, body);
      expect(res.status).toBe(400);
      expect((await res.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field });
    }
    expect((await call('GET', '/accounts')).body.accounts).toEqual([]);
    expect((await call('GET', '/pockets')).body.pockets).toEqual([]);
    expect((await call('GET', '/transactions')).body.transactions).toEqual([]);

    // Cash-out note, and the goal stays unlocked after the rejection.
    const goal = (await call('POST', '/pockets', { name: 'Sepatu', kind: 'goal', targetAmount: '100000' })).body.pocket;
    const cashOut = await raw('POST', `/pockets/${goal.id}/cash-out`, u.accessToken, jsonWithRaw('{"note":"', [0xff], '"}'));
    expect(cashOut.status).toBe(400);
    expect((await cashOut.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'note' });
    expect((await call('GET', '/pockets')).body.pockets[0].lockedAt).toBeNull();

    // Public auth ingress and the notification ingress (when detection is enabled).
    const invite = await createInvite();
    const register = await raw('POST', '/auth/register', null,
      jsonWithRaw(`{"inviteCode":"${invite}","name":"`, [0xff], '","email":"utf8@test.bmkg","password":"rahasia123"}'));
    expect(register.status).toBe(400);
    expect((await register.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'name' });
    const notif = await rawOn(notificationApp, 'POST', '/inbox/notifications', u.accessToken,
      jsonWithRaw('{"packageName":"com.bca","title":"', [0xff], '","text":"Pembayaran Rp 25.000 berhasil."}'));
    expect(notif.status).toBe(400);
    expect((await notif.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'title' });

    // While detection is paused the same bytes are still ignored after auth (spec 13.2),
    // and without auth the answer is still 401, never a body error first.
    const paused = await raw('POST', '/inbox/notifications', u.accessToken, jsonWithRaw('{"title":"', [0xff], '"}'));
    expect(paused.status).toBe(200);
    expect(await paused.json()).toEqual({ status: 'ignored', reason: 'notification_detection_paused' });
    const noAuth = await raw('POST', '/accounts', null, jsonWithRaw('{"name":"', [0xff], '","type":"cash","initialBalance":"0"}'));
    expect(noAuth.status).toBe(401);

    // A non-UTF-8 charset declaration fails closed; utf-8 is ordinary.
    const latin = await raw('POST', '/accounts', u.accessToken,
      enc.encode('{"name":"Latin","type":"cash","initialBalance":"0"}'), 'application/json; charset=iso-8859-1');
    expect(latin.status).toBe(400);
    expect((await latin.json()).error).toMatchObject({ code: 'VALIDATION', message: MALFORMED });
    const utf8 = await raw('POST', '/accounts', u.accessToken,
      enc.encode('{"name":"Dompet \u{1F600} \uFFFD","type":"cash","initialBalance":"0"}'), 'application/json; charset=utf-8');
    expect(utf8.status).toBe(201);
    // Emoji and a legitimately typed U+FFFD are valid text, stored exactly.
    expect((await utf8.json()).account.name).toBe('Dompet \u{1F600} \uFFFD');
  });

  it('OCR multipart and urlencoded: text parts must be strict UTF-8, the photo stays binary', async () => {
    const u = await registerUser();
    const call = await caller(u.accessToken);
    const boundary = '----fixBoundary42';
    const multipart = (parts: Uint8Array[]) =>
      raw('POST', '/inbox/ocr', u.accessToken, new Uint8Array(parts.flatMap((p) => [...p])),
        `multipart/form-data; boundary=${boundary}`);
    const part = (headers: string, body: Uint8Array) =>
      new Uint8Array([...enc.encode(`--${boundary}\r\n${headers}\r\n\r\n`), ...body, ...enc.encode('\r\n')]);
    const end = enc.encode(`--${boundary}--\r\n`);
    const textPart = (body: Uint8Array, extra = '') =>
      part(`Content-Disposition: form-data; name="text"${extra}`, body);

    const badText = await multipart([textPart(jsonWithRaw('Total Rp 25.000 ', [0xff], '')), end]);
    expect(badText.status).toBe(400);
    expect((await badText.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'text' });

    const badExtra = await multipart([
      textPart(enc.encode('Total Rp 25.000')),
      part('Content-Disposition: form-data; name="note"', new Uint8Array([0xff])),
      end,
    ]);
    expect(badExtra.status).toBe(400);
    expect((await badExtra.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'note' });

    const latinCharset = await multipart([
      part('Content-Disposition: form-data; name="text"\r\nContent-Type: text/plain; charset=iso-8859-1',
        new Uint8Array([...enc.encode('Total Rp 25.000 caf'), 0xe9])),
      end,
    ]);
    expect(latinCharset.status).toBe(400);
    expect((await latinCharset.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'text' });

    const badFilename = await multipart([
      textPart(enc.encode('Total Rp 25.000')),
      new Uint8Array([
        ...enc.encode(`--${boundary}\r\nContent-Disposition: form-data; name="image"; filename="struk`),
        0xff,
        ...enc.encode('.jpg"\r\nContent-Type: image/jpeg\r\n\r\n'),
        0xff, 0xd8, 0xff, 0xe0,
        ...enc.encode('\r\n'),
      ]),
      end,
    ]);
    expect(badFilename.status).toBe(400);
    expect((await badFilename.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT });

    const badUrlencoded = await raw('POST', '/inbox/ocr', u.accessToken,
      enc.encode('text=Total+Rp+25.000+%FF'), 'application/x-www-form-urlencoded');
    expect(badUrlencoded.status).toBe(400);
    expect((await badUrlencoded.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'text' });

    expect((await call('GET', '/inbox')).body.items).toEqual([]); // nothing was stored

    // Valid UTF-8 text with emoji still flows through, as does a valid urlencoded body.
    const ok = await multipart([textPart(enc.encode('Total Rp 25.000 \u{1F600}')), end]);
    expect(ok.status).toBe(201);
    const okUrlencoded = await raw('POST', '/inbox/ocr', u.accessToken,
      enc.encode('text=Total+Rp+30.000'), 'application/x-www-form-urlencoded');
    expect(okUrlencoded.status).toBe(201);
  });

  it('query and path percent-encoding must be valid UTF-8', async () => {
    const u = await registerUser();
    const q = await app.request('/transactions?q=%FF', { headers: { Authorization: `Bearer ${u.accessToken}` } });
    expect(q.status).toBe(400);
    expect((await q.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'q' });
    const okQ = await app.request('/transactions?q=%F0%9F%98%80', { headers: { Authorization: `Bearer ${u.accessToken}` } });
    expect(okQ.status).toBe(200);
    const param = await app.request('/transactions/%FF', { headers: { Authorization: `Bearer ${u.accessToken}` } });
    expect(param.status).toBe(400);
    expect((await param.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT });
    const platform = await app.request('/app/version?platform=%FF');
    expect(platform.status).toBe(400);
    expect((await platform.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'platform' });
  });
});

describe('malformed, null, array, scalar and wrong-type bodies share the spec message', () => {
  it('every JSON route class answers the exact spec message, never English Zod text', async () => {
    const u = await registerUser();
    const call = await caller(u.accessToken);
    const account = (await call('POST', '/accounts', { name: 'BCA', type: 'bank', initialBalance: '100000' })).body.account.id;
    const goal = (await call('POST', '/pockets', { name: 'Goal', kind: 'goal', targetAmount: '100000' })).body.pocket.id;

    const routes: [Target, string, string, string | null][] = [
      [app, 'POST', '/accounts', u.accessToken],
      [app, 'POST', '/pockets', u.accessToken],
      [app, 'POST', '/transactions', u.accessToken],
      [app, 'POST', '/recurring', u.accessToken],
      [app, 'PATCH', `/accounts/${account}/balance`, u.accessToken],
      [app, 'POST', `/pockets/${goal}/allocations`, u.accessToken],
      [app, 'POST', `/pockets/${goal}/cash-out`, u.accessToken],
      [app, 'POST', '/auth/login', null],
      [notificationApp, 'POST', '/inbox/notifications', u.accessToken],
    ];
    for (const [target, method, path, token] of routes) {
      for (const body of ['{rusak', 'null', '[]', '"teks"', '123', 'true']) {
        const res = await rawOn(target, method, path, token, enc.encode(body));
        expect(res.status).toBe(400);
        const { error } = await res.json();
        expect(error).toMatchObject({ code: 'VALIDATION', title: 'Data belum benar', message: MALFORMED });
        expect(JSON.stringify(error)).not.toMatch(/Invalid|expected|received/);
      }
    }
    // Empty and whitespace-only bodies are malformed too, except cash-out where the
    // whole body is optional (empty and {} both succeed, checked on a fresh goal).
    for (const body of ['', '   ']) {
      const res = await raw('POST', '/accounts', u.accessToken, enc.encode(body));
      expect(res.status).toBe(400);
      expect((await res.json()).error.message).toBe(MALFORMED);
    }
    expect((await call('GET', '/pockets')).body.pockets[0].lockedAt).toBeNull(); // cash-out rejects wrote nothing
    const emptyGoal = (await call('POST', '/pockets', { name: 'Kosong', kind: 'goal', targetAmount: '1000' })).body.pocket.id;
    const emptyCashOut = await raw('POST', `/pockets/${emptyGoal}/cash-out`, u.accessToken, enc.encode(''));
    expect(emptyCashOut.status).toBe(200);

    // Wrong-typed fields name the field and use the same spec message.
    const wrongType: [string, string, string, string][] = [
      ['POST', '/accounts', '{"name":123,"type":"cash","initialBalance":"0"}', 'name'],
      ['POST', '/accounts', '{"name":"X","type":"cash","initialBalance":true}', 'initialBalance'],
      ['POST', '/pockets', '{"name":"X","kind":"pocket","allocations":"x"}', 'allocations'],
      ['POST', '/pockets', '{"name":"X","kind":"pocket","allocations":[null]}', 'allocations.0'],
      ['POST', `/pockets/${goal}/cash-out`, '{"note":123}', 'note'],
      ['POST', `/pockets/${goal}/cash-out`, '{"categoryId":"x"}', 'categoryId'],
      ['POST', '/transactions', '{"type":"expense","amount":"1000","accountId":"x"}', 'accountId'],
    ];
    for (const [method, path, body, field] of wrongType) {
      const res = await raw(method, path, u.accessToken, enc.encode(body));
      expect(res.status).toBe(400);
      const { error } = await res.json();
      expect(error).toMatchObject({ code: 'VALIDATION', message: MALFORMED, field });
      expect(JSON.stringify(error)).not.toMatch(/Invalid|expected|received/);
    }

    // Query and param wrong types follow the same contract.
    const badLimit = await app.request('/transactions?limit=abc', { headers: { Authorization: `Bearer ${u.accessToken}` } });
    expect(badLimit.status).toBe(400);
    expect((await badLimit.json()).error).toMatchObject({ code: 'VALIDATION', message: MALFORMED, field: 'limit' });
    const badId = await app.request('/transactions/abc', { headers: { Authorization: `Bearer ${u.accessToken}` } });
    expect(badId.status).toBe(400);
    expect((await badId.json()).error).toMatchObject({ code: 'VALIDATION', message: MALFORMED, field: 'id' });
  });
});

describe('release manifest lone surrogates fail closed', () => {
  const manifest = {
    latestVersion: '1.0.1',
    latestBuildNumber: 2,
    minSupportedVersion: '1.0.0',
    downloadUrl: 'https://unduh.example.test/bmkg.apk',
    sha256: 'a'.repeat(64),
    changelog: ['Kantong multi-dompet'],
    forceUpdate: false,
    allowedHosts: ['unduh.example.test'],
  };
  const lone = 'Rusak \uD800';

  it('a surrogate in any manifest text field is a 503 without leaking the value', async () => {
    const variants = [
      { ...manifest, changelog: [lone] },
      { ...manifest, changelog: ['Bagus', lone] },
      { ...manifest, downloadUrl: `https://unduh.example.test/bmkg${lone}.apk` },
      { ...manifest, allowedHosts: [`unduh${lone}.example.test`] },
      { ...manifest, latestVersion: `1.0.1${lone}` },
      { ...manifest, minSupportedVersion: `1.0.0${lone}` },
      { ...manifest, sha256: `${'a'.repeat(63)}\uD800` },
    ];
    for (const variant of variants) {
      expect(validateReleaseManifest(variant)).toBeNull();
      const res = await apiOn(appWithConfig({ releaseManifest: variant }), 'GET', '/app/version');
      expect(res.status).toBe(503);
      const text = await res.text();
      expect(JSON.parse(text).error).toMatchObject({ code: 'APP_VERSION_NOT_CONFIGURED' });
      expect(text).not.toContain('unduh.example.test');
      expect(text).not.toContain('\\ud800');
    }
  });

  it('env changelog with an escaped lone surrogate refuses to build a manifest', () => {
    const env = {
      APP_RELEASE_LATEST_VERSION: '1.0.1',
      APP_RELEASE_LATEST_BUILD: '2',
      APP_RELEASE_DOWNLOAD_URL: 'https://unduh.example.test/bmkg.apk',
      APP_RELEASE_ALLOWED_HOSTS: 'unduh.example.test',
      APP_RELEASE_APK_SHA256: 'a'.repeat(64),
    };
    expect(() => releaseManifestFromEnv({ ...env, APP_RELEASE_CHANGELOG_JSON: '["Rusak \\ud800"]' })).toThrow();
    expect(() => releaseManifestFromEnv({ ...env, APP_RELEASE_CHANGELOG_JSON: '["Rusak \\udc00"]' })).toThrow();
    const ok = releaseManifestFromEnv({ ...env, APP_RELEASE_CHANGELOG_JSON: '["Baru \\ud83d\\ude00"]' });
    expect(ok?.changelog).toEqual(['Baru \u{1F600}']);
  });

  it('valid emoji and legitimately typed U+FFFD changelog lines are served exactly', async () => {
    const res = await apiOn(
      appWithConfig({ releaseManifest: { ...manifest, changelog: ['Baru \u{1F600}', 'Tanda \uFFFD'] } }),
      'GET',
      '/app/version',
    );
    expect(res.status).toBe(200);
    expect((await res.json()).changelog).toEqual(['Baru \u{1F600}', 'Tanda \uFFFD']);
  });
});

describe('sweep akhir A1-A2: OCR urlencoded raw bytes and rawPayload truncation', () => {
  const storedPayloads = async (userId: number) =>
    (await db.select({ rawPayload: inboxItems.rawPayload }).from(inboxItems).where(eq(inboxItems.userId, userId))).map((r) => r.rawPayload);

  it('A1: raw invalid bytes in urlencoded OCR are 400 and store nothing; raw valid UTF-8 is stored exactly', async () => {
    const u = await registerUser();
    const badRaw = await raw('POST', '/inbox/ocr', u.accessToken,
      jsonWithRaw('text=Total+Rp+25.000+', [0xff], ''), 'application/x-www-form-urlencoded');
    expect(badRaw.status).toBe(400);
    expect((await badRaw.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'text' });

    const truncated = await raw('POST', '/inbox/ocr', u.accessToken,
      jsonWithRaw('text=caf', [0xc3, 0x28], ''), 'application/x-www-form-urlencoded');
    expect(truncated.status).toBe(400);
    expect((await truncated.json()).error).toMatchObject({ code: 'VALIDATION', message: INVALID_TEXT, field: 'text' });

    const latinCharset = await raw('POST', '/inbox/ocr', u.accessToken,
      jsonWithRaw('text=caf', [0xe9], ''), 'application/x-www-form-urlencoded; charset=iso-8859-1');
    expect(latinCharset.status).toBe(400);

    const badOtherField = await raw('POST', '/inbox/ocr', u.accessToken,
      jsonWithRaw('text=Total+Rp+25.000&note=', [0xff], ''), 'application/x-www-form-urlencoded');
    expect(badOtherField.status).toBe(400);
    expect(await storedPayloads(u.user.id)).toEqual([]);

    // Raw (not percent-encoded) valid UTF-8 plus '+' spacing stays accepted, stored exactly.
    const okText = 'Total Rp 25.000 café \u{1F600}';
    const ok = await raw('POST', '/inbox/ocr', u.accessToken,
      enc.encode(`text=${okText.replaceAll(' ', '+')}`), 'application/x-www-form-urlencoded');
    expect(ok.status).toBe(201);
    expect(await storedPayloads(u.user.id)).toEqual([okText]);
  });

  it('A2: rawPayload cut at 5000 units never splits an emoji into U+FFFD', async () => {
    const u = await registerUser();
    const send = async (text: string) => {
      const res = await raw('POST', '/inbox/ocr', u.accessToken,
        enc.encode(`text=${encodeURIComponent(text)}`), 'application/x-www-form-urlencoded');
      expect(res.status).toBe(201);
    };
    await send(`${'a'.repeat(4999)}\u{1F600}tail`);
    await send(`${'b'.repeat(4998)}\u{1F600}tail`);
    await send('Total Rp 25.000 \u{1F600}');
    const payloads = await storedPayloads(u.user.id);
    expect(payloads).toHaveLength(3);
    expect(payloads[0]).toBe('a'.repeat(4999));
    expect(payloads[0]!.isWellFormed()).toBe(true);
    expect(payloads[0]).not.toContain('\uFFFD');
    expect(payloads[1]).toBe(`${'b'.repeat(4998)}\u{1F600}`);
    expect(payloads[1]).toHaveLength(5000);
    expect(payloads[2]).toBe('Total Rp 25.000 \u{1F600}');
  });
});
