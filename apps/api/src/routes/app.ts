import { Hono } from 'hono';
import type { AppEnv } from '../app.ts';
import { ApiError, INVALID_TEXT_MESSAGE, percentEncodingIsUtf8 } from '../lib/http.ts';
import { API_VERSION, validateReleaseManifest } from '../lib/release.ts';
import { limit } from '../middleware/rate-limit.ts';

// Public update check. No auth is read here at all; a token that rides along is ignored.
// Without an operator-configured manifest this offers no download and invents nothing.
export const appVersionRoutes = new Hono<AppEnv>().get('/version', (c) => {
  limit(c, 'appVersion');
  if (!percentEncodingIsUtf8(new URL(c.req.url).search)) {
    throw new ApiError(400, 'VALIDATION', INVALID_TEXT_MESSAGE, { field: 'platform' });
  }
  const platform = c.req.query('platform');
  if (platform !== undefined && platform !== 'android') {
    throw new ApiError(400, 'VALIDATION', 'Platform tidak didukung. Info update hanya tersedia untuk Android.', { field: 'platform' });
  }
  const configured = c.var.config.releaseManifest;
  if (!configured) {
    c.header('Cache-Control', 'public, max-age=300');
    return c.json({
      platform: 'android',
      manifestConfigured: false,
      latestVersion: API_VERSION,
      latestBuildNumber: null,
      minSupportedVersion: '1.0.0',
      downloadUrl: null,
      sha256: null,
      changelog: [],
      forceUpdate: false,
    });
  }
  const manifest = validateReleaseManifest(configured);
  if (!manifest) {
    // Programmatic misconfiguration fails closed without leaking the invalid values.
    throw new ApiError(503, 'APP_VERSION_NOT_CONFIGURED', 'Info update belum tersedia. Coba lagi nanti.');
  }
  c.header('Cache-Control', 'public, max-age=300');
  return c.json({
    platform: 'android',
    manifestConfigured: true,
    latestVersion: manifest.latestVersion,
    latestBuildNumber: manifest.latestBuildNumber,
    minSupportedVersion: manifest.minSupportedVersion,
    downloadUrl: manifest.downloadUrl,
    sha256: manifest.sha256,
    changelog: manifest.changelog,
    forceUpdate: manifest.forceUpdate,
  });
});
