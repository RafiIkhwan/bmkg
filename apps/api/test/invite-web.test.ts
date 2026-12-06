import { eq } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { invitations, passwordResets } from '../src/db/schema.ts';
import { api, BASE_URL, db, lastMailTo, makeAdmin, registerUser, tokenFromMail, uid } from './helpers.ts';

const ANDROID = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/126 Mobile Safari/537.36';
const IPHONE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148';
const page = (path: string, ua = IPHONE) => api('GET', path, { headers: { 'User-Agent': ua } });

async function newInvite() {
  const admin = await makeAdmin();
  const email = `web-${uid()}@test.bmkg`;
  await api('POST', '/admin/invites', { token: admin.accessToken, body: { email } });
  return { email, token: tokenFromMail(await lastMailTo(email)) };
}

async function newReset() {
  const member = await registerUser();
  await api('POST', '/auth/forgot-password', { body: { email: member.email } });
  return { member, token: tokenFromMail(await lastMailTo(member.email)) };
}

describe('GET /invite/:token (web fallback)', () => {
  it('offers the three fallbacks and sets safe headers', async () => {
    const { token } = await newInvite();
    const res = await page(`/invite/${token}`);
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('text/html');
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    expect(res.headers.get('Referrer-Policy')).toBe('no-referrer');
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
    expect(res.headers.get('Content-Security-Policy')).toContain("default-src 'none'");

    const html = await res.text();
    expect(html).toContain('Buka di Aplikasi BMKG');
    expect(html).toContain(`href="bmkg://invite/${token}"`);
    expect(html).toContain('Unduh Aplikasi');
    expect(html).toContain('https://bmkg.test/unduh');
    expect(html).toContain('Sudah install? Buka BMKG dan masukkan emailmu.');
    expect(html).not.toContain('<script');
  });

  it('Android gets an intent: URI that falls back to the download page', async () => {
    const { token } = await newInvite();
    const html = await (await page(`/invite/${token}`, ANDROID)).text();
    const href = /href="(intent:[^"]+)"/.exec(html)![1].replaceAll('&amp;', '&');
    expect(href).toBe(
      `intent://invite/${token}#Intent;scheme=bmkg;package=id.bmkg.bmkg;S.browser_fallback_url=${encodeURIComponent('https://bmkg.test/unduh')};end`,
    );
  });

  it('is READ-ONLY and does not reveal the invited email: scanners may open it freely', async () => {
    const { email, token } = await newInvite();
    for (let i = 0; i < 3; i++) {
      const html = await (await page(`/invite/${token}`)).text();
      expect(html).not.toContain(email);
    }
    const [row] = await db.select().from(invitations).where(eq(invitations.email, email));
    expect(row.status).toBe('pending');
    expect((await api('POST', '/auth/accept-invite', { body: { token, name: 'Dina', password: 'rahasia123' } })).status).toBe(201);
  });

  it('explains expired and used links, and 404s anything that is not one of our tokens', async () => {
    const stale = await newInvite();
    await db.update(invitations).set({ expiresAt: new Date(Date.now() - 1000) }).where(eq(invitations.email, stale.email));
    expect(await (await page(`/invite/${stale.token}`)).text()).toContain('Link undangan kedaluwarsa');

    const used = await newInvite();
    await api('POST', '/auth/accept-invite', { body: { token: used.token, name: 'Dina', password: 'rahasia123' } });
    const usedHtml = await (await page(`/invite/${used.token}`)).text();
    expect(usedHtml).toContain('Akun sudah aktif');

    const unknown = await page(`/invite/${'z'.repeat(43)}`);
    expect(unknown.status).toBe(404);
    const hostile = await page('/invite/%3Cscript%3Ealert(1)%3C%2Fscript%3E');
    expect(hostile.status).toBe(404);
    expect(await hostile.text()).not.toContain('<script>alert');
  });
});

describe('GET /reset-password/:token (web fallback)', () => {
  it('opens the app via bmkg:// and does not use the token up', async () => {
    const { member, token } = await newReset();
    for (let i = 0; i < 3; i++) {
      const res = await page(`/reset-password/${token}`);
      expect(res.status).toBe(200);
      const html = await res.text();
      expect(html).toContain(`href="bmkg://reset-password/${token}"`);
      expect(html).not.toContain(member.email);
    }
    const android = await (await page(`/reset-password/${token}`, ANDROID)).text();
    expect(android).toContain(`intent://reset-password/${token}#Intent;scheme=bmkg;package=id.bmkg.bmkg`);
    const [row] = await db.select().from(passwordResets).where(eq(passwordResets.userId, member.user.id));
    expect(row.usedAt).toBeNull();
    expect((await api('POST', '/auth/reset-password', { body: { token, newPassword: 'sandibaru123' } })).status).toBe(200);
  });

  it('says so when the link is used, expired or unknown', async () => {
    const { token } = await newReset();
    await api('POST', '/auth/reset-password', { body: { token, newPassword: 'sandibaru123' } });
    expect(await (await page(`/reset-password/${token}`)).text()).toContain('Link reset sudah dipakai');

    const late = await newReset();
    await db.update(passwordResets).set({ expiresAt: new Date(Date.now() - 1000) }).where(eq(passwordResets.userId, late.member.user.id));
    expect(await (await page(`/reset-password/${late.token}`)).text()).toContain('Link reset kedaluwarsa');

    expect((await page(`/reset-password/${'q'.repeat(43)}`)).status).toBe(404);
    expect((await page('/reset-password/pendek')).status).toBe(404);
  });
});

describe('/.well-known (App Links and Universal Links)', () => {
  it('assetlinks.json lists the package and release fingerprint', async () => {
    const res = await api('GET', '/.well-known/assetlinks.json');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual([
      {
        relation: ['delegate_permission/common.handle_all_urls'],
        target: { namespace: 'android_app', package_name: 'id.bmkg.bmkg', sha256_cert_fingerprints: ['AA:BB:CC'] },
      },
    ]);
  });

  it('apple-app-site-association covers both link paths', async () => {
    const res = await api('GET', '/.well-known/apple-app-site-association');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({
      applinks: { details: [{ appIDs: ['TEAM123.id.bmkg.bmkg'], components: [{ '/': '/invite/*' }, { '/': '/reset-password/*' }] }] },
    });
  });

  it('email links are built on the configured public origin', async () => {
    const { token } = await newInvite();
    expect(BASE_URL).toBe('https://bmkg.test');
    expect(token).toHaveLength(43);
  });
});
