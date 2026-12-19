import { z } from 'zod';
import type { AppConfig } from './app.ts';
import { createMailer } from './lib/mailer.ts';
import { parseReceiptKey } from './lib/receipts.ts';
import { releaseManifestFromEnv } from './lib/release.ts';

// docker-compose passes unset variables as empty strings; treat those as "not set".
const blankIsUnset = (v: unknown) => (v === '' ? undefined : v);
const optional = <T extends z.ZodType>(schema: T) => z.preprocess(blankIsUnset, schema.optional());

export const envSchema = z
  .object({
    DATABASE_URL: z.string().startsWith('mysql://'),
    JWT_SECRET: z.string().min(32, 'JWT_SECRET must be at least 32 characters'),
    PORT: z.coerce.number().int().default(3000),
    // FR-007 receipt photos. In Docker this is the mounted `receipts-data` volume.
    RECEIPTS_DIR: z.string().min(1).default('./data/receipts'),
    // AES-256-GCM receipt key, validated here so a bad key fails before migrations run.
    RECEIPT_ENCRYPTION_KEY: z.string().min(1, 'RECEIPT_ENCRYPTION_KEY is required').refine((v) => {
      try {
        parseReceiptKey(v);
        return true;
      } catch {
        return false;
      }
    }, 'RECEIPT_ENCRYPTION_KEY must be base64 for exactly 32 bytes (openssl rand -base64 32)'),
    // Uploads answer HTTP 507 once free disk space drops below this.
    RECEIPTS_MIN_FREE_MB: z.coerce.number().int().min(0).default(512),
    // Initial admin account provisioned on first startup when no admin exists yet.
    ADMIN_EMAIL: optional(z.string().trim().toLowerCase().pipe(z.email('ADMIN_EMAIL must be a valid email address'))),
    ADMIN_PASSWORD: optional(z.string().min(8, 'ADMIN_PASSWORD must be at least 8 characters').max(128)),
    ADMIN_NAME: z.preprocess(blankIsUnset, z.string().trim().min(1).max(100).default('Admin')),
    // Email (invites and password reset). `console` only prints the mail: fine for development, never for production.
    MAIL_PROVIDER: z.enum(['console', 'resend', 'smtp']).default('console'),
    MAIL_FROM: z.preprocess(blankIsUnset, z.string().min(3).default('BMKG <no-reply@localhost>')),
    RESEND_API_KEY: optional(z.string().min(1)),
    SMTP_URL: optional(z.string().min(1)),
    // Public https origin that email links point to. Android App Links and the web fallback hang off this domain.
    APP_BASE_URL: z.preprocess(blankIsUnset, z.url().default('http://localhost:3000')),
    APP_DOWNLOAD_URL: optional(z.url()),
    ANDROID_PACKAGE: z.preprocess(blankIsUnset, z.string().min(1).default('id.bmkg.bmkg')),
    // Comma-separated SHA-256 fingerprints of the release keystore (AA:BB:...).
    ANDROID_CERT_SHA256: optional(z.string()),
    // "<Apple TeamID>.<bundle id>"; empty until the iOS build exists.
    IOS_APP_ID: optional(z.string()),
    // Android release manifest for GET /app/version: operator-filled only when a real APK
    // release exists. All five core values together, or none (see lib/release.ts).
    APP_RELEASE_LATEST_VERSION: optional(z.string()),
    APP_RELEASE_LATEST_BUILD: optional(z.string()),
    APP_RELEASE_DOWNLOAD_URL: optional(z.string()),
    APP_RELEASE_ALLOWED_HOSTS: optional(z.string()),
    APP_RELEASE_APK_SHA256: optional(z.string()),
    APP_RELEASE_MIN_SUPPORTED_VERSION: optional(z.string()),
    APP_RELEASE_FORCE_UPDATE: optional(z.string()),
    APP_RELEASE_CHANGELOG_JSON: optional(z.string()),
    // Automatic notification detection is paused fail-closed in v1.0.1 until the redacted
    // real-notification corpus passes its quality gate. Default (unset) is false.
    NOTIFICATION_INGEST_ENABLED: optional(z.string()),
  })
  .superRefine((v, ctx) => {
    try {
      releaseManifestFromEnv(v);
    } catch (err) {
      ctx.addIssue({ code: 'custom', path: ['APP_RELEASE_LATEST_VERSION'], message: err instanceof Error ? err.message : 'Invalid release manifest' });
    }
    if (v.NOTIFICATION_INGEST_ENABLED !== undefined && v.NOTIFICATION_INGEST_ENABLED !== 'true' && v.NOTIFICATION_INGEST_ENABLED !== 'false') {
      ctx.addIssue({ code: 'custom', path: ['NOTIFICATION_INGEST_ENABLED'], message: 'NOTIFICATION_INGEST_ENABLED must be exactly "true" or "false"' });
    }
    if (Boolean(v.ADMIN_EMAIL) !== Boolean(v.ADMIN_PASSWORD)) {
      ctx.addIssue({
        code: 'custom',
        path: [v.ADMIN_EMAIL ? 'ADMIN_PASSWORD' : 'ADMIN_EMAIL'],
        message: 'ADMIN_EMAIL and ADMIN_PASSWORD must both be set together',
      });
    }
  });

export type Env = z.infer<typeof envSchema>;

export const loadEnv = (source: NodeJS.ProcessEnv = process.env): Env => envSchema.parse(source);

export const appConfigFrom = (env: Env): AppConfig => ({
  appBaseUrl: env.APP_BASE_URL.replace(/\/+$/, ''),
  downloadUrl: env.APP_DOWNLOAD_URL ?? null,
  androidPackage: env.ANDROID_PACKAGE,
  androidCertSha256: (env.ANDROID_CERT_SHA256 ?? '').split(',').map((s) => s.trim().toUpperCase()).filter(Boolean),
  iosAppId: env.IOS_APP_ID ?? null,
  releaseManifest: releaseManifestFromEnv(env),
  notificationIngestEnabled: env.NOTIFICATION_INGEST_ENABLED === 'true',
});

export const mailerFromEnv = (env: Env) => createMailer(env);
