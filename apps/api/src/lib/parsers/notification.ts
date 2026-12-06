import { expenseCategoryHint } from './category-hints.ts';
import type { AppRule } from './notification-rules.ts';
import { findTransactionAmount } from './rupiah.ts';

// Defense in depth: the app drops these on the device before anything touches the network
// (apps/mobile/lib/features/notifications/notification_filter.dart). The server checks again so
// a buggy or old client still never stores an OTP.
export const SECURITY_PATTERN =
  /\b(otp|kode\s+(verifikasi|otp|rahasia|keamanan|aktivasi|akses)|verification\s+code|one[\s-]?time\s+password|pin|m-?pin|rahasiakan|jangan\s+(bagikan|berikan|beritahu|sebarkan)|kata\s+sandi|password)\b/i;
export const PROMO_PATTERN =
  /\b(promo|diskon|voucher|kupon|cashback\s+(hingga|s\.?d\.?|sampai|up\s+to)|gratis\s+ongkir|flash\s+sale|hemat\s+(hingga|s\.?d\.?|sampai)|potongan\s+(hingga|s\.?d\.?|sampai)|spesial\s+(buat|untuk)\s+kamu|hadiah\s+menanti|undian)\b/i;

// Captured names that are not a merchant ("ke rekening kamu", "di aplikasi", "di kategori Belanja").
const NOT_A_NAME = /^(rekening|akun|saldo|kamu|anda|aplikasi|proses|nomor|no\.?|hp|sini|kantong|dompet|kategori)\b/i;
const STATED_CATEGORY = /\bdi\s+kategori\s+([A-Za-z][A-Za-z &/-]{1,40}?)(?:\s*[.,!]|\s*$)/i;

export type NotificationParse =
  | { kind: 'blocked'; reason: 'security' | 'promo' }
  | { kind: 'ignored'; reason: 'no_amount' }
  | {
      kind: 'candidate';
      /** Null when the wording did not say which way the money went. */
      type: 'income' | 'expense' | null;
      amount: string;
      merchant: string | null;
      /** Default-category icon key ("makan"), expenses only. */
      categoryIcon: string | null;
    };

export function screenNotification(text: string): 'security' | 'promo' | null {
  if (SECURITY_PATTERN.test(text)) return 'security';
  if (PROMO_PATTERN.test(text)) return 'promo';
  return null;
}

/**
 * Applies one app's rule. Anything with an amount becomes a candidate, even when the direction
 * or merchant is unclear: the user completes it in Inbox Review (safe fallback).
 */
export function parseNotification(rule: AppRule, title: string, text: string): NotificationParse {
  const full = `${title}\n${text}`;
  const blocked = screenNotification(full);
  if (blocked) return { kind: 'blocked', reason: blocked };

  const amount = findTransactionAmount(text) ?? findTransactionAmount(title);
  if (!amount) return { kind: 'ignored', reason: 'no_amount' };

  const isIn = rule.incoming.some((p) => p.test(full));
  const isOut = rule.outgoing.some((p) => p.test(full));
  const type = isIn === isOut ? null : isIn ? 'income' : 'expense';

  let merchant: string | null = null;
  const patterns = type === 'income' ? rule.merchant.in : type === 'expense' ? rule.merchant.out : [...rule.merchant.out, ...rule.merchant.in];
  for (const p of patterns) {
    const name = p.exec(text)?.[1]?.trim().replace(/\s{2,}/g, ' ');
    if (name && !NOT_A_NAME.test(name)) {
      merchant = name.slice(0, 120);
      break;
    }
  }
  // Only the merchant (or an explicitly stated category like "di kategori Belanja"): the full text names the app itself ("ShopeePay" would read as Belanja).
  const categorySource = merchant ?? STATED_CATEGORY.exec(text)?.[1]?.trim() ?? null;
  const categoryIcon = type === 'expense' ? expenseCategoryHint(categorySource) : null;
  return { kind: 'candidate', type, amount, merchant, categoryIcon };
}
