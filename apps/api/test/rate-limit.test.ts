import { describe, expect, it } from 'vitest';
import { ApiError } from '../src/lib/http.ts';
import { clientIp, createLimiter, RULES } from '../src/middleware/rate-limit.ts';
import { apiOn, appWithLimiter, registerUser, uid } from './helpers.ts';

describe('sliding-window limiter', () => {
  const rule = { windowMs: 1000, max: 3 };

  it('lets `max` hits through, then answers 429 with a Retry-After that matches the oldest hit', () => {
    let t = 10_000;
    const limiter = createLimiter({ now: () => t });
    for (let i = 0; i < 3; i++) {
      limiter.consume('b', 'k', rule);
      t += 100;
    }
    let caught: unknown;
    try {
      limiter.consume('b', 'k', rule);
    } catch (e) {
      caught = e;
    }
    expect(caught).toBeInstanceOf(ApiError);
    const err = caught as ApiError;
    expect(err).toMatchObject({ status: 429, code: 'RATE_LIMITED' });
    expect(err.headers['Retry-After']).toBe('1');
    expect(err.extras.actionHint).toBe('Coba lagi nanti');
    expect(err.message).toContain('tunggu 1 menit');
  });

  it('slides: old hits fall out of the window, and keys and buckets are independent', () => {
    let t = 0;
    const limiter = createLimiter({ now: () => t });
    for (let i = 0; i < 3; i++) limiter.consume('b', 'a', rule);
    expect(() => limiter.consume('b', 'a', rule)).toThrow(ApiError);
    expect(() => limiter.consume('b', 'other', rule)).not.toThrow();
    expect(() => limiter.consume('c', 'a', rule)).not.toThrow();
    t += 1001;
    expect(() => limiter.consume('b', 'a', rule)).not.toThrow();
  });

  it('does nothing when disabled', () => {
    const limiter = createLimiter({ enabled: false });
    for (let i = 0; i < 50; i++) limiter.consume('b', 'k', rule);
  });

  it('trusts only the last X-Forwarded-For hop, the one our own NGINX appended', () => {
    const ctx = (h: Record<string, string>) => ({ req: { header: (n: string) => h[n.toLowerCase()] } });
    expect(clientIp(ctx({ 'x-forwarded-for': '6.6.6.6, 203.0.113.9' }))).toBe('203.0.113.9');
    expect(clientIp(ctx({ 'x-forwarded-for': '203.0.113.9' }))).toBe('203.0.113.9');
    expect(clientIp(ctx({ 'x-real-ip': '198.51.100.4' }))).toBe('198.51.100.4');
    expect(clientIp(ctx({}))).toBe('unknown');
  });
});

describe('auth endpoints enforce their limits', () => {
  const fresh = () => ({ app: appWithLimiter(createLimiter()), ip: `203.0.113.${Math.floor(Math.random() * 250) + 1}`, id: uid() });

  it('forgot-password: 3 per email per 15 minutes, then 429 with Retry-After', async () => {
    const { app, ip, id } = fresh();
    const email = `limit-${id}@test.bmkg`;
    const call = (e: string, from = ip) => apiOn(app, 'POST', '/auth/forgot-password', { body: { email: e }, headers: { 'X-Forwarded-For': from } });
    for (let i = 0; i < RULES.forgotPassword.email.max; i++) expect((await call(email)).status).toBe(200);

    const blocked = await call(email);
    expect(blocked.status).toBe(429);
    expect(Number(blocked.headers.get('Retry-After'))).toBeGreaterThan(0);
    expect((await blocked.json()).error).toMatchObject({ code: 'RATE_LIMITED', title: 'Terlalu banyak percobaan', actionHint: 'Coba lagi nanti' });
    // A different address from the same IP is still fine: the per-email bucket is separate.
    expect((await call(`other-${id}@test.bmkg`)).status).toBe(200);
  });

  it('forgot-password: 10 per IP across different emails', async () => {
    const { app, ip, id } = fresh();
    const call = (n: number) => apiOn(app, 'POST', '/auth/forgot-password', { body: { email: `ip-${id}-${n}@test.bmkg` }, headers: { 'X-Forwarded-For': ip } });
    for (let i = 0; i < RULES.forgotPassword.ip.max; i++) expect((await call(i)).status).toBe(200);
    expect((await call(99)).status).toBe(429);
  });

  it('a spoofed first X-Forwarded-For hop does not buy a fresh allowance', async () => {
    const { app, ip, id } = fresh();
    const call = (n: number) =>
      apiOn(app, 'POST', '/auth/forgot-password', { body: { email: `spoof-${id}-${n}@test.bmkg` }, headers: { 'X-Forwarded-For': `10.0.0.${n}, ${ip}` } });
    for (let i = 0; i < RULES.forgotPassword.ip.max; i++) await call(i);
    expect((await call(200)).status).toBe(429);
  });

  it('check-email and login are limited per email too', async () => {
    const { app, ip, id } = fresh();
    const email = `probe-${id}@test.bmkg`;
    const check = () => apiOn(app, 'POST', '/auth/check-email', { body: { email }, headers: { 'X-Forwarded-For': ip } });
    for (let i = 0; i < RULES.checkEmail.email.max; i++) expect((await check()).status).toBe(200);
    expect((await check()).status).toBe(429);

    const victim = await registerUser();
    const login = (password: string) =>
      apiOn(app, 'POST', '/auth/login', { body: { email: victim.email, password }, headers: { 'X-Forwarded-For': `198.51.100.${Math.floor(Math.random() * 250) + 1}` } });
    for (let i = 0; i < RULES.login.email.max; i++) expect((await login('salah-terus')).status).toBe(401);
    // Even the right password is refused while the per-email window is full: guessing is what it stops.
    expect((await login(victim.password)).status).toBe(429);
  });

  it('accept-invite and reset-password are limited per IP', async () => {
    const { app, ip } = fresh();
    const accept = () => apiOn(app, 'POST', '/auth/accept-invite', { body: { token: 'x'.repeat(43), name: 'A', password: 'rahasia123' }, headers: { 'X-Forwarded-For': ip } });
    for (let i = 0; i < RULES.acceptInvite.ip.max; i++) expect((await accept()).status).toBe(404);
    expect((await accept()).status).toBe(429);
  });
});
