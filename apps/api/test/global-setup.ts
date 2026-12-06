import { runMigrations } from '../src/db/client.ts';

export const TEST_DATABASE_URL =
  process.env.TEST_DATABASE_URL ?? 'mysql://bmkg:bmkg_dev_password@127.0.0.1:3306/bmkg_test';

export default async function setup() {
  await runMigrations(TEST_DATABASE_URL);
}
