// Android release manifest for GET /app/version. The manifest only ever comes from operator
// environment configuration; nothing here invents a download URL, host, or hash.

export const API_VERSION = '1.0.1';

export type ReleaseManifest = {
  latestVersion: string;
  latestBuildNumber: number;
  minSupportedVersion: string;
  downloadUrl: string;
  sha256: string;
  changelog: string[];
  forceUpdate: boolean;
  allowedHosts: string[];
};

const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const HOSTNAME = /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$/;

const MAX_SAFE = BigInt(Number.MAX_SAFE_INTEGER);

/**
 * A semver whose components are exactly representable: a giant component must be
 * rejected, not silently rounded by Number() (9007199254740993 -> ...992).
 */
export const isSemver = (v: unknown): v is string =>
  typeof v === 'string' && SEMVER.test(v) && v.split('.').every((part) => BigInt(part) <= MAX_SAFE);

/** Numeric per-component comparison: 1.10.0 > 1.9.0. BigInt keeps it exact at any size. */
export function compareSemver(a: string, b: string): number {
  const pa = a.split('.').map(BigInt);
  const pb = b.split('.').map(BigInt);
  for (let i = 0; i < 3; i++) if (pa[i] !== pb[i]) return pa[i] < pb[i] ? -1 : 1;
  return 0;
}

const isHostname = (v: unknown): v is string =>
  typeof v === 'string' && v === v.toLowerCase() && HOSTNAME.test(v) && !v.includes('..');

/**
 * Validates and normalises a manifest (from env or programmatic config). Returns null when
 * anything is off, so callers can fail closed instead of serving a half-valid manifest.
 */
