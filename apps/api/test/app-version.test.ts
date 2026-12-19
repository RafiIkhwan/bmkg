import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { appConfigFrom, envSchema, loadEnv } from '../src/config.ts';
import { API_VERSION, type ReleaseManifest } from '../src/lib/release.ts';
import { createLimiter } from '../src/middleware/rate-limit.ts';
import { api, apiOn, appWithConfig } from './helpers.ts';

// Test-only fixture host; never a real release URL.
const manifest: ReleaseManifest = {
  latestVersion: '1.0.1',
  latestBuildNumber: 2,
  minSupportedVersion: '1.0.0',
  downloadUrl: 'https://releases.example.test/bmkg-v1.0.1.apk',
  sha256: 'A'.repeat(64),
  changelog: ['Kantong multi-dompet'],
  forceUpdate: false,
  allowedHosts: ['releases.example.test'],
};

const baseEnv = {
  DATABASE_URL: 'mysql://bmkg:pass@127.0.0.1:3306/bmkg',
  JWT_SECRET: 'test-secret-that-is-at-least-32-characters-long',
  RECEIPT_ENCRYPTION_KEY: Buffer.alloc(32, 9).toString('base64'),
};
const manifestEnv = {
  APP_RELEASE_LATEST_VERSION: '1.0.1',
  APP_RELEASE_LATEST_BUILD: '2',
  APP_RELEASE_DOWNLOAD_URL: 'https://releases.example.test/bmkg-v1.0.1.apk',
  APP_RELEASE_ALLOWED_HOSTS: 'releases.example.test',
  APP_RELEASE_APK_SHA256: 'a'.repeat(64),
};

describe('GET /app/version', () => {
  it('is public and offers no download while unconfigured', async () => {
    const res = await api('GET', '/app/version');
    expect(res.status).toBe(200);
    expect(res.headers.get('cache-control')).toBe('public, max-age=300');
    expect(await res.json()).toEqual({
      platform: 'android',
      manifestConfigured: false,
      latestVersion: '1.0.1',
      latestBuildNumber: null,
      minSupportedVersion: '1.0.0',
      downloadUrl: null,
      sha256: null,
      changelog: [],
      forceUpdate: false,
    });
    // A bogus token riding along is ignored, not validated.
    const withToken = await api('GET', '/app/version?platform=android', { token: 'bukan-token' });
    expect(withToken.status).toBe(200);
  });

  it('serves a valid configured manifest with a lowercase hash', async () => {
    const res = await apiOn(appWithConfig({ releaseManifest: manifest }), 'GET', '/app/version');
    expect(res.status).toBe(200);
    expect(res.headers.get('cache-control')).toBe('public, max-age=300');
    expect(await res.json()).toEqual({
      platform: 'android',
      manifestConfigured: true,
      latestVersion: '1.0.1',
      latestBuildNumber: 2,
      minSupportedVersion: '1.0.0',
      downloadUrl: 'https://releases.example.test/bmkg-v1.0.1.apk',
      sha256: 'a'.repeat(64),
      changelog: ['Kantong multi-dompet'],
      forceUpdate: false,
    });
  });

  it('rejects non-Android platforms', async () => {
    const res = await api('GET', '/app/version?platform=ios');
    expect(res.status).toBe(400);
    expect((await res.json()).error).toMatchObject({
      code: 'VALIDATION',
      field: 'platform',
      message: 'Platform tidak didukung. Info update hanya tersedia untuk Android.',
    });
  });

  it('fails closed with 503 for an invalid programmatic manifest, without leaking it', async () => {
    const bad: Partial<ReleaseManifest>[] = [
      { downloadUrl: 'http://releases.example.test/bmkg.apk' },
      { downloadUrl: 'https://evil.example.test/bmkg.apk' },
      { downloadUrl: 'https://user:pass@releases.example.test/bmkg.apk' },
      { downloadUrl: 'https://releases.example.test:8443/bmkg.apk' },
      { downloadUrl: 'https://releases.example.test/bmkg.zip' },
      { sha256: 'bukan-hash' },
      { latestVersion: 'v1.0.1' },
      { minSupportedVersion: '2.0.0' },
      { latestBuildNumber: 0 },
      { latestBuildNumber: 2 ** 53 },
      { latestVersion: '9007199254740993.0.0' },
      { latestVersion: '1.9007199254740993.0' },
      { minSupportedVersion: '9007199254740993.0.0' },
      { changelog: [''] },
      // Whitespace/backslashes are normalised away by the URL parser; reject them exact.
      { downloadUrl: 'https://releases.example.test/bm kg.apk' },
      { downloadUrl: 'https://releases.example.test\t/bmkg.apk' },
      { downloadUrl: 'https:\\\\releases.example.test\\bmkg.apk' },
      { downloadUrl: ' https://releases.example.test/bmkg.apk' },
      { changelog: ['\u{1F600}'.repeat(201)] },
      { allowedHosts: ['*.example.test'] },
      { allowedHosts: [] },
    ];
    for (const patch of bad) {
      const res = await apiOn(appWithConfig({ releaseManifest: { ...manifest, ...patch } }), 'GET', '/app/version');
      expect(res.status).toBe(503);
      const text = await res.text();
      expect(text).not.toContain('example.test');
      expect(JSON.parse(text).error).toMatchObject({
        code: 'APP_VERSION_NOT_CONFIGURED',
        title: 'Info update belum tersedia',
        message: 'Info update belum tersedia. Coba lagi nanti.',
      });
    }
  });

  it('changelog length counts code points, not UTF-16 units', async () => {
    const line = '\u{1F600}'.repeat(200);
    const res = await apiOn(appWithConfig({ releaseManifest: { ...manifest, changelog: [line] } }), 'GET', '/app/version');
    expect(res.status).toBe(200);
    expect((await res.json()).changelog).toEqual([line]);
  });

  it('rate-limits per IP at 60 per window', async () => {
    const limited = appWithConfig({}, createLimiter({ enabled: true }));
    for (let i = 0; i < 60; i++) {
      expect((await apiOn(limited, 'GET', '/app/version')).status).toBe(200);
    }
    const over = await apiOn(limited, 'GET', '/app/version');
    expect(over.status).toBe(429);
    expect(over.headers.get('retry-after')).toBeTruthy();
    expect((await over.json()).error.code).toBe('RATE_LIMITED');
  });

  it('API_VERSION matches package.json', () => {
    const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8')) as { version: string };
    expect(pkg.version).toBe(API_VERSION);
    expect(API_VERSION).toBe('1.0.1');
  });
});

