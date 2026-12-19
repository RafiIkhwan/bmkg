import { describe, expect, it } from 'vitest';
import { envSchema } from '../src/config.ts';
import { createDb, runMigrations } from '../src/db/client.ts';
import { isLoopbackHost } from '../src/lib/release.ts';
import { ensureInitialAdmin } from '../src/lib/bootstrap-admin.ts';
import { moneySchema } from '../src/lib/http.ts';
import {
  balanceEffects,
  DAY_MS,
  computeTargetDateFromMonthly,
  estimateGoal,
  fitsDecimal15,
  fromCents,
  jakartaMonthIndex,
  jakartaMonthRange,
  monthlyAverage,
  netEffects,
  toCents,
  type BalanceEffect,
} from '../src/lib/ledger.ts';
import { hashPassword, verifyPassword } from '../src/lib/password.ts';

describe('password hashing', () => {
  it('verifies the right password and rejects a wrong one', async () => {
    const hash = await hashPassword('rahasia123');
    expect(hash.startsWith('$argon2id$')).toBe(true);
    expect(await verifyPassword('rahasia123', hash)).toBe(true);
    expect(await verifyPassword('rahasia124', hash)).toBe(false);
  });

  it('uses a fresh salt per hash and rejects malformed hashes', async () => {
    expect(await hashPassword('x')).not.toBe(await hashPassword('x'));
    expect(await verifyPassword('x', 'not-a-hash')).toBe(false);
  });
});

describe('moneySchema', () => {
  it.each([
    [0, '0'],
    ['150000', '150000'],
    [150000.5, '150000.5'],
    [' 99.99 ', '99.99'],
    ['9999999999999.99', '9999999999999.99'],
  ])('accepts %j', (input, expected) => {
    expect(moneySchema.parse(input)).toBe(expected);
  });

  it.each([-1, '-5', '1.005', 'abc', '', '1e5', '10000000000000', 0.1 + 0.2])('rejects %j', (input) => {
    expect(moneySchema.safeParse(input).success).toBe(false);
  });
});

describe('ledger (FR-003 balance math)', () => {
  const tx = (o: Partial<BalanceEffect>): BalanceEffect => ({ type: 'expense', accountId: 1, destinationAccountId: null, amount: '0', adminFee: '0', ...o });

  it('round-trips decimals through cents without float drift', () => {
    expect(fromCents(toCents('0.1') + toCents('0.2'))).toBe('0.30');
    expect(fromCents(toCents('-150000.5'))).toBe('-150000.50');
    expect(fromCents(toCents('9999999999999.99'))).toBe('9999999999999.99');
    expect(fitsDecimal15(toCents('9999999999999.99'))).toBe(true);
    expect(fitsDecimal15(toCents('10000000000000.00'))).toBe(false);
    expect(() => toCents('1e5')).toThrow();
  });

  it('income adds, expense subtracts', () => {
    expect(balanceEffects(tx({ type: 'income', amount: '1500.25' }))).toEqual(new Map([[1, 150025n]]));
    expect(balanceEffects(tx({ type: 'expense', amount: '1500.25' }))).toEqual(new Map([[1, -150025n]]));
  });

  it('transfer charges amount + admin fee to the source and credits the destination', () => {
    expect(balanceEffects(tx({ type: 'transfer', amount: '200000', adminFee: '1000', destinationAccountId: 2 }))).toEqual(
      new Map([[1, -20100000n], [2, 20000000n]]),
    );
  });

  it('net effect of an edit reverts the old version and applies the new one', () => {
    const before = tx({ type: 'expense', amount: '30000' });
    const after = tx({ type: 'transfer', amount: '20000', adminFee: '500', destinationAccountId: 2 });
    expect(netEffects(before, after)).toEqual(new Map([[1, 3000000n - 2050000n], [2, 2000000n]]));
    expect(netEffects(before, before)).toEqual(new Map([[1, 0n]]));
    expect(netEffects(after, null)).toEqual(new Map([[1, 2050000n], [2, -2000000n]]));
  });

  it('computes the Asia/Jakarta month window in UTC', () => {
    // 2026-11-30 18:00Z is already 1 December in Jakarta.
    expect(jakartaMonthRange(new Date('2026-11-30T18:00:00Z'))).toEqual({
      start: new Date('2026-11-30T17:00:00Z'),
      end: new Date('2026-12-31T17:00:00Z'),
    });
    expect(jakartaMonthRange(new Date('2026-12-31T16:59:59Z')).end).toEqual(new Date('2026-12-31T17:00:00Z'));
  });
});

