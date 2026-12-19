import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { readFile, writeFile } from 'node:fs/promises';
import { validateReleaseManifest } from '../apps/api/src/lib/release.ts';

// Shared implementation keeps Bash and PowerShell output identical. Node >=24.7.
const [apk, version, build, url, changelogPath, outputPrefix] = process.argv.slice(2);
try {
  if (!outputPrefix || process.argv.length !== 8 || !/^\d+$/.test(build)) {
    throw new Error('Usage: <apk> <version> <build> <https-url.apk> <changelog.json> <output-prefix>');
  }
  const hash = createHash('sha256');
  for await (const chunk of createReadStream(apk)) hash.update(chunk);
  const manifest = validateReleaseManifest({
    latestVersion: version,
    latestBuildNumber: Number(build),
    downloadUrl: url,
    sha256: hash.digest('hex'),
    changelog: JSON.parse(await readFile(changelogPath, 'utf8')),
    allowedHosts: [new URL(url).hostname],
  });
  if (!manifest) throw new Error('Invalid release manifest; check version, build, HTTPS APK URL and changelog (max 10 lines, 200 characters each).');
  const { allowedHosts, ...payload } = manifest;
  const env = {
    APP_RELEASE_LATEST_VERSION: version,
    APP_RELEASE_LATEST_BUILD: build,
    APP_RELEASE_DOWNLOAD_URL: url,
    APP_RELEASE_ALLOWED_HOSTS: allowedHosts.join(','),
    APP_RELEASE_APK_SHA256: manifest.sha256,
    APP_RELEASE_MIN_SUPPORTED_VERSION: manifest.minSupportedVersion,
    APP_RELEASE_FORCE_UPDATE: 'false',
    APP_RELEASE_CHANGELOG_JSON: JSON.stringify(manifest.changelog),
  };
  // Compose dotenv single quotes preserve $, #, double quotes and backslashes.
  const quote = (value) => "'" + value.replaceAll("'", "\\'") + "'";
  await writeFile(`${outputPrefix}.json`, JSON.stringify({ platform: 'android', manifestConfigured: true, ...payload }, null, 2) + '\n');
  await writeFile(`${outputPrefix}.env`, Object.entries(env).map(([key, value]) => `${key}=${quote(value)}`).join('\n') + '\n');
  console.log(`Created ${outputPrefix}.json and ${outputPrefix}.env`);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
