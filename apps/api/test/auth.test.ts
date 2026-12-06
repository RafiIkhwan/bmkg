import { eq } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { categories, inviteCodes, users } from '../src/db/schema.ts';
import { api, createInvite, db, registerUser, uid } from './helpers.ts';

const signup = (inviteCode: string, email = `user-${uid()}@test.bmkg`, password = 'rahasia123') =>
  api('POST', '/auth/register', { body: { inviteCode, name: 'Rina', email, password } });

const usedCount = async (code: string) =>
  (await db.select().from(inviteCodes).where(eq(inviteCodes.code, code)))[0].usedCount;

describe('POST /auth/register', () => {
  it('creates the user, consumes the invite and seeds default categories', async () => {
    const code = await createInvite({ maxUses: 2 });
    const res = await signup(code, `Rina.${uid()}@Test.BMKG`);
    expect(res.status).toBe(201);
    const body = await res.json();
    expect(body.accessToken).toBeTruthy();
    expect(body.refreshToken).toBeTruthy();
    expect(body.user.email).toMatch(/^rina\..+@test\.bmkg$/); // normalised to lowercase

    expect(await usedCount(code)).toBe(1);
    const cats = await db.select().from(categories).where(eq(categories.userId, body.user.id));
    expect(cats.filter((k) => k.type === 'expense').length).toBeGreaterThanOrEqual(8);
    expect(cats.filter((k) => k.type === 'income')).toHaveLength(5); // incl. Cashback & Refund
    expect(cats.filter((k) => k.type === 'expense')).toHaveLength(9);
    expect(cats.every((k) => k.isDefault)).toBe(true);
  });

  it.each([
    ['unknown', async () => 'NOPE-' + uid(), 'INVITE_INVALID'],
    ['expired', () => createInvite({ expiresAt: new Date(Date.now() - 1000) }), 'INVITE_EXPIRED'],
    ['exhausted', () => createInvite({ maxUses: 1, usedCount: 1 }), 'INVITE_EXHAUSTED'],
  ])('rejects an %s invite with 400 and creates no account', async (_label, makeCode, code) => {
    const email = `user-${uid()}@test.bmkg`;
    const res = await signup(await makeCode(), email);
    expect(res.status).toBe(400);
    expect((await res.json()).error.code).toBe(code);
    expect(await db.select().from(users).where(eq(users.email, email))).toHaveLength(0);
  });

  it('returns 409 for a registered email and does not consume the invite', async () => {
    const existing = await registerUser();
    const code = await createInvite();
    const res = await signup(code, existing.email);
    expect(res.status).toBe(409);
    expect((await res.json()).error.code).toBe('EMAIL_TAKEN');
    expect(await usedCount(code)).toBe(0);
  });

  it('validates email and password length', async () => {
    const code = await createInvite();
    expect((await signup(code, 'not-an-email')).status).toBe(400);
    const res = await signup(code, undefined, 'short');
    expect(res.status).toBe(400);
    expect((await res.json()).error.message).toMatch(/minimal 8/);
  });
});

describe('login, refresh, logout', () => {
  it('logs in with correct credentials and rejects wrong ones', async () => {
    const u = await registerUser();
    const ok = await api('POST', '/auth/login', { body: { email: u.email.toUpperCase(), password: u.password } });
    expect(ok.status).toBe(200);
    const bad = await api('POST', '/auth/login', { body: { email: u.email, password: 'salah-sekali' } });
    expect(bad.status).toBe(401);
    const ghost = await api('POST', '/auth/login', { body: { email: `ghost-${uid()}@test.bmkg`, password: 'x' } });
    expect(ghost.status).toBe(401);
  });

  it('rotates refresh tokens: the old one stops working', async () => {
    const u = await registerUser();
    const res = await api('POST', '/auth/refresh', { body: { refreshToken: u.refreshToken } });
    expect(res.status).toBe(200);
    const next = await res.json();
    expect((await api('GET', '/auth/me', { token: next.accessToken })).status).toBe(200);
    expect((await api('POST', '/auth/refresh', { body: { refreshToken: u.refreshToken } })).status).toBe(401);
  });

  it('logout revokes the session and its access token', async () => {
    const u = await registerUser();
    expect((await api('POST', '/auth/logout', { body: { refreshToken: u.refreshToken } })).status).toBe(204);
    expect((await api('GET', '/auth/me', { token: u.accessToken })).status).toBe(401);
  });

  it('rejects requests without or with a forged token', async () => {
    expect((await api('GET', '/accounts')).status).toBe(401);
    expect((await api('GET', '/accounts', { token: 'abc.def.ghi' })).status).toBe(401);
  });
});

