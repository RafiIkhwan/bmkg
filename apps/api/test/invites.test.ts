import { eq } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { categories, invitations, users } from '../src/db/schema.ts';
import { api, db, lastMailTo, mailer, makeAdmin, registerUser, tokenFromMail, uid } from './helpers.ts';

const newEmail = () => `invitee-${uid()}@test.bmkg`;
const invite = (adminToken: string, email: string) => api('POST', '/admin/invites', { token: adminToken, body: { email } });
const row = async (email: string) => (await db.select().from(invitations).where(eq(invitations.email, email)))[0];

/** Admin invites [email]; returns the raw token the member would tap in the mail. */
async function invited(adminToken: string, email = newEmail()) {
  expect((await invite(adminToken, email)).status).toBe(201);
  return { email, token: tokenFromMail(await lastMailTo(email)) };
}

describe('admin invitations (SCR-11, FR-001)', () => {
  it('only admins may list, send or revoke', async () => {
    const member = await registerUser();
    expect((await api('GET', '/admin/invites')).status).toBe(401);
    const attempts = [
      api('GET', '/admin/invites', { token: member.accessToken }),
      invite(member.accessToken, newEmail()),
      api('DELETE', '/admin/invites/1', { token: member.accessToken }),
    ];
    for (const res of await Promise.all(attempts)) {
      expect(res.status).toBe(403);
      expect((await res.json()).error.code).toBe('FORBIDDEN');
    }
  });

  it('emails a Magic Link, keeps only the token hash and rejects a second invite for a member', async () => {
    const admin = await makeAdmin();
    const email = newEmail();
    const res = await invite(admin.accessToken, email.toUpperCase());
    expect(res.status).toBe(201);
    const body = await res.json();
    expect(body).toMatchObject({ emailSent: true, invitation: { email, status: 'pending', invitedByName: 'Tester' } });

    const mail = await lastMailTo(email);
    const token = tokenFromMail(mail);
    expect(body.link).toBe(`https://bmkg.test/invite/${token}`);
    expect(mail.subject).toBe('Undangan BMKG: aktifkan akunmu');
    expect(mail.html).toContain(`https://bmkg.test/invite/${token}`);
    expect(mail.text).toContain('Link berlaku 7 hari');

    const stored = await row(email);
    expect(stored.tokenHash).toMatch(/^[0-9a-f]{64}$/);
    expect(JSON.stringify(stored)).not.toContain(token);
    expect(stored.expiresAt.getTime()).toBeGreaterThan(Date.now() + 6.9 * 86_400_000);

    const member = await registerUser();
    const dup = await invite(admin.accessToken, member.email);
    expect(dup.status).toBe(409);
    expect((await dup.json()).error).toMatchObject({ code: 'ALREADY_MEMBER', field: 'email' });
  });

  it('validates the email and still answers when the mail provider is down', async () => {
    const admin = await makeAdmin();
    const bad = await invite(admin.accessToken, 'bukan-email');
    expect(bad.status).toBe(400);
    expect((await bad.json()).error).toMatchObject({ code: 'VALIDATION', field: 'email' });

    mailer.failNext = true;
    const email = newEmail();
    const res = await invite(admin.accessToken, email);
    expect(res.status).toBe(201);
    const body = await res.json();
    expect(body.emailSent).toBe(false);
    expect(body.link).toMatch(/^https:\/\/bmkg\.test\/invite\/[A-Za-z0-9_-]{43}$/);
    expect(mailer.outbox.some((m) => m.to === email)).toBe(false);
  });

  it('inviting again rotates the token: the old link dies and the window restarts', async () => {
    const admin = await makeAdmin();
    const { email, token: first } = await invited(admin.accessToken);
    await db.update(invitations).set({ expiresAt: new Date(Date.now() + 60_000) }).where(eq(invitations.email, email));

    expect((await invite(admin.accessToken, email)).status).toBe(201);
    const second = tokenFromMail(await lastMailTo(email, 2));
    expect(second).not.toBe(first);
    expect((await api('GET', `/auth/invites/verify?token=${first}`)).status).toBe(404);
    expect((await api('GET', `/auth/invites/verify?token=${second}`)).status).toBe(200);
    expect((await row(email)).expiresAt.getTime()).toBeGreaterThan(Date.now() + 6.9 * 86_400_000);

    const list = await (await api('GET', '/admin/invites', { token: admin.accessToken })).json();
    expect(list.invitations.filter((i: { email: string }) => i.email === email)).toHaveLength(1);
  });

  it('lists Menunggu, Kedaluwarsa, Bergabung and Dibatalkan; revoking kills the link', async () => {
    const admin = await makeAdmin();
    const pending = await invited(admin.accessToken);
    const expired = await invited(admin.accessToken);
    const revoked = await invited(admin.accessToken);
    const joined = await invited(admin.accessToken);
    await db.update(invitations).set({ expiresAt: new Date(Date.now() - 1000) }).where(eq(invitations.email, expired.email));
    const revoke = await api('DELETE', `/admin/invites/${(await row(revoked.email)).id}`, { token: admin.accessToken });
    expect(revoke.status).toBe(204);
    expect((await api('POST', '/auth/accept-invite', { body: { token: joined.token, name: 'Dina', password: 'rahasia123' } })).status).toBe(201);

    const { invitations: list } = await (await api('GET', '/admin/invites', { token: admin.accessToken })).json();
    const statusOf = (email: string) => list.find((i: { email: string }) => i.email === email).status;
    expect(statusOf(pending.email)).toBe('pending');
    expect(statusOf(expired.email)).toBe('expired');
    expect(statusOf(revoked.email)).toBe('revoked');
    expect(statusOf(joined.email)).toBe('accepted');

    expect((await api('GET', `/auth/invites/verify?token=${revoked.token}`)).status).toBe(404);
    const joinedId = (await row(joined.email)).id;
    expect((await api('DELETE', `/admin/invites/${joinedId}`, { token: admin.accessToken })).status).toBe(409);
    expect((await api('DELETE', '/admin/invites/999999999', { token: admin.accessToken })).status).toBe(404);
  });
});

