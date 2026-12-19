import { fileURLToPath } from 'node:url';
import { drizzle } from 'drizzle-orm/mysql2';
import { migrate } from 'drizzle-orm/mysql2/migrator';
import mysql from 'mysql2/promise';
import { backfillPocketAccounts } from '../lib/pocket-accounts-backfill.ts';
import { isLoopbackHost } from '../lib/release.ts';
import * as schema from './schema.ts';

export type DbOptions = {
  /**
   * Test-only escape hatch for caching_sha2_password against a loopback MySQL.
   * Default off; enabling it for a non-loopback host throws. Production never sets this.
   */
  allowPublicKeyRetrieval?: boolean;
};

function connectionOptions(url: string, opts: DbOptions) {
  if (!opts.allowPublicKeyRetrieval) return { uri: url, timezone: 'Z' as const };
  const host = new URL(url).hostname;
  if (!isLoopbackHost(host)) {
    throw new Error('allowPublicKeyRetrieval may only be enabled for a loopback database host');
  }
  return { uri: url, timezone: 'Z' as const, allowPublicKeyRetrieval: true };
}

export function createDb(url: string, opts: DbOptions = {}) {
  // Small pool: the whole stack must fit in a 4 GiB VM.
  const pool = mysql.createPool({ ...connectionOptions(url, opts), connectionLimit: 10 });
  const db = drizzle({ client: pool, schema, mode: 'default' });
  return { db, pool };
}

export type Db = ReturnType<typeof createDb>['db'];
export type Tx = Parameters<Parameters<Db['transaction']>[0]>[0];

export async function runMigrations(url: string, opts: DbOptions = {}) {
  const connection = await mysql.createConnection(connectionOptions(url, opts));
  try {
    const db = drizzle({ client: connection, schema, mode: 'default' });
    await migrate(db, {
      migrationsFolder: fileURLToPath(new URL('../../drizzle', import.meta.url)),
    });
    // Fail-closed: if the multi-wallet backfill cannot place legacy allocations, startup
    // stops instead of serving inconsistent allocation data.
    await backfillPocketAccounts(db as unknown as Db);
  } finally {
    await connection.end();
  }
}
