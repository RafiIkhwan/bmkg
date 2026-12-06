import { z } from 'zod';
import type { AppConfig } from './app.ts';
import { createMailer } from './lib/mailer.ts';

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
  })
  .superRefine((v, ctx) => {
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
});

export const mailerFromEnv = (env: Env) => createMailer(env);
