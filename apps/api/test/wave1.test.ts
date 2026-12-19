import { describe, expect, it } from 'vitest';
import { matchAccountId } from '../src/lib/inbox.ts';
import { estimateGoal } from '../src/lib/ledger.ts';
import { pocketJson } from '../src/lib/finance.ts';
import { parseNotification } from '../src/lib/parsers/notification.ts';
import { ruleById } from '../src/lib/parsers/notification-rules.ts';
import { parseReceipt } from '../src/lib/parsers/receipt.ts';

describe('Wave 1 notification defense', () => {
  it.each([
    ['jago', 'Card limits', 'Your card limits are increasing to Rp 10.000.000'],
    ['gopay', 'GoPay', 'Pembayaran gagal Rp 32.000 karena saldonya kurang'],
    ['gopay', 'GoPay', 'Gak bisa bayar Rp 20.000, saldo tidak cukup'],
    ['bca', 'BCA', 'Yuk top up Rp 100.000 sekarang'],
    ['bca', 'BCA', 'Informasi Rp 100.000 untuk kamu'],
  ] as const)('rejects non-transaction %s', (id, title, text) => {
    expect(parseNotification(ruleById(id)!, title, text)).toMatchObject({ reason: 'non_transaction' });
  });
  it('keeps valid transactions, QRIS, top up and balance mentions', () => {
    expect(parseNotification(ruleById('jago')!, 'Jago', 'Uang keluar Rp35.000 ke GOJEK. Saldo Rp500.000')).toMatchObject({ kind: 'candidate', type: 'expense' });
    expect(parseNotification(ruleById('mandiri')!, 'Livin', 'Pembayaran QRIS Rp 25.000 di KOPI berhasil')).toMatchObject({ kind: 'candidate' });
    expect(parseNotification(ruleById('gopay')!, 'Top up berhasil', 'Top up Rp10.000 via BCA udah masuk')).toMatchObject({ kind: 'candidate', type: 'income' });
    expect(parseNotification(ruleById('bca')!, 'BCA', 'Transfer Rp 150.000 ke ANDI berhasil. Saldo Rp 2.000.000')).toMatchObject({ kind: 'candidate' });
  });
});

describe('Wave 1 wallet matcher', () => {
  const rows = [{ id: 1, name: 'myBCA' }, { id: 2, name: 'BankJago' }, { id: 3, name: 'GoPay Utama' }];
  it('matches aliases and compact names, never defaults', () => {
    expect(matchAccountId(rows, ruleById('jago')!.accountKeywords)).toBe(2);
    expect(matchAccountId(rows, ruleById('bca')!.accountKeywords)).toBe(1);
    expect(matchAccountId(rows, ruleById('ovo')!.accountKeywords)).toBeNull();
    expect(matchAccountId([...rows, { id: 4, name: 'Jago Lain' }], ruleById('jago')!.accountKeywords)).toBeNull();
  });
});

describe('Wave 1 supermarket receipts', () => {
  const now = new Date('2026-12-13T03:00:00Z');
  it.each([
    ['INDOMARET\nNPWP 01.234.567.8-999.000\nTOTAL BELANJA Rp 25.500\nTUNAI 50.000\nKEMBALI 24.500', '25500.00'],
    ['ALFAMART\nTelp 081234567890\nT0TAL 18.500\nPPN 1.500', '18500.00'],
    ['SUPERINDO\nGRAND TOTAL 125.000\nCASH 150.000', '125000.00'],
    ['YOGYA GRIYA\nTOTAL BAYAR\n75.500\nKEMBALI 4.500', '75500.00'],
  ])('reads %s', (text, amount) => expect(parseReceipt(text, now).amount).toBe(amount));
});

describe('Wave 1 goal estimate', () => {
  it('100 months does not overwrite targetDate', () => {
    const now = new Date('2026-12-12T03:00:00Z');
    expect(estimateGoal({ allocated: '0.00', target: '20000000.00', monthlyTarget: '200000.00', targetDate: '2035-04-12' }, 20000000n, now)).toMatchObject({ status: 'estimated', months: 100 });
    const p = { id: 1, userId: 1, name: 'Laptop', kind: 'goal', allocatedAmount: '0.00', targetAmount: '20000000.00', monthlyTarget: '200000.00', targetDate: '2035-04-12', lockedAt: null, isPriority: false, status: 'active', createdAt: now, updatedAt: now } as never;
    expect(pocketJson(p, 20000000n, now)).toMatchObject({ targetDate: '2035-04-12', estimate: { months: 100 } });
    expect(estimateGoal({ allocated: '0.00', target: '10000000.00', monthlyTarget: '1.00', targetDate: null }, 0n, now)?.status).toBe('insufficient');
  });
});
