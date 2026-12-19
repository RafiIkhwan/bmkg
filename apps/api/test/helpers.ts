import { randomUUID } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { eq } from 'drizzle-orm';
import { afterAll, vi } from 'vitest';
import { createApp, type AppConfig } from '../src/app.ts';
import { createDb } from '../src/db/client.ts';
import { inviteCodes, users } from '../src/db/schema.ts';
import { createMemoryMailer, type MailMessage } from '../src/lib/mailer.ts';
import { createLimiter, type Limiter } from '../src/middleware/rate-limit.ts';
import { createReceiptStore } from '../src/lib/receipts.ts';
import { TEST_DATABASE_URL, TEST_DB_OPTIONS } from './global-setup.ts';

// Tests never wipe tables: every test makes its own invite codes and unique emails.
export const { db, pool } = createDb(TEST_DATABASE_URL, TEST_DB_OPTIONS);
// Receipt photos go to a throwaway folder per test file (removed afterwards).
export const receiptsDir = mkdtempSync(join(tmpdir(), 'bmkg-receipts-'));
/** Free space the store sees; tests lower it to simulate a full disk. */
export const disk = { freeBytes: 10 * 1024 ** 3 };
export const receipts = createReceiptStore(receiptsDir, { encryptionKey: Buffer.alloc(32, 7), minFreeBytes: 1024 * 1024, freeBytes: async () => disk.freeBytes });
const JWT_SECRET = 'test-secret-that-is-at-least-32-characters-long';
/** Every mail the app "sends" lands here; `failNext` simulates a provider outage. */
export const mailer = createMemoryMailer();
export const BASE_URL = 'https://bmkg.test';
const config = { appBaseUrl: BASE_URL, downloadUrl: 'https://bmkg.test/unduh', androidCertSha256: ['AA:BB:CC'], iosAppId: 'TEAM123.id.bmkg.bmkg' };
// Rate limits are off here so ordinary tests can share one IP; rate-limit.test.ts builds its own enforcing app.
export const app = createApp(db, JWT_SECRET, receipts, { mailer, config, limiter: createLimiter({ enabled: false }) });
export const appWithLimiter = (limiter: Limiter) => createApp(db, JWT_SECRET, receipts, { mailer, config, limiter });
/** App with explicit config overrides (e.g. notification ingest enabled, release manifest). */
export const appWithConfig = (overrides: Partial<AppConfig>, limiter: Limiter = createLimiter({ enabled: false })) =>
  createApp(db, JWT_SECRET, receipts, { mailer, config: { ...config, ...overrides }, limiter });
/** Notification detection is paused by default in v1.0.1; parser-path tests opt in explicitly. */
export const notificationApp = appWithConfig({ notificationIngestEnabled: true });
afterAll(async () => {
  await pool.end();
  rmSync(receiptsDir, { recursive: true, force: true });
});

export const uid = () => randomUUID().slice(0, 8);

export async function createInvite(opts: { maxUses?: number; usedCount?: number; expiresAt?: Date | null } = {}) {
  const code = `T-${uid()}`;
  await db.insert(inviteCodes).values({
    code,
    maxUses: opts.maxUses ?? 1,
    usedCount: opts.usedCount ?? 0,
    expiresAt: opts.expiresAt === undefined ? new Date(Date.now() + 86_400_000) : opts.expiresAt,
  });
  return code;
}

type Target = { request(path: string, init?: RequestInit): Response | Promise<Response> };
type CallOpts = { body?: unknown; token?: string; headers?: Record<string, string> };

export function apiOn(target: Target, method: string, path: string, opts: CallOpts = {}) {
  const headers: Record<string, string> = { ...opts.headers };
  if (opts.body !== undefined) headers['Content-Type'] = 'application/json';
  if (opts.token) headers.Authorization = `Bearer ${opts.token}`;
  return Promise.resolve(target.request(path, { method, headers, body: opts.body === undefined ? undefined : JSON.stringify(opts.body) }));
}

export const api = (method: string, path: string, opts: CallOpts = {}) => apiOn(app, method, path, opts);

/** The newest mail to [email]. Forgot-password mails go out after the response, so wait briefly for them. */
export async function lastMailTo(email: string, count = 1): Promise<MailMessage> {
  await vi.waitFor(() => {
    if (mailer.outbox.filter((m) => m.to === email).length < count) throw new Error(`no mail for ${email} yet`);
  }, { timeout: 3000, interval: 25 });
  return mailer.outbox.filter((m) => m.to === email).at(-1)!;
}

/** The raw token inside the mail's link (`/invite/<token>` or `/reset-password/<token>`). */
export const tokenFromMail = (mail: MailMessage) => /\/(?:invite|reset-password)\/([A-Za-z0-9_-]{43})/.exec(mail.text)![1];

/** A signed-in admin: registers a normal user, then promotes the row like `npm run admin:promote` does. */
export async function makeAdmin() {
  const admin = await registerUser();
  await db.update(users).set({ role: 'admin' }).where(eq(users.id, admin.user.id));
  return admin;
}

export type Session = { accessToken: string; refreshToken: string; user: { id: number; email: string } };

export async function registerUser(password = 'rahasia123'): Promise<Session & { email: string; password: string }> {
  const email = `user-${uid()}@test.bmkg`;
  const res = await api('POST', '/auth/register', {
    body: { inviteCode: await createInvite(), name: 'Tester', email, password },
  });
  if (res.status !== 201) throw new Error(`register failed: ${res.status} ${await res.text()}`);
  return { ...((await res.json()) as Session), email, password };
}
