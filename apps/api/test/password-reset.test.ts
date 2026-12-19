import { eq } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { passwordResets, refreshTokens, users } from '../src/db/schema.ts';
import { api, db, lastMailTo, mailer, registerUser, tokenFromMail, uid } from './helpers.ts';

const forgot = (email: string) => api('POST', '/auth/forgot-password', { body: { email } });
const reset = (token: string, newPassword = 'sandibaru123') => api('POST', '/auth/reset-password', { body: { token, newPassword } });

describe('forgot password (SCR-01C)', () => {
  it('answers the same neutral 200 for a member and a stranger, and mails only the member', async () => {
    const member = await registerUser();
    const stranger = `ghost-${uid()}@test.bmkg`;
    const [a, b] = [await forgot(member.email), await forgot(stranger)];
    expect(a.status).toBe(200);
    expect(b.status).toBe(200);
    expect(await a.json()).toEqual(await b.json());

    const mail = await lastMailTo(member.email);
    expect(mail.subject).toBe('Atur ulang kata sandi BMKG');
    expect(mail.text).toContain('Link berlaku 30 menit');
    expect(tokenFromMail(mail)).toHaveLength(43);
    await new Promise((r) => setTimeout(r, 100));
    expect(mailer.outbox.some((m) => m.to === stranger)).toBe(false);
    expect((await forgot('bukan-email')).status).toBe(400);
  });

  it('keeps only the hash, valid for 30 minutes, and cuts off the older link', async () => {
    const member = await registerUser();
    await forgot(member.email);
    const first = tokenFromMail(await lastMailTo(member.email));
    await forgot(member.email);
    const second = tokenFromMail(await lastMailTo(member.email, 2));
    expect(second).not.toBe(first);

    const rows = await db.select().from(passwordResets).where(eq(passwordResets.userId, member.user.id));
    expect(rows).toHaveLength(2);
    expect(JSON.stringify(rows)).not.toContain(first);
    const live = rows.filter((r) => r.expiresAt.getTime() > Date.now());
    expect(live).toHaveLength(1);
    // DATETIME keeps whole seconds, so allow up to 1s of rounding.
    expect(live[0].expiresAt.getTime()).toBeLessThanOrEqual(Date.now() + 30 * 60_000 + 1000);
    expect(live[0].expiresAt.getTime()).toBeGreaterThan(Date.now() + 29 * 60_000);

    expect((await api('GET', `/auth/reset-password/verify?token=${first}`)).status).toBe(410);
    expect((await api('GET', `/auth/reset-password/verify?token=${second}`)).status).toBe(200);
  });
});

describe('reset password with a Magic Link', () => {
  it('verify is read-only: opening the link repeatedly does not use it up', async () => {
    const member = await registerUser();
    await forgot(member.email);
    const token = tokenFromMail(await lastMailTo(member.email));
    for (let i = 0; i < 3; i++) {
      const res = await api('GET', `/auth/reset-password/verify?token=${token}`);
      expect(res.status).toBe(200);
      expect((await res.json()).valid).toBe(true);
    }
    expect((await reset(token)).status).toBe(200);
  });

  it('sets the new password, signs out every old session and hands back a fresh one', async () => {
    const member = await registerUser();
    const tablet = await (await api('POST', '/auth/login', { body: { email: member.email, password: member.password } })).json();
    await forgot(member.email);
    const token = tokenFromMail(await lastMailTo(member.email));

    const res = await reset(token, 'sandibaru123');
    expect(res.status).toBe(200);
    const session = await res.json();
    expect(session.user).toMatchObject({ id: member.user.id, email: member.email });

    // Old password and every old session are gone; the returned session works.
    expect((await api('POST', '/auth/login', { body: { email: member.email, password: member.password } })).status).toBe(401);
    expect((await api('POST', '/auth/login', { body: { email: member.email, password: 'sandibaru123' } })).status).toBe(200);
    for (const old of [member.accessToken, tablet.accessToken]) {
      const gone = await api('GET', '/auth/me', { token: old });
      expect(gone.status).toBe(401);
      expect((await gone.json()).error.code).toBe('SESSION_REVOKED');
    }
    expect((await api('POST', '/auth/refresh', { body: { refreshToken: member.refreshToken } })).status).toBe(401);
    expect((await api('GET', '/auth/me', { token: session.accessToken })).status).toBe(200);

    const live = await db.select().from(refreshTokens).where(eq(refreshTokens.userId, member.user.id));
    expect(live.filter((r) => !r.revokedAt)).toHaveLength(2); // the fresh session plus the sandibaru123 login above
  });

  it('is single use: a replay answers RESET_TOKEN_USED and changes nothing', async () => {
    const member = await registerUser();
    await forgot(member.email);
    const token = tokenFromMail(await lastMailTo(member.email));
    expect((await reset(token, 'sandibaru123')).status).toBe(200);

    const replay = await reset(token, 'dibajak-12345');
    expect(replay.status).toBe(409);
    expect((await replay.json()).error).toMatchObject({ code: 'RESET_TOKEN_USED', title: 'Link reset sudah dipakai' });
    expect((await api('GET', `/auth/reset-password/verify?token=${token}`)).status).toBe(409);
    expect((await api('POST', '/auth/login', { body: { email: member.email, password: 'dibajak-12345' } })).status).toBe(401);
    expect((await api('POST', '/auth/login', { body: { email: member.email, password: 'sandibaru123' } })).status).toBe(200);
  });

  it('two taps at once change the password exactly once', async () => {
    const member = await registerUser();
    await forgot(member.email);
    const token = tokenFromMail(await lastMailTo(member.email));
    const results = await Promise.all([reset(token, 'sandi-satu-111'), reset(token, 'sandi-dua-2222')]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 409]);
  });

  it('rejects expired, unknown and weak requests with actionable errors', async () => {
    const member = await registerUser();
    await forgot(member.email);
    const token = tokenFromMail(await lastMailTo(member.email));

    const weak = await reset(token, 'pendek');
    expect(weak.status).toBe(400);
    expect((await weak.json()).error).toMatchObject({ code: 'VALIDATION', field: 'newPassword' });

    await db.update(passwordResets).set({ expiresAt: new Date(Date.now() - 1000) }).where(eq(passwordResets.userId, member.user.id));
    const late = await reset(token);
    expect(late.status).toBe(410);
    expect((await late.json()).error).toMatchObject({ code: 'RESET_TOKEN_EXPIRED', actionHint: 'Kirim link baru' });

    const unknown = await reset('x'.repeat(43));
    expect(unknown.status).toBe(404);
    expect((await unknown.json()).error.code).toBe('RESET_TOKEN_INVALID');
    expect((await reset("'; DROP TABLE users; --")).status).toBe(404);

    // Nothing above touched the account.
    const [stored] = await db.select({ id: users.id }).from(users).where(eq(users.id, member.user.id));
    expect(stored).toBeDefined();
    expect((await api('POST', '/auth/login', { body: { email: member.email, password: member.password } })).status).toBe(200);
  });
});
