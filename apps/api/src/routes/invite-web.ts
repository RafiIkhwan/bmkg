import { eq } from 'drizzle-orm';
import { Hono } from 'hono';
import type { AppConfig, AppEnv } from '../app.ts';
import { passwordResets } from '../db/schema.ts';
import { findInvitation, stateOf } from '../lib/invitations.ts';
import { hashToken, looksLikeToken } from '../lib/secure-token.ts';
import { limit } from '../middleware/rate-limit.ts';

const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch]!);

type Page = { title: string; lead: string; open?: { href: string; label: string }; download?: string | null; hint?: string };

/** Static page, no scripts. Everything dynamic is HTML-escaped, and the token itself never leaves the URL. */
function render(p: Page): string {
  const open = p.open ? `<a class="btn primary" href="${escapeHtml(p.open.href)}">${escapeHtml(p.open.label)}</a>` : '';
  const download = p.download ? `<a class="btn" href="${escapeHtml(p.download)}">Unduh Aplikasi</a>` : '';
  const hint = p.hint ? `<p class="hint">${escapeHtml(p.hint)}</p>` : '';
  return `<!doctype html><html lang="id"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex,nofollow"><title>${escapeHtml(p.title)} · BMKG</title>
<style>body{margin:0;background:#F6F7FA;color:#141624;font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:420px;margin:0 auto;padding:48px 20px}.card{background:#fff;border-radius:20px;padding:28px;box-shadow:0 12px 32px rgba(30,24,66,.06)}
.brand{font-size:13px;font-weight:700;letter-spacing:.06em;color:#4643C7;margin:0 0 6px}h1{font-size:22px;line-height:28px;margin:0 0 10px}
p{font-size:15px;line-height:22px;color:#52586B;margin:0 0 20px}.btn{display:block;text-align:center;text-decoration:none;font-weight:700;font-size:15px;padding:14px 20px;border-radius:12px;margin:0 0 12px;color:#161826;background:#EEF0F5}
.btn.primary{background:#161826;color:#fff}.hint{font-size:13px;color:#636A80;margin:8px 0 0}</style></head>
<body><main><div class="card"><p class="brand">BMKG</p><h1>${escapeHtml(p.title)}</h1><p>${escapeHtml(p.lead)}</p>${open}${download}${hint}</div></main></body></html>`;
}

/**
 * Deep link into the installed app. Android gets an intent: URI so it still works for sideloaded APKs whose
 * App Links are not verified, with the download page as the fallback when the app is missing. Everyone else gets bmkg://.
 */
function openInApp(c: { req: { header(name: string): string | undefined } }, config: AppConfig, path: string): string {
  const android = /android/i.test(c.req.header('user-agent') ?? '');
  if (!android) return `bmkg://${path}`;
  const fallback = config.downloadUrl ? `;S.browser_fallback_url=${encodeURIComponent(config.downloadUrl)}` : '';
  return `intent://${path}#Intent;scheme=bmkg;package=${config.androidPackage}${fallback};end`;
}

