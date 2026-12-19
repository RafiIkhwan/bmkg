import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import type { Db } from './db/client.ts';
import { errorBody, onError, payloadTooLargeBody } from './lib/http.ts';
import { createConsoleMailer, type Mailer } from './lib/mailer.ts';
import type { ReceiptStore } from './lib/receipts.ts';
import type { ReleaseManifest } from './lib/release.ts';
import { createLimiter, type Limiter } from './middleware/rate-limit.ts';
import { accountRoutes } from './routes/accounts.ts';
import { appVersionRoutes } from './routes/app.ts';
import { adminInviteRoutes } from './routes/admin-invites.ts';
import { authRoutes } from './routes/auth.ts';
import { categoryRoutes } from './routes/categories.ts';
import { dashboardRoutes } from './routes/dashboard.ts';
import { inboxRoutes } from './routes/inbox.ts';
import { inviteWebRoutes } from './routes/invite-web.ts';
import { pocketRoutes } from './routes/pockets.ts';
import { recurringRoutes } from './routes/recurring.ts';
import { reportRoutes } from './routes/reports.ts';
import { transactionRoutes } from './routes/transactions.ts';

/** Deployment facts the email links, web fallbacks and App Links files are built from. */
export type AppConfig = {
  /** Public https origin without trailing slash, e.g. https://bmkg.example.com. */
  appBaseUrl: string;
  /** Where the fallback page sends people who have not installed the app yet. */
  downloadUrl: string | null;
  androidPackage: string;
  /** SHA-256 fingerprints of the release keystore, for /.well-known/assetlinks.json. */
  androidCertSha256: string[];
  /** "<TeamID>.<bundle id>" for /.well-known/apple-app-site-association. */
  iosAppId: string | null;
  /** Operator-configured Android release manifest; null = no update is offered. */
  releaseManifest: ReleaseManifest | null;
  /** Automatic notification detection switch; fail-closed false in v1.0.1. */
  notificationIngestEnabled: boolean;
};

export const DEFAULT_CONFIG: AppConfig = {
  appBaseUrl: 'http://localhost:3000',
  downloadUrl: null,
  androidPackage: 'id.bmkg.bmkg',
  androidCertSha256: [],
  iosAppId: null,
  releaseManifest: null,
  notificationIngestEnabled: false,
};

export type AppEnv = {
  Variables: {
    db: Db;
    jwtSecret: string;
    receipts: ReceiptStore;
    mailer: Mailer;
    config: AppConfig;
    limiter: Limiter;
    userId: number;
    sessionId: number;
  };
};

export type AppOptions = { mailer?: Mailer; config?: Partial<AppConfig>; limiter?: Limiter };

// JSON endpoints stay small. Scan Nota uploads carry a photo and get their own limit in routes/inbox.ts.
const jsonLimit = bodyLimit({ maxSize: 64 * 1024, onError: (c) => c.json(payloadTooLargeBody(), 413) });
const UPLOAD_PATH = '/inbox/ocr';

export function createApp(db: Db, jwtSecret: string, receipts: ReceiptStore, options: AppOptions = {}) {
  const mailer = options.mailer ?? createConsoleMailer();
  const config: AppConfig = { ...DEFAULT_CONFIG, ...options.config };
  const limiter = options.limiter ?? createLimiter();
  return new Hono<AppEnv>()
    .use(async (c, next) => {
      c.set('db', db);
      c.set('jwtSecret', jwtSecret);
      c.set('receipts', receipts);
      c.set('mailer', mailer);
      c.set('config', config);
      c.set('limiter', limiter);
      await next();
    })
    .use((c, next) => (c.req.path === UPLOAD_PATH ? next() : jsonLimit(c, next)))
    .get('/health', (c) => c.json({ ok: true }))
    .route('/app', appVersionRoutes)
    .route('/auth', authRoutes)
    .route('/admin/invites', adminInviteRoutes)
    .route('/accounts', accountRoutes)
    .route('/categories', categoryRoutes)
    .route('/transactions', transactionRoutes)
    .route('/dashboard', dashboardRoutes)
    .route('/pockets', pocketRoutes)
    .route('/recurring', recurringRoutes)
    .route('/reports', reportRoutes)
    .route('/inbox', inboxRoutes)
    .route('/', inviteWebRoutes)
    .notFound((c) => c.json(errorBody('NOT_FOUND', 'Endpoint tidak ditemukan.'), 404))
    .onError(onError);
}