describe('goal estimate (monthlyTarget / targetDate, three conditions)', () => {
  const now = new Date('2026-12-02T03:00:00Z'); // Rabu, 2 Des 2026 WIB
  const rp = (v: string) => toCents(v);

  it('monthlyTarget drives the estimate; surplus only flags exceedsSurplus', () => {
    const goal = { allocated: '1200000.00', target: '8000000.00', monthlyTarget: '850000.00', targetDate: '2027-08-02' };
    expect(estimateGoal(goal, rp('850000'), now)).toEqual({
      status: 'estimated', basis: 'monthlyTarget', months: 8, reachMonth: '2027-08', requiredMonthly: '850000.00', exceedsSurplus: false,
    });
    expect(estimateGoal(goal, rp('800000'), now)?.exceedsSurplus).toBe(true);
    expect(estimateGoal(goal, null, now)?.exceedsSurplus).toBe(false);
    // A partial month rounds up in exact cents.
    expect(estimateGoal({ allocated: '0', target: '1000', monthlyTarget: '300', targetDate: null }, null, now)).toMatchObject({ months: 4, reachMonth: '2027-04' });
    expect(estimateGoal({ allocated: '0', target: '1000.01', monthlyTarget: '1000', targetDate: null }, null, now)?.months).toBe(2);
  });

  it('reached, insufficient beyond 1200 months, and no estimate without either field', () => {
    expect(estimateGoal({ allocated: '600000', target: '600000', monthlyTarget: '100000', targetDate: null }, null, now)).toEqual({
      status: 'reached', basis: 'monthlyTarget', months: 0, reachMonth: '2026-12', requiredMonthly: null, exceedsSurplus: false,
    });
    expect(estimateGoal({ allocated: '0', target: '20000000', monthlyTarget: '100', targetDate: null }, null, now)).toMatchObject({
      status: 'insufficient', basis: 'monthlyTarget', months: null, reachMonth: null, requiredMonthly: '100.00',
    });
    expect(estimateGoal({ allocated: '600000', target: '600000', monthlyTarget: null, targetDate: null }, rp('100000'), now)).toBeNull();
    expect(estimateGoal({ allocated: '0', target: '100', monthlyTarget: null, targetDate: null }, null, now)).toBeNull();
  });

  it('manual targetDate: months left, whole-Rupiah need, past dates need it all now', () => {
    const goal = { allocated: '500000.00', target: '5000000.00', monthlyTarget: null, targetDate: '2027-06-30' };
    expect(estimateGoal(goal, 0n, now)).toEqual({
      status: 'estimated', basis: 'targetDate', months: 6, reachMonth: '2027-06', requiredMonthly: '750000.00', exceedsSurplus: true,
    });
    expect(estimateGoal(goal, rp('750000'), now)?.exceedsSurplus).toBe(false);
    expect(estimateGoal({ ...goal, targetDate: '2026-01-01' }, null, now)).toMatchObject({ months: 0, requiredMonthly: '4500000.00' });
    expect(estimateGoal({ allocated: '0', target: '1000000', monthlyTarget: null, targetDate: '2027-03-15' }, null, now)?.requiredMonthly).toBe('333334.00');
    expect(estimateGoal({ allocated: '600000', target: '600000', monthlyTarget: null, targetDate: '2027-01-01' }, null, now)).toMatchObject({
      status: 'reached', basis: 'targetDate', months: 0, reachMonth: '2026-12',
    });
  });

  it('computeTargetDateFromMonthly: ceil, clamp, reached today, >1200 is null', () => {
    expect(computeTargetDateFromMonthly({ allocated: '0', target: '1000000', monthlyTarget: '300000' }, '2026-01-31')).toEqual({
      months: 4, targetDate: '2026-05-31',
    });
    expect(computeTargetDateFromMonthly({ allocated: '1000000', target: '1000000', monthlyTarget: '300000' }, '2026-01-31')).toEqual({
      months: 0, targetDate: '2026-01-31',
    });
    expect(computeTargetDateFromMonthly({ allocated: '0', target: '120000', monthlyTarget: '100' }, '2026-01-15')?.months).toBe(1200);
    expect(computeTargetDateFromMonthly({ allocated: '0', target: '120001', monthlyTarget: '100' }, '2026-01-15')).toBeNull();
  });

  it('uses the Asia/Jakarta month and scales cashflow to a 30-day month', () => {
    expect(jakartaMonthIndex(new Date('2026-11-30T18:00:00Z'))).toBe(2026 * 12 + 11); // already December in WIB
    expect(monthlyAverage(rp('2700000'), 90 * DAY_MS)).toBe(rp('900000'));
    expect(monthlyAverage(rp('-300000'), 30 * DAY_MS)).toBe(rp('-300000'));
    expect(monthlyAverage(rp('1000'), 0)).toBe(rp('30000')); // guarded: never divides by zero
  });
});

