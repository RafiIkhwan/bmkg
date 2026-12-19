import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { drizzle } from 'drizzle-orm/mysql2';
import { migrate } from 'drizzle-orm/mysql2/migrator';
import mysql from 'mysql2/promise';
import { describe, expect, it } from 'vitest';
import { runMigrations } from '../src/db/client.ts';
import { isLoopbackHost } from '../src/lib/release.ts';

// Upgrade proof from the 0006 schema. Runs only against a disposable loopback database
// whose name starts with bmkg_test_migration; anything else is refused outright.
const MIGRATION_URL = process.env.TEST_MIGRATION_DATABASE_URL;

describe.skipIf(!MIGRATION_URL)('migration 0007 upgrade from 0006', () => {
  it('backfills pocket_accounts exactly and idempotently', { timeout: 120_000 }, async () => {
    const url = new URL(MIGRATION_URL!);
    const dbName = url.pathname.slice(1);
    if (!isLoopbackHost(url.hostname) || !dbName.startsWith('bmkg_test_migration')) {
      throw new Error('TEST_MIGRATION_DATABASE_URL must be loopback with a bmkg_test_migration* database name');
    }

    // A migrations folder truncated to 0000-0006, as the old release shipped it.
    const folder = mkdtempSync(join(tmpdir(), 'bmkg-migrations-0006-'));
    const source = fileURLToPath(new URL('../drizzle', import.meta.url));
    const journal = JSON.parse(readFileSync(join(source, 'meta/_journal.json'), 'utf8')) as {
      entries: { idx: number; tag: string }[];
    };
    for (const entry of journal.entries.filter((e) => e.idx <= 6)) {
      cpSync(join(source, `${entry.tag}.sql`), join(folder, `${entry.tag}.sql`));
    }
    cpSync(join(source, 'meta'), join(folder, 'meta'), { recursive: true });
    writeFileSync(
      join(folder, 'meta/_journal.json'),
      JSON.stringify({ ...journal, entries: journal.entries.filter((e) => e.idx <= 6) }, null, 2),
    );

    const connection = await mysql.createConnection({ uri: MIGRATION_URL!, timezone: 'Z', allowPublicKeyRetrieval: true });
    try {
      const [tables] = await connection.query<mysql.RowDataPacket[]>(
        'SELECT table_name AS name FROM information_schema.tables WHERE table_schema = ?',
        [dbName],
      );
      await connection.query('SET FOREIGN_KEY_CHECKS = 0');
      for (const t of tables) await connection.query(`DROP TABLE IF EXISTS \`${t.name}\``);
      await connection.query('SET FOREIGN_KEY_CHECKS = 1');

      await migrate(drizzle({ client: connection }), { migrationsFolder: folder });

      const insert = async (sql: string, params: unknown[]) => {
        const [res] = await connection.execute<mysql.ResultSetHeader>(sql, params as never[]);
        return res.insertId;
      };
      const user = (email: string, savingTarget: string | null = null) =>
        insert('INSERT INTO users (name, email, password_hash, monthly_saving_target) VALUES (?, ?, ?, ?)', [
          'Tester',
          email,
          'x',
          savingTarget,
        ]);
      const account = (userId: number, name: string, balance: string, isArchived: boolean, createdAt: string) =>
        insert('INSERT INTO accounts (user_id, name, type, balance, is_archived, created_at) VALUES (?, ?, ?, ?, ?, ?)', [
          userId,
          name,
          'bank',
          balance,
          isArchived ? 1 : 0,
          createdAt,
        ]);
      const pocket = (
        userId: number,
        name: string,
        kind: string,
        allocated: string,
        status: string,
        createdAt: string,
      ) =>
        insert(
          'INSERT INTO pockets (user_id, name, kind, allocated_amount, target_amount, status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [userId, name, kind, allocated, kind === 'goal' ? '2000000.00' : null, status, createdAt],
        );

      // Spec example: one active account, two pockets, deficit remainder on the same account.
      const u1 = await user('m1@test.bmkg', '777000.00');
      const bca = await account(u1, 'BCA', '1000000.00', false, '2026-01-01 00:00:00');
      const pocketA = await pocket(u1, 'A', 'pocket', '800000.00', 'active', '2026-01-02 00:00:00');
      const pocketB = await pocket(u1, 'B', 'goal', '800000.00', 'active', '2026-01-03 00:00:00');
      const oldTx = await insert(
        'INSERT INTO transactions (user_id, account_id, type, amount, transacted_at) VALUES (?, ?, ?, ?, ?)',
        [u1, bca, 'expense', '50000.00', '2026-01-04 00:00:00'],
      );

      // Largest active balance first, even when created later.
      const u2 = await user('m2@test.bmkg');
      const small = await account(u2, 'Kecil', '300000.00', false, '2026-01-01 00:00:00');
      const big = await account(u2, 'Besar', '900000.00', false, '2026-01-02 00:00:00');
      const pocketC = await pocket(u2, 'C', 'pocket', '1000000.00', 'active', '2026-01-03 00:00:00');

      // Only an archived account: it becomes the candidate, deficit included.
      const u3 = await user('m3@test.bmkg');
      const archivedOnly = await account(u3, 'Arsip', '400000.00', true, '2026-01-01 00:00:00');
      const pocketD = await pocket(u3, 'D', 'goal', '500000.00', 'completed', '2026-01-02 00:00:00');

      // No account at all: one archived holder wallet, reused for the second pocket.
      const u4 = await user('m4@test.bmkg');
      const pocketE = await pocket(u4, 'E', 'pocket', '250000.00', 'archived', '2026-01-01 00:00:00');
      const pocketF = await pocket(u4, 'F', 'pocket', '100000.00', 'active', '2026-01-02 00:00:00');

      // Active beats archived even when the archived balance is bigger.
      const u5 = await user('m5@test.bmkg');
      const activeSmall = await account(u5, 'Aktif', '100000.00', false, '2026-01-01 00:00:00');
      const archivedBig = await account(u5, 'ArsipBesar', '999000.00', true, '2026-01-01 00:00:00');
      const pocketG = await pocket(u5, 'G', 'pocket', '150000.00', 'active', '2026-01-02 00:00:00');

      await connection.end();
      await runMigrations(MIGRATION_URL!, { allowPublicKeyRetrieval: true });

      const check = await mysql.createConnection({ uri: MIGRATION_URL!, timezone: 'Z', allowPublicKeyRetrieval: true });
      try {
        const rowsOf = async (pocketId: number) => {
          const [rows] = await check.query<mysql.RowDataPacket[]>(
            'SELECT account_id AS accountId, allocated_amount AS amount FROM pocket_accounts WHERE pocket_id = ? ORDER BY account_id',
            [pocketId],
          );
          return rows.map((r) => [r.accountId, String(r.amount)]);
        };
        expect(await rowsOf(pocketA)).toEqual([[bca, '800000.00']]);
        expect(await rowsOf(pocketB)).toEqual([[bca, '800000.00']]);
        expect(await rowsOf(pocketC)).toEqual([
          [small, '100000.00'],
          [big, '900000.00'],
        ]);
        expect(await rowsOf(pocketD)).toEqual([[archivedOnly, '500000.00']]);
        expect(await rowsOf(pocketG)).toEqual([[activeSmall, '150000.00']]);
        expect(await rowsOf(pocketG)).not.toContainEqual([archivedBig, expect.anything()]);

        const [holders] = await check.query<mysql.RowDataPacket[]>(
          'SELECT id, name, type, balance, is_archived AS isArchived FROM accounts WHERE user_id = ?',
          [u4],
        );
        expect(holders).toHaveLength(1);
        expect(holders[0]).toMatchObject({ name: 'Alokasi Belum Terhubung', type: 'cash', isArchived: 1 });
        expect(String(holders[0].balance)).toBe('0.00');
        expect(await rowsOf(pocketE)).toEqual([[holders[0].id, '250000.00']]);
        expect(await rowsOf(pocketF)).toEqual([[holders[0].id, '100000.00']]);

        // SUM per pocket equals the legacy allocated_amount everywhere.
        const [sums] = await check.query<mysql.RowDataPacket[]>(
          `SELECT p.id, p.allocated_amount AS allocated, COALESCE(SUM(pa.allocated_amount), 0) AS placed
             FROM pockets p LEFT JOIN pocket_accounts pa ON pa.pocket_id = p.id GROUP BY p.id, p.allocated_amount`,
        );
        for (const row of sums) expect(String(row.placed)).toBe(String(row.allocated));

        // New columns: monthly_target/locked_at stay NULL (saving target is not copied),
        // old transactions get pocket_id NULL and deduction 0.00.
        const [pocketCols] = await check.query<mysql.RowDataPacket[]>(
          'SELECT monthly_target AS monthlyTarget, locked_at AS lockedAt FROM pockets WHERE user_id = ?',
          [u1],
        );
        expect(pocketCols.every((r) => r.monthlyTarget === null && r.lockedAt === null)).toBe(true);
        const [txCols] = await check.query<mysql.RowDataPacket[]>(
          'SELECT pocket_id AS pocketId, pocket_deduction_amount AS deduction FROM transactions WHERE id = ?',
          [oldTx],
        );
        expect(txCols[0].pocketId).toBeNull();
        expect(String(txCols[0].deduction)).toBe('0.00');

        // FK delete rule, unique/index and check constraints exist.
        const [fks] = await check.query<mysql.RowDataPacket[]>(
          `SELECT delete_rule AS deleteRule FROM information_schema.referential_constraints
            WHERE constraint_schema = ? AND table_name = 'transactions' AND referenced_table_name = 'pockets'`,
          [dbName],
        );
        expect(fks.map((r) => r.deleteRule)).toContain('SET NULL');
        const [indexes] = await check.query<mysql.RowDataPacket[]>(
          'SELECT DISTINCT index_name AS name FROM information_schema.statistics WHERE table_schema = ?',
          [dbName],
        );
        const indexNames = indexes.map((r) => r.name);
        expect(indexNames).toEqual(expect.arrayContaining(['pocket_accounts_uq', 'pocket_accounts_account_idx', 'transactions_pocket_idx']));
        const [checks] = await check.query<mysql.RowDataPacket[]>(
          "SELECT constraint_name AS name FROM information_schema.table_constraints WHERE constraint_schema = ? AND constraint_type = 'CHECK'",
          [dbName],
        );
        expect(checks.map((r) => r.name)).toEqual(
          expect.arrayContaining([
            'pockets_monthly_target_check',
            'pocket_accounts_allocated_amount_check',
            'transactions_pocket_deduction_amount_check',
          ]),
        );
        // Backfill writes no allocation history.
        const [history] = await check.query<mysql.RowDataPacket[]>('SELECT COUNT(*) AS n FROM pocket_allocations');
        expect(Number(history[0].n)).toBe(0);

        const [before] = await check.query<mysql.RowDataPacket[]>(
          'SELECT pocket_id AS pocketId, account_id AS accountId, allocated_amount AS amount FROM pocket_accounts ORDER BY pocket_id, account_id',
        );
        await check.end();
        // Second run: migrator skips 0007 and the backfill changes nothing.
        await runMigrations(MIGRATION_URL!, { allowPublicKeyRetrieval: true });
        const again = await mysql.createConnection({ uri: MIGRATION_URL!, timezone: 'Z', allowPublicKeyRetrieval: true });
        try {
          const [after] = await again.query<mysql.RowDataPacket[]>(
            'SELECT pocket_id AS pocketId, account_id AS accountId, allocated_amount AS amount FROM pocket_accounts ORDER BY pocket_id, account_id',
          );
          expect(after.map((r) => [r.pocketId, r.accountId, String(r.amount)])).toEqual(
            before.map((r) => [r.pocketId, r.accountId, String(r.amount)]),
          );
          const [holderCount] = await again.query<mysql.RowDataPacket[]>(
            'SELECT COUNT(*) AS n FROM accounts WHERE user_id = ?',
            [u4],
          );
          expect(Number(holderCount[0].n)).toBe(1);
        } finally {
          await again.end();
        }
      } catch (err) {
        await check.end().catch(() => {});
        throw err;
      }
    } finally {
      rmSync(folder, { recursive: true, force: true });
    }
  });
});
