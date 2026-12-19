import { serve } from '@hono/node-server';
import cron from 'node-cron';
import { createApp } from './app.ts';
import { appConfigFrom, loadEnv, mailerFromEnv } from './config.ts';
import { createDb, runMigrations } from './db/client.ts';
import { ensureInitialAdmin } from './lib/bootstrap-admin.ts';
import { cleanupRejectedReceipts } from './lib/inbox.ts';
import { createReceiptStore, parseReceiptKey } from './lib/receipts.ts';
import { runDueRecurring } from './routes/recurring.ts';

const env = loadEnv();
if (env.MAIL_PROVIDER === 'console' && env.APP_BASE_URL.startsWith('https://')) {
  console.warn('MAIL_PROVIDER=console: invite and reset emails are only printed here. Set resend or smtp before inviting real members.');
}

await runMigrations(env.DATABASE_URL);
const { db } = createDb(env.DATABASE_URL);
const bootstrap = await ensureInitialAdmin(db, env);
if (bootstrap === 'created' || bootstrap === 'promoted') {
  console.log(`Initial admin account ${bootstrap} from environment config (${env.ADMIN_EMAIL}).`);
}
const receipts = createReceiptStore(env.RECEIPTS_DIR, { encryptionKey: parseReceiptKey(env.RECEIPT_ENCRYPTION_KEY), minFreeBytes: env.RECEIPTS_MIN_FREE_MB * 1024 * 1024 });

// FR-008: daily at 00:05 WIB. Also once at startup to catch up on cycles missed while the server was down.
const runRecurring = () =>
  runDueRecurring(db).then(
    (n) => n > 0 && console.log(`recurring: ${n} cycle(s) run`),
    (err) => console.error('recurring scheduler failed', err),
  );
cron.schedule('5 0 * * *', runRecurring, { name: 'recurring', timezone: 'Asia/Jakarta', noOverlap: true });
void runRecurring();

// FR-007 / PRD §14: photos of candidates rejected more than 30 days ago, daily at 03:00 WIB.
const cleanupReceipts = () =>
  cleanupRejectedReceipts(db, receipts).then(
    (n) => n > 0 && console.log(`receipts: ${n} rejected photo(s) deleted`),
    (err) => console.error('receipt cleanup failed', err),
  );
cron.schedule('0 3 * * *', cleanupReceipts, { name: 'receipt-cleanup', timezone: 'Asia/Jakarta', noOverlap: true });

const app = createApp(db, env.JWT_SECRET, receipts, { mailer: mailerFromEnv(env), config: appConfigFrom(env) });
serve({ fetch: app.fetch, port: env.PORT }, (info) => {
  console.log(`BMKG API listening on :${info.port}`);
});