describe('POST /auth/change-password', () => {
  it('rejects a wrong old password', async () => {
    const u = await registerUser();
    const res = await api('POST', '/auth/change-password', {
      token: u.accessToken,
      body: { oldPassword: 'bukan-ini', newPassword: 'barubaru123' },
    });
    expect(res.status).toBe(400);
    expect((await res.json()).error.code).toBe('WRONG_PASSWORD');
  });

  it('updates the password and signs out other devices only', async () => {
    const phone = await registerUser();
    const tabletRes = await api('POST', '/auth/login', { body: { email: phone.email, password: phone.password } });
    const tablet = await tabletRes.json();

    const res = await api('POST', '/auth/change-password', {
      token: phone.accessToken,
      body: { oldPassword: phone.password, newPassword: 'barubaru123' },
    });
    expect(res.status).toBe(204);

    expect((await api('GET', '/auth/me', { token: phone.accessToken })).status).toBe(200);
    expect((await api('GET', '/auth/me', { token: tablet.accessToken })).status).toBe(401);
    expect((await api('POST', '/auth/refresh', { body: { refreshToken: tablet.refreshToken } })).status).toBe(401);
    expect((await api('POST', '/auth/login', { body: { email: phone.email, password: phone.password } })).status).toBe(401);
    expect((await api('POST', '/auth/login', { body: { email: phone.email, password: 'barubaru123' } })).status).toBe(200);
  });
});

describe('PATCH /auth/me (profile editing)', () => {
  it('updates name without requiring currentPassword and requires currentPassword for email changes', async () => {
    const u = await registerUser();
    const renamed = await api('PATCH', '/auth/me', { token: u.accessToken, body: { name: 'Admin Baru' } });
    expect(renamed.status).toBe(200);
    expect((await renamed.json()).user).toMatchObject({ id: u.user.id, name: 'Admin Baru', email: u.email });

    const missingPass = await api('PATCH', '/auth/me', { token: u.accessToken, body: { email: `next-${uid()}@test.bmkg` } });
    expect(missingPass.status).toBe(400);
    expect((await missingPass.json()).error).toMatchObject({ code: 'WRONG_PASSWORD', field: 'currentPassword' });

    const newEmail = `next-${uid()}@test.bmkg`;
    const changed = await api('PATCH', '/auth/me', {
      token: u.accessToken,
      body: { name: 'Owner BMKG', email: newEmail.toUpperCase(), currentPassword: u.password },
    });
    expect(changed.status).toBe(200);
    expect((await changed.json()).user).toMatchObject({ name: 'Owner BMKG', email: newEmail });

    expect((await api('POST', '/auth/login', { body: { email: newEmail, password: u.password } })).status).toBe(200);
  });

  it('returns 409 EMAIL_TAKEN when changing to an already registered email', async () => {
    const first = await registerUser();
    const second = await registerUser();
    const res = await api('PATCH', '/auth/me', {
      token: first.accessToken,
      body: { email: second.email, currentPassword: first.password },
    });
    expect(res.status).toBe(409);
    expect((await res.json()).error).toMatchObject({ code: 'EMAIL_TAKEN', field: 'email' });
  });
});
