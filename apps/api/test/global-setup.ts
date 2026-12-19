import { runMigrations } from '../src/db/client.ts';
import { isLoopbackHost } from '../src/lib/release.ts';

export const TEST_DATABASE_URL =
  process.env.TEST_DATABASE_URL ?? 'mysql://bmkg:bmkg_dev_password@127.0.0.1:3306/bmkg_test';

// The local test MySQL uses caching_sha2_password over loopback without TLS, which needs
// public-key retrieval. That is enabled only here, only for a loopback test database;
// createDb/runMigrations throw if it is ever requested for a non-loopback host.
export const TEST_DB_OPTIONS = { allowPublicKeyRetrieval: isLoopbackHost(new URL(TEST_DATABASE_URL).hostname) };

export default async function setup() {
  await runMigrations(TEST_DATABASE_URL, TEST_DB_OPTIONS);
}