describe('initial admin env config and bootstrap', () => {
  const baseEnv = {
    DATABASE_URL: 'mysql://bmkg:pass@127.0.0.1:3306/bmkg',
    JWT_SECRET: 'test-secret-that-is-at-least-32-characters-long',
    RECEIPT_ENCRYPTION_KEY: Buffer.alloc(32, 9).toString('base64'),
  };

  it('requires ADMIN_EMAIL and ADMIN_PASSWORD to be paired and normalizes ADMIN_EMAIL', () => {
    expect(envSchema.safeParse(baseEnv).success).toBe(true);
    expect(envSchema.safeParse({ ...baseEnv, ADMIN_EMAIL: 'admin@bmkg.test' }).success).toBe(false);
    expect(envSchema.safeParse({ ...baseEnv, ADMIN_PASSWORD: 'password123' }).success).toBe(false);
    expect(envSchema.safeParse({ ...baseEnv, ADMIN_EMAIL: 'admin@bmkg.test', ADMIN_PASSWORD: 'short' }).success).toBe(false);

    const parsed = envSchema.parse({
      ...baseEnv,
      ADMIN_EMAIL: '  Admin@BMKG.Test ',
      ADMIN_PASSWORD: 'password123',
      ADMIN_NAME: '',
    });
    expect(parsed.ADMIN_EMAIL).toBe('admin@bmkg.test');
    expect(parsed.ADMIN_NAME).toBe('Admin');
  });

  it('receipt key is required and must be base64 for exactly 32 bytes', () => {
    const without = { ...baseEnv, RECEIPT_ENCRYPTION_KEY: undefined };
    expect(envSchema.safeParse(without).success).toBe(false);
    expect(envSchema.safeParse({ ...baseEnv, RECEIPT_ENCRYPTION_KEY: Buffer.alloc(16).toString('base64') }).success).toBe(false);
    expect(envSchema.safeParse({ ...baseEnv, RECEIPT_ENCRYPTION_KEY: 'bukan-base64!!' }).success).toBe(false);
    expect(envSchema.safeParse({ ...baseEnv, RECEIPT_ENCRYPTION_KEY: '' }).success).toBe(false);
  });

  it('skips bootstrap when ADMIN_EMAIL/ADMIN_PASSWORD are omitted', async () => {
    const db = {} as Parameters<typeof ensureInitialAdmin>[0];
    expect(await ensureInitialAdmin(db, { ADMIN_NAME: 'Admin' })).toBe('skipped');
  });
});

describe('allowPublicKeyRetrieval loopback guard (test-only)', () => {
  it('recognises loopback hosts only', () => {
    for (const host of ['127.0.0.1', 'localhost', '::1', '[::1]']) expect(isLoopbackHost(host)).toBe(true);
    for (const host of ['db.example.com', '10.0.0.5', '192.168.1.10', 'mysql']) expect(isLoopbackHost(host)).toBe(false);
  });

  it('refuses to enable public-key retrieval for a non-loopback database', async () => {
    expect(() => createDb('mysql://bmkg:pass@db.example.com:3306/bmkg_test', { allowPublicKeyRetrieval: true })).toThrow(/loopback/);
    await expect(runMigrations('mysql://bmkg:pass@10.0.0.5:3306/bmkg_test', { allowPublicKeyRetrieval: true })).rejects.toThrow(/loopback/);
  });
});