describe('release manifest and notification env', () => {
  it('defaults: no manifest, notification ingest paused', () => {
    const config = appConfigFrom(loadEnv({ ...baseEnv } as NodeJS.ProcessEnv));
    expect(config.releaseManifest).toBeNull();
    expect(config.notificationIngestEnabled).toBe(false);
    const blank = appConfigFrom(
      loadEnv({ ...baseEnv, APP_RELEASE_LATEST_VERSION: '', NOTIFICATION_INGEST_ENABLED: '' } as NodeJS.ProcessEnv),
    );
    expect(blank.releaseManifest).toBeNull();
    expect(blank.notificationIngestEnabled).toBe(false);
  });

  it('builds a manifest only from the complete core env', () => {
    const config = appConfigFrom(
      loadEnv({ ...baseEnv, ...manifestEnv, APP_RELEASE_CHANGELOG_JSON: '["Satu","Dua"]', APP_RELEASE_FORCE_UPDATE: 'true' } as NodeJS.ProcessEnv),
    );
    expect(config.releaseManifest).toMatchObject({
      latestVersion: '1.0.1',
      latestBuildNumber: 2,
      downloadUrl: 'https://releases.example.test/bmkg-v1.0.1.apk',
      sha256: 'a'.repeat(64),
      changelog: ['Satu', 'Dua'],
      forceUpdate: true,
      allowedHosts: ['releases.example.test'],
    });
    // The exact safe-integer boundary is still accepted, unrounded.
    const boundary = appConfigFrom(
      loadEnv({
        ...baseEnv,
        ...manifestEnv,
        APP_RELEASE_LATEST_VERSION: '9007199254740991.0.0',
        APP_RELEASE_LATEST_BUILD: '9007199254740991',
      } as NodeJS.ProcessEnv),
    );
    expect(boundary.releaseManifest).toMatchObject({
      latestVersion: '9007199254740991.0.0',
      latestBuildNumber: 9007199254740991,
    });
  });

  it('partial or invalid manifest env refuses to start', () => {
    const badEnvs: Record<string, string>[] = [
      { APP_RELEASE_LATEST_VERSION: '1.0.1' },
      { APP_RELEASE_FORCE_UPDATE: 'true' },
      { ...manifestEnv, APP_RELEASE_DOWNLOAD_URL: 'http://releases.example.test/bmkg.apk' },
      { ...manifestEnv, APP_RELEASE_DOWNLOAD_URL: 'https://lain.example.test/bmkg.apk' },
      { ...manifestEnv, APP_RELEASE_APK_SHA256: 'xyz' },
      { ...manifestEnv, APP_RELEASE_LATEST_VERSION: '1.0' },
      { ...manifestEnv, APP_RELEASE_LATEST_BUILD: '0' },
      { ...manifestEnv, APP_RELEASE_LATEST_BUILD: 'dua' },
      // Number() would round these to a safe-looking value; they must be refused exactly.
      { ...manifestEnv, APP_RELEASE_LATEST_BUILD: '9007199254740993' },
      { ...manifestEnv, APP_RELEASE_LATEST_VERSION: '9007199254740993.0.0' },
      { ...manifestEnv, APP_RELEASE_MIN_SUPPORTED_VERSION: '9007199254740993.0.0' },
      { ...manifestEnv, APP_RELEASE_MIN_SUPPORTED_VERSION: '9.9.9' },
      { ...manifestEnv, APP_RELEASE_CHANGELOG_JSON: 'bukan json' },
      { ...manifestEnv, APP_RELEASE_CHANGELOG_JSON: '[""]' },
      { ...manifestEnv, APP_RELEASE_FORCE_UPDATE: 'yes' },
      { ...manifestEnv, APP_RELEASE_ALLOWED_HOSTS: 'https://releases.example.test' },
    ];
    for (const extra of badEnvs) {
      expect(envSchema.safeParse({ ...baseEnv, ...extra }).success).toBe(false);
    }
  });

  it('notification ingest env is exactly true/false', () => {
    expect(appConfigFrom(loadEnv({ ...baseEnv, NOTIFICATION_INGEST_ENABLED: 'true' } as NodeJS.ProcessEnv)).notificationIngestEnabled).toBe(true);
    expect(envSchema.safeParse({ ...baseEnv, NOTIFICATION_INGEST_ENABLED: 'yes' }).success).toBe(false);
    expect(envSchema.safeParse({ ...baseEnv, NOTIFICATION_INGEST_ENABLED: '1' }).success).toBe(false);
  });
});