describe('email-first entry: check-email, verify, accept (SCR-01)', () => {
  it('check-email answers only active, invited or not_invited and nothing else', async () => {
    const admin = await makeAdmin();
    const member = await registerUser();
    const { email } = await invited(admin.accessToken);
    const status = async (e: string) => {
      const res = await api('POST', '/auth/check-email', { body: { email: e } });
      expect(res.status).toBe(200);
      return res.json();
    };
    expect(await status(member.email)).toEqual({ status: 'active' });
    expect(await status(email.toUpperCase())).toEqual({ status: 'invited' });
    expect(await status(newEmail())).toEqual({ status: 'not_invited' });
    expect((await api('POST', '/auth/check-email', { body: { email: 'nope' } })).status).toBe(400);
  });

  it('verify is read-only: scanners can open the link any number of times', async () => {
    const admin = await makeAdmin();
    const { email, token } = await invited(admin.accessToken);
    for (let i = 0; i < 3; i++) {
      const res = await api('GET', `/auth/invites/verify?token=${token}`);
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ valid: true, email, invitedByName: 'Tester' });
    }
    expect((await row(email)).status).toBe('pending');
    expect((await api('GET', '/auth/invites/verify?token=')).status).toBe(400);
    expect((await api('GET', '/auth/invites/verify?token=bukan-token')).status).toBe(404);
  });

  it('accept creates the account atomically: tokens, 14 system categories, invitation consumed once', async () => {
    const admin = await makeAdmin();
    const { email, token } = await invited(admin.accessToken);
    const res = await api('POST', '/auth/accept-invite', { body: { token, name: 'Dina', password: 'rahasia123' } });
    expect(res.status).toBe(201);
    const session = await res.json();
    expect(session.user).toMatchObject({ name: 'Dina', email, role: 'user' });

    const me = await api('GET', '/auth/me', { token: session.accessToken });
    expect((await me.json()).user.email).toBe(email);
    const cats = await api('GET', '/categories', { token: session.accessToken });
    expect((await cats.json()).categories).toHaveLength(14);
    expect((await api('POST', '/auth/login', { body: { email, password: 'rahasia123' } })).status).toBe(200);

    const stored = await row(email);
    expect(stored.status).toBe('accepted');
    expect(stored.acceptedAt).not.toBeNull();

    const again = await api('POST', '/auth/accept-invite', { body: { token, name: 'Dina', password: 'rahasia123' } });
    expect(again.status).toBe(409);
    expect((await again.json()).error).toMatchObject({ code: 'INVITE_ALREADY_USED', title: 'Akun sudah aktif' });
    expect((await api('GET', `/auth/invites/verify?token=${token}`)).status).toBe(409);
  });

  it('two taps at once create exactly one account', async () => {
    const admin = await makeAdmin();
    const { email, token } = await invited(admin.accessToken);
    const results = await Promise.all(
      [1, 2, 3].map(() => api('POST', '/auth/accept-invite', { body: { token, name: 'Dina', password: 'rahasia123' } })),
    );
    expect(results.map((r) => r.status).sort()).toEqual([201, 409, 409]);
    expect(await db.select({ id: users.id }).from(users).where(eq(users.email, email))).toHaveLength(1);
    const [member] = await db.select({ id: users.id }).from(users).where(eq(users.email, email));
    expect(await db.select({ id: categories.id }).from(categories).where(eq(categories.userId, member.id))).toHaveLength(14);
  });

  it('answers expired, revoked and malformed tokens with the catalog errors', async () => {
    const admin = await makeAdmin();
    const stale = await invited(admin.accessToken);
    await db.update(invitations).set({ expiresAt: new Date(Date.now() - 1000) }).where(eq(invitations.email, stale.email));
    const expired = await api('POST', '/auth/accept-invite', { body: { token: stale.token, name: 'Dina', password: 'rahasia123' } });
    expect(expired.status).toBe(410);
    expect((await expired.json()).error).toMatchObject({ code: 'INVITE_EXPIRED', title: 'Link undangan kedaluwarsa' });

    const bad = await api('POST', '/auth/accept-invite', { body: { token: 'x'.repeat(43), name: 'Dina', password: 'rahasia123' } });
    expect(bad.status).toBe(404);
    expect((await bad.json()).error.code).toBe('INVITE_INVALID');
    const garbage = await api('POST', '/auth/accept-invite', { body: { token: "'; DROP TABLE users; --", name: 'Dina', password: 'rahasia123' } });
    expect(garbage.status).toBe(404);

    const fresh = await invited(admin.accessToken);
    const weak = await api('POST', '/auth/accept-invite', { body: { token: fresh.token, name: 'Dina', password: 'pendek' } });
    expect(weak.status).toBe(400);
    expect((await weak.json()).error).toMatchObject({ code: 'VALIDATION', field: 'password', message: 'Kata sandi minimal 8 karakter.' });
    expect((await row(fresh.email)).status).toBe('pending');
  });

  it('typing an invited email is not enough: no account, no login, until the mailed link is used', async () => {
    const admin = await makeAdmin();
    const { email } = await invited(admin.accessToken);
    expect((await api('POST', '/auth/login', { body: { email, password: 'rahasia123' } })).status).toBe(401);
    expect(await db.select({ id: users.id }).from(users).where(eq(users.email, email))).toHaveLength(0);
  });

  it('public resend rotates only a live invitation and always answers the same', async () => {
    const admin = await makeAdmin();
    const { email, token: first } = await invited(admin.accessToken);
    const stranger = newEmail();
    const member = await registerUser();
    for (const e of [email, stranger, member.email]) {
      const res = await api('POST', '/auth/invites/resend', { body: { email: e } });
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ ok: true });
    }
    const second = tokenFromMail(await lastMailTo(email, 2));
    expect(second).not.toBe(first);
    expect((await api('GET', `/auth/invites/verify?token=${first}`)).status).toBe(404);
    expect((await api('GET', `/auth/invites/verify?token=${second}`)).status).toBe(200);
    // Give a stray background send a moment, then confirm nothing went to the others.
    await new Promise((r) => setTimeout(r, 100));
    expect(mailer.outbox.some((m) => m.to === stranger || m.to === member.email)).toBe(false);

    const revoked = await invited(admin.accessToken);
    await api('DELETE', `/admin/invites/${(await row(revoked.email)).id}`, { token: admin.accessToken });
    await api('POST', '/auth/invites/resend', { body: { email: revoked.email } });
    await new Promise((r) => setTimeout(r, 100));
    expect(mailer.outbox.filter((m) => m.to === revoked.email)).toHaveLength(1);
  });
});
