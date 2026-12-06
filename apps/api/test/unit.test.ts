import { describe, expect, it } from 'vitest';
import { envSchema } from '../src/config.ts';
import { ensureInitialAdmin } from '../src/lib/bootstrap-admin.ts';
import { moneySchema } from '../src/lib/http.ts';
import {
  balanceEffects,
  DAY_MS,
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

describe('goal estimate (FR-004)', () => {
  const now = new Date('2026-12-02T03:00:00Z'); // Rabu, 2 Des 2026 WIB
  const rp = (v: string) => toCents(v);

  it('counts months at the current surplus (Figma: Laptop Baru → Agu 2027 · 8 bln lagi)', () => {
    const e = estimateGoal({ allocated: '1200000.00', target: '8000000.00', targetDate: '2027-08-31' }, rp('850000'), now);
    expect(e).toEqual({ status: 'estimated', months: 8, reachMonth: '2027-08', requiredMonthly: '850000.00' });
    // A partial month rounds up.
    expect(estimateGoal({ allocated: '0', target: '1000', targetDate: null }, rp('300'), now)).toMatchObject({ months: 4, reachMonth: '2027-04' });
  });

  it('surplus <= 0 is a clear status with the minimum monthly need, never Infinity (Figma: Liburan Bali)', () => {
    const goal = { allocated: '500000.00', target: '5000000.00', targetDate: '2027-06-30' };
    expect(estimateGoal(goal, 0n, now)).toEqual({ status: 'insufficient', months: null, reachMonth: null, requiredMonthly: '750000.00' });
    expect(estimateGoal(goal, rp('-200000'), now).status).toBe('insufficient');
    // Without a target date there is no monthly need to show.
    expect(estimateGoal({ ...goal, targetDate: null }, 0n, now).requiredMonthly).toBeNull();
    // A surplus of 1 sen would mean centuries: treated as not enough too.
    expect(estimateGoal(goal, 1n, now).status).toBe('insufficient');
  });

  it('handles reached goals, missing data, overdue targets and whole-Rupiah needs', () => {
    expect(estimateGoal({ allocated: '600000', target: '600000', targetDate: null }, 0n, now).status).toBe('reached');
    expect(estimateGoal({ allocated: '0', target: '100', targetDate: null }, null, now)).toMatchObject({ status: 'no_data', requiredMonthly: null });
    // Target already passed: the whole remainder is needed now.
    expect(estimateGoal({ allocated: '0', target: '900000', targetDate: '2026-01-01' }, null, now).requiredMonthly).toBe('900000.00');
    // 1.000.000 over 3 months rounds up to whole Rupiah.
    expect(estimateGoal({ allocated: '0', target: '1000000', targetDate: '2027-03-15' }, null, now).requiredMonthly).toBe('333334.00');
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

  it('skips bootstrap when ADMIN_EMAIL/ADMIN_PASSWORD are omitted', async () => {
    const db = {} as Parameters<typeof ensureInitialAdmin>[0];
    expect(await ensureInitialAdmin(db, { ADMIN_NAME: 'Admin' })).toBe('skipped');
  });
});