export function validateReleaseManifest(input: unknown): ReleaseManifest | null {
  if (!input || typeof input !== 'object') return null;
  const m = input as Record<string, unknown>;
  // No text field of the manifest may carry a lone surrogate, whichever field it is:
  // versions, URL, hash, hosts and changelog lines all fail closed the same way.
  const textFields = [m.latestVersion, m.minSupportedVersion, m.downloadUrl, m.sha256];
  if (textFields.some((v) => typeof v === 'string' && !v.isWellFormed())) return null;
  if (Array.isArray(m.allowedHosts) && m.allowedHosts.some((v) => typeof v === 'string' && !v.isWellFormed())) return null;
  if (!isSemver(m.latestVersion)) return null;
  const minSupportedVersion = m.minSupportedVersion ?? '1.0.0';
  if (!isSemver(minSupportedVersion) || compareSemver(minSupportedVersion, m.latestVersion) > 0) return null;
  if (typeof m.latestBuildNumber !== 'number' || !Number.isSafeInteger(m.latestBuildNumber) || m.latestBuildNumber <= 0) return null;
  if (!Array.isArray(m.allowedHosts) || m.allowedHosts.length === 0 || !m.allowedHosts.every(isHostname)) return null;
  const allowedHosts = [...new Set(m.allowedHosts as string[])];
  // The URL parser silently strips whitespace/control characters and treats backslashes
  // as slashes in https URLs; a manifest URL must be exact, so reject those up front.
  // A lone surrogate has no UTF-8 encoding and must never be served either (the URL
  // parser would otherwise keep it and the JSON response would carry it raw).
  if (
    typeof m.downloadUrl !== 'string' ||
    !m.downloadUrl.isWellFormed() ||
    [...m.downloadUrl].some((ch) => ch === '\\' || ch.codePointAt(0)! <= 0x20 || ch.codePointAt(0) === 0x7f)
  ) {
    return null;
  }
  let url: URL;
  try {
    url = new URL(m.downloadUrl);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' || url.username || url.password) return null;
  if (url.port !== '' && url.port !== '443') return null;
  if (!allowedHosts.includes(url.hostname.toLowerCase())) return null;
  if (!/\.apk$/i.test(url.pathname)) return null;
  if (typeof m.sha256 !== 'string' || !/^[0-9a-fA-F]{64}$/.test(m.sha256)) return null;
  const changelog = m.changelog ?? [];
  if (
    !Array.isArray(changelog) ||
    changelog.length > 10 ||
    // Every served text field must be well-formed Unicode: a lone surrogate in a
    // changelog line (e.g. "\ud800" in APP_RELEASE_CHANGELOG_JSON) fails closed here
    // instead of being served raw. 200 characters means code points, not UTF-16
    // units (an emoji counts once); a valid surrogate pair stays ordinary text.
    !changelog.every(
      (line) =>
        typeof line === 'string' && line.isWellFormed() && [...line.trim()].length > 0 && [...line.trim()].length <= 200,
    )
  ) {
    return null;
  }
  const forceUpdate = m.forceUpdate ?? false;
  if (typeof forceUpdate !== 'boolean') return null;
  return {
    latestVersion: m.latestVersion,
    latestBuildNumber: m.latestBuildNumber,
    minSupportedVersion,
    downloadUrl: m.downloadUrl,
    sha256: m.sha256.toLowerCase(),
    changelog: (changelog as string[]).map((line) => line.trim()),
    forceUpdate,
    allowedHosts,
  };
}

export type ReleaseEnv = {
  APP_RELEASE_LATEST_VERSION?: string;
  APP_RELEASE_LATEST_BUILD?: string;
  APP_RELEASE_DOWNLOAD_URL?: string;
  APP_RELEASE_ALLOWED_HOSTS?: string;
  APP_RELEASE_APK_SHA256?: string;
  APP_RELEASE_MIN_SUPPORTED_VERSION?: string;
  APP_RELEASE_FORCE_UPDATE?: string;
  APP_RELEASE_CHANGELOG_JSON?: string;
};

const CORE_KEYS = [
  'APP_RELEASE_LATEST_VERSION',
  'APP_RELEASE_LATEST_BUILD',
  'APP_RELEASE_DOWNLOAD_URL',
  'APP_RELEASE_ALLOWED_HOSTS',
  'APP_RELEASE_APK_SHA256',
] as const;
const OPTIONAL_KEYS = ['APP_RELEASE_MIN_SUPPORTED_VERSION', 'APP_RELEASE_FORCE_UPDATE', 'APP_RELEASE_CHANGELOG_JSON'] as const;

/**
 * Builds the manifest from operator env. All five core values are one unit: any of them (or any
 * optional value) set without the complete valid core is a configuration error, thrown here so
 * the server never starts with a half-made manifest. Nothing set means "not configured".
 */
export function releaseManifestFromEnv(env: ReleaseEnv): ReleaseManifest | null {
  const present = (k: keyof ReleaseEnv) => env[k] !== undefined && env[k] !== '';
  const anyCore = CORE_KEYS.some(present);
  const anyOptional = OPTIONAL_KEYS.some(present);
  if (!anyCore && !anyOptional) return null;
  if (!CORE_KEYS.every(present)) {
    throw new Error('APP_RELEASE_* manifest is incomplete: latest version, build, download URL, allowed hosts and APK SHA-256 must all be set together');
  }
  let changelog: unknown = [];
  if (present('APP_RELEASE_CHANGELOG_JSON')) {
    try {
      changelog = JSON.parse(env.APP_RELEASE_CHANGELOG_JSON!);
    } catch {
      throw new Error('APP_RELEASE_CHANGELOG_JSON must be a JSON array of strings');
    }
  }
  let forceUpdate = false;
  if (present('APP_RELEASE_FORCE_UPDATE')) {
    if (env.APP_RELEASE_FORCE_UPDATE !== 'true' && env.APP_RELEASE_FORCE_UPDATE !== 'false') {
      throw new Error('APP_RELEASE_FORCE_UPDATE must be exactly "true" or "false"');
    }
    forceUpdate = env.APP_RELEASE_FORCE_UPDATE === 'true';
  }
  // Parse via BigInt first: Number('9007199254740993') rounds to a safe integer and
  // would silently serve a build number the operator never configured.
  const buildDigits = env.APP_RELEASE_LATEST_BUILD!;
  const build =
    /^\d+$/.test(buildDigits) && BigInt(buildDigits) <= MAX_SAFE ? Number(buildDigits) : Number.NaN;
  const manifest = validateReleaseManifest({
    latestVersion: env.APP_RELEASE_LATEST_VERSION,
    latestBuildNumber: build,
    minSupportedVersion: present('APP_RELEASE_MIN_SUPPORTED_VERSION') ? env.APP_RELEASE_MIN_SUPPORTED_VERSION : '1.0.0',
    downloadUrl: env.APP_RELEASE_DOWNLOAD_URL,
    sha256: env.APP_RELEASE_APK_SHA256,
    changelog,
    forceUpdate,
    allowedHosts: env.APP_RELEASE_ALLOWED_HOSTS!.split(',').map((h) => h.trim().toLowerCase()).filter(Boolean),
  });
  if (!manifest) throw new Error('APP_RELEASE_* manifest is invalid: check version, build, https download URL host allowlist, .apk path and SHA-256');
  return manifest;
}

/** Loopback hosts that may use allowPublicKeyRetrieval in tests; never production. */
export const isLoopbackHost = (host: string) => ['127.0.0.1', 'localhost', '::1', '[::1]'].includes(host.toLowerCase());