function html(c: { header(name: string, value: string): void; body(data: string, status?: 200 | 404): Response }, body: string, status: 200 | 404 = 200) {
  // The page is per-link and tiny; never cache it, never leak the token through Referer, never let it be framed.
  c.header('Content-Type', 'text/html; charset=utf-8');
  c.header('Cache-Control', 'no-store');
  c.header('Referrer-Policy', 'no-referrer');
  c.header('X-Content-Type-Options', 'nosniff');
  c.header('X-Frame-Options', 'DENY');
  c.header('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
  return c.body(body, status);
}

// Both /invite/:token and /reset-password/:token are strictly READ-ONLY (mail scanners prefetch them).
export const inviteWebRoutes = new Hono<AppEnv>()
  .get('/invite/:token', async (c) => {
    limit(c, 'web');
    const token = c.req.param('token');
    const config = c.var.config;
    if (!looksLikeToken(token)) {
      return html(c, render({ title: 'Link undangan tidak valid', lead: 'Link ini tidak dikenali. Cek kembali emailmu, atau minta admin mengirim undangan baru.' }), 404);
    }
    const row = await findInvitation(c.var.db, token);
    const state = row ? stateOf(row) : 'revoked';
    if (state === 'expired') {
      return html(c, render({ title: 'Link undangan kedaluwarsa', lead: 'Undangan berlaku 7 hari dan sudah habis masa berlakunya. Minta admin kirim ulang undangan.' }));
    }
    if (state === 'accepted') {
      return html(c, render({ title: 'Akun sudah aktif', lead: 'Undangan ini sudah pernah dipakai. Buka aplikasi BMKG lalu masuk dengan email dan kata sandimu.', open: { href: openInApp(c, config, 'login'), label: 'Buka Aplikasi BMKG' } }));
    }
    if (state === 'revoked') {
      return html(c, render({ title: 'Link undangan tidak valid', lead: 'Link ini tidak dikenali. Cek kembali emailmu, atau minta admin mengirim undangan baru.' }), 404);
    }
    return html(
      c,
      render({
        title: 'Kamu diundang ke BMKG',
        lead: 'Buka aplikasi BMKG untuk menyelesaikan akunmu. Tidak perlu memasukkan kode apa pun.',
        open: { href: openInApp(c, config, `invite/${token}`), label: 'Buka di Aplikasi BMKG' },
        download: config.downloadUrl,
        hint: 'Sudah install? Buka BMKG dan masukkan emailmu.',
      }),
    );
  })
  .get('/reset-password/:token', async (c) => {
    limit(c, 'web');
    const token = c.req.param('token');
    const config = c.var.config;
    const invalid = render({ title: 'Link reset tidak valid', lead: 'Link ini tidak dikenali. Minta link reset baru dari layar Masuk di aplikasi BMKG.' });
    if (!looksLikeToken(token)) return html(c, invalid, 404);
    const [row] = await c.var.db.select().from(passwordResets).where(eq(passwordResets.tokenHash, hashToken(token)));
    if (!row) return html(c, invalid, 404);
    if (row.usedAt) {
      return html(c, render({ title: 'Link reset sudah dipakai', lead: 'Link ini sudah digunakan untuk mengganti kata sandi. Silakan masuk, atau minta link baru dari layar Masuk.' }));
    }
    if (row.expiresAt <= new Date()) {
      return html(c, render({ title: 'Link reset kedaluwarsa', lead: 'Link reset kata sandi hanya berlaku 30 menit. Minta link reset baru dari layar Masuk.' }));
    }
    return html(
      c,
      render({
        title: 'Buat kata sandi baru',
        lead: 'Buka aplikasi BMKG untuk membuat kata sandi baru. Link ini berlaku 30 menit dan hanya bisa dipakai sekali.',
        open: { href: openInApp(c, config, `reset-password/${token}`), label: 'Buka di Aplikasi BMKG' },
        download: config.downloadUrl,
      }),
    );
  })
  // https://developer.android.com/training/app-links/verify-android-applinks
  .get('/.well-known/assetlinks.json', (c) => {
    const { androidPackage, androidCertSha256 } = c.var.config;
    const statements = androidCertSha256.length
      ? [
          {
            relation: ['delegate_permission/common.handle_all_urls'],
            target: { namespace: 'android_app', package_name: androidPackage, sha256_cert_fingerprints: androidCertSha256 },
          },
        ]
      : [];
    c.header('Cache-Control', 'public, max-age=300');
    return c.json(statements);
  })
  // https://developer.apple.com/documentation/xcode/supporting-associated-domains
  .get('/.well-known/apple-app-site-association', (c) => {
    const { iosAppId } = c.var.config;
    c.header('Cache-Control', 'public, max-age=300');
    return c.json({
      applinks: {
        details: iosAppId ? [{ appIDs: [iosAppId], components: [{ '/': '/invite/*' }, { '/': '/reset-password/*' }] }] : [],
      },
    });
  });
