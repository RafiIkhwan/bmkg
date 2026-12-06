import { fileURLToPath } from 'node:url';
import { drizzle } from 'drizzle-orm/mysql2';
import { migrate } from 'drizzle-orm/mysql2/migrator';
import mysql from 'mysql2/promise';
import * as schema from './schema.ts';

export function createDb(url: string) {
  // Small pool: the whole stack must fit in a 4 GiB VM.
  const pool = mysql.createPool({ uri: url, connectionLimit: 10, timezone: 'Z' });
  const db = drizzle({ client: pool, schema, mode: 'default' });
  return { db, pool };
}

export type Db = ReturnType<typeof createDb>['db'];
export type Tx = Parameters<Parameters<Db['transaction']>[0]>[0];

export async function runMigrations(url: string) {
  const connection = await mysql.createConnection({ uri: url, timezone: 'Z' });
  try {
    await migrate(drizzle({ client: connection }), {
      migrationsFolder: fileURLToPath(new URL('../../drizzle', import.meta.url)),
    });
  } finally {
    await connection.end();
  }
}
