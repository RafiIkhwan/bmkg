import { expenseCategoryHint } from './category-hints.ts';
import type { AppRule } from './notification-rules.ts';
import { findTransactionAmount } from './rupiah.ts';

// Defense in depth: the app drops these on the device before anything touches the network
// (apps/mobile/lib/features/notifications/notification_filter.dart). The server checks again so
// a buggy or old client still never stores an OTP.
export const SECURITY_PATTERN =
  /\b(otp|kode\s+(verifikasi|otp|rahasia|keamanan|aktivasi|akses)|verification\s+code|one[\s-]?time\s+password|pin|m-?pin|rahasiakan|jangan\s+(bagikan|berikan|beritahu|sebarkan)|kata\s+sandi|password)\b/i;
// A promo OFFER ("promo cashback hingga ...", "voucher untuk kamu") is not the same as a discount
// already applied to a finished payment ("berhasil dengan potongan harga untuk member", "dengan
// voucher"): offer wording disqualifies a transaction unit, the bare promo word only blocks when
// no completed transaction is present at all. FAILURE also covers not-yet-finished money
// (menunggu / bare diproses / kami proses / diajukan / dalam N hari / diterbitkan; only telah/sudah/
// berhasil diproses is finished). NOTICE is card, bill,
// limit and due-date context: it blocks on its own, but never kills an explicit completed payment
// of that same bill or card. An explicit cancellation anywhere wins over an earlier success.
export const PROMO_PATTERN = /\b(promo|gratis\s+ongkir|flash\s+sale|spesial\s+(buat|untuk)\s+kamu|hadiah\s+menanti|undian|dapatkan|nikmati)\b|\b(cashback|hemat|potongan|diskon|voucher|kupon)\b.{0,40}\b(hingga|sd|sampai|up\s+to|berikutnya)\b|\b(mendapatkan|klaim|raih)\b.{0,30}\b(voucher|kupon|cashback|diskon|promo|hadiah)\b|\b(voucher|kupon|cashback|diskon)\b.{0,30}\b(diklaim|diaktifkan|berlaku|terbatas)\b|\b(voucher|kupon|cashback|diskon)\b.{0,30}\b(buat|untuk)\s+(kamu|anda)\b/i;
export const PROMO_WORD_PATTERN = /\b(diskon|voucher|kupon|cashback|potongan|hemat)\b/i;

// Captured names that are not a merchant ("ke rekening kamu", "di aplikasi", "di kategori Belanja").
const NOT_A_NAME = /^(rekening|akun|saldo|kamu|anda|aplikasi|proses|nomor|no\.?|hp|sini|kantong|dompet|kategori)\b|^(rp|idr)\.?\s?\d/i;
const STATED_CATEGORY = /\bdi\s+kategori\s+([A-Za-z][A-Za-z &/-]{1,40}?)(?:\s*[.,!]|\s*$)/i;

export const FAILURE_PATTERN = /\b(gagal|ditolak|dibatalkan|pembatalan|declined|failed|failure|unsuccessful|cancelled|canceled|insufficient|kedaluwarsa|kadaluarsa|expired|pending|processing|awaiting|unpaid|menunggu|tertunda|ditunda|diajukan|pengajuan|permintaan|diterbitkan)\b|\b(tidak|belum|tak|nggak|gak)\s+(berhasil|sukses|dapat|bisa|terproses|cukup|mencukupi|dibayar|terkirim|diterima|disetujui|terkonfirmasi|selesai|masuk|lunas|terbayar|tercatat|kembali|dikembalikan)\b|\bnot\s+(successful|completed|approved|processed)\b|\b(sedang|masih)\s+(diproses|berlangsung|dikonfirmasi|diverifikasi|memproses)\b|\bdalam\s+proses\b|\bakan\s+(diterima|dikirim|dibayar|diproses|masuk|ditransfer|dikembalikan|kembali)\b|(?:^\s*|[^\w\s]\s*|\b(?!(?:telah|sudah|udah)\b)\w+\s+)kami\s+(sedang\s+|masih\s+|akan\s+)?proses\b|(?:^\s*|[^\w\s]\s*|\b(?!(?:telah|sudah|udah|berhasil|selesai)\b)\w+\s+)diproses\b|\b(dalam|maksimal|maks|selambatnya)\s+(\w+\s+)?\d+(\s*-\s*\d+)?\s*(hari|jam|minggu)\b|\bdalam\s+beberapa\s+(hari|jam)\b|\b(refund|pengembalian(\s+dana)?)\b.{0,40}\b(disetujui|approved)\b|\b(memerlukan|perlu|butuh)\s+(persetujuan|konfirmasi|verifikasi)\b|\b(being\s+processed|in\s+progress|under\s+review)\b|\bsaldo(nya)?\s+kurang(?!\s+dari)\b|\bsaldo(nya)?\b.{0,24}\bkurang\s+untuk\b/i;
export const CANCELLED_PATTERN = /\b(dibatalkan|cancelled|canceled)\b/i;
export const NOTICE_PATTERN = /\b(card\s+limits?|increasing\s+to|limit|kartu\s+(kredit|debit)|tagihan|jatuh\s+tempo|pinjaman)\b/i;
export const CALL_TO_ACTION_PATTERN = /\b(yuk|ayo|segera|jangan\s+lupa|buruan|pengingat)\b.{0,40}\b(top[\s-]?up|isi\s+saldo|bayar|pembayaran)\b|\b(top[\s-]?up|isi\s+saldo)\b.{0,40}\b(sekarang|nikmati|yuk|ayo)\b|\b(bayar|lunasi)\s+sekarang\b/i;
/** Wording that says money actually moved. Mutasi debit/kredit only in statement phrasing, never bare "kartu kredit".
 * Approval counts only scoped to a transaction word ("transaksi kartu ... disetujui"), never bare:
 * an approved card application, loan or refund has moved no money, so refund/pengembalian are not
 * completed on their own either -- a refund counts when it is diterima / sudah masuk / berhasil. */
export const COMPLETED_PATTERN = /\b(berhasil|sukses|successful|successfully|completed|lunas|terbayar)\b|\b(uang|dana|saldo|transfer|refund)\s+(masuk|keluar)\b|\b(menerima|terima|diterima)\b|\b(udah|sudah|telah)\s+(masuk|diterima|dibayar|tercatat|terkirim|diproses)\b|\bselesai\s+diproses\b|\b(transaksi|pembayaran|pembelian|transfer|top[\s-]?up|transaction|payment|purchase)\b.{0,60}\b(disetujui|approved|tercatat)\b|\b(disetujui|approved)\b.{0,30}\b(transaksi|pembayaran|pembelian|transfer|transaction|payment|purchase)\b|\b(pengeluaran|pemasukan)\s+sebesar\b|^\s*(debit|debet|kredit|credit)\b|\b(mutasi|transaksi|dana|uang)\s+(debit|debet|kredit)\b|\b(debit|debet|kredit)\s+(sebesar|senilai|pada|di|dari|ke)\b/i;
const AMOUNT_PATTERN = /(\bRp\.?|\bIDR)\s?\d/i;

/**
 * Clauses of a notification. Sentence punctuation separates clauses, but a dot or comma between
 * digits belongs to the amount ("Rp 150.000,00") and abbreviations ("s.d.", "Rp.") are not ends.
 * Mirrored in notification_filter.dart and NotificationStore.kt; keep the three in sync.
 */
export function notificationClauses(text: string): string[] {
  const clean = text.replace(/\bs\.\s?d\./gi, 'sd').replace(/\bRp\./gi, 'Rp');
  const clauses: string[] = [];
  let current = '';
  for (let i = 0; i < clean.length; i++) {
    const ch = clean[i];
    const digit = (c: string | undefined) => c !== undefined && c >= '0' && c <= '9';
    const separator = '\n;!?'.includes(ch) || ('.,'.includes(ch) && !(digit(clean[i - 1]) && digit(clean[i + 1])));
    if (separator) {
      if (current.trim()) clauses.push(current.trim());
      current = '';
    } else current += ch;
  }
  if (current.trim()) clauses.push(current.trim());
  return clauses;
}

const CONFIRMED_TRANSACTION = /\b(transaksi|pembayaran|transfer|pembelian|top[\s-]?up|transaction|payment|purchase)\b[^\n]{0,60}\b(berhasil|sukses|disetujui|approved|tercatat|diproses)\b|\b(berhasil|sukses|disetujui|approved)\b[^\n]{0,30}\b(transaksi|pembayaran|transfer|pembelian|top[\s-]?up|transaction|payment|purchase)\b/i;

export type NotificationParse =
  | { kind: 'blocked'; reason: 'security' | 'promo' | 'non_transaction' }
  | { kind: 'ignored'; reason: 'no_amount' | 'non_transaction' }
  | {
      kind: 'candidate';
      /** Null when the wording did not say which way the money went. */
      type: 'income' | 'expense' | null;
      amount: string;
      merchant: string | null;
      /** Default-category icon key ("makan"), expenses only. */
      categoryIcon: string | null;
    };

/**
 * The units a completed transaction may occupy: one clause, or a short amount-less status clause
 * ("Pembayaran Berhasil", "Berhasil!") joined to the ONE amount clause right next to it. Titles put
 * the status in its own clause and the amount in the body, so clause-only matching dropped real
 * payments that carried a promo footer; joining anything wider would let a footer ride along.
 * Mirrored in notification_filter.dart and NotificationStore.kt; keep the three in sync.
 */
function transactionUnits(clauses: string[]): string[] {
  const status = (c: string) =>
    !AMOUNT_PATTERN.test(c) && c.length <= 80 && COMPLETED_PATTERN.test(c) && !FAILURE_PATTERN.test(c) && !PROMO_PATTERN.test(c) && !CALL_TO_ACTION_PATTERN.test(c);
  const units: string[] = [];
  clauses.forEach((c, i) => {
    units.push(c);
    const next = clauses[i + 1];
    if (next && ((status(c) && AMOUNT_PATTERN.test(next)) || (AMOUNT_PATTERN.test(c) && status(next)))) units.push(`${c} ${next}`);
  });
  return units;
}

/** A clean completed transaction: money-moved wording plus an amount, no failure/pending, promo offer or call to action in that same unit. */
export function completedTransactionUnit(text: string): string | null {
  return (
    transactionUnits(notificationClauses(text)).find(
      (u) => COMPLETED_PATTERN.test(u) && AMOUNT_PATTERN.test(u) && !FAILURE_PATTERN.test(u) && !PROMO_PATTERN.test(u) && !CALL_TO_ACTION_PATTERN.test(u),
    ) ?? null
  );
}

/**
 * Clause semantics, not whole-text keywords: security text and an explicit cancellation always
 * block. A clean completed transaction unit wins over promo, warning, bill or call-to-action
 * footers in other clauses ("... berhasil. Saldo kurang dari Rp 50.000", "Pembayaran Berhasil /
 * Rp50.000 di KOPI. Promo cashback hingga Rp10.000"). Without one, a failure/pending, promo,
 * card/bill notice or call-to-action clause blocks. "Saldo kurang dari X" is a balance warning,
 * not a failure.
 */
export function screenNotification(text: string): 'security' | 'promo' | 'non_transaction' | null {
  if (SECURITY_PATTERN.test(text)) return 'security';
  if (CANCELLED_PATTERN.test(text)) return 'non_transaction';
  const clauses = notificationClauses(text);
  if (completedTransactionUnit(text)) return null;
  if (clauses.some((c) => FAILURE_PATTERN.test(c))) return 'non_transaction';
  if (clauses.some((c) => PROMO_PATTERN.test(c) || PROMO_WORD_PATTERN.test(c))) return 'promo';
  if (clauses.some((c) => NOTICE_PATTERN.test(c) || CALL_TO_ACTION_PATTERN.test(c))) return 'non_transaction';
  return null;
}

/**
 * Applies one app's rule. A candidate needs a positive amount and transaction semantics
 * (at least one direction); ambiguous direction still goes to Inbox Review with type null.
 */
export function parseNotification(rule: AppRule, title: string, text: string): NotificationParse {
  const full = `${title}\n${text}`;
  const blocked = screenNotification(full);
  if (blocked) return { kind: 'blocked', reason: blocked };

  // The amount of the transaction that rescued this notification first: a warning or footer
  // amount ("Saldo kurang dari Rp50.000. Pembayaran Rp25.000 berhasil") must not win.
  const unit = completedTransactionUnit(full);
  const amount = (unit ? findTransactionAmount(unit) : null) ?? findTransactionAmount(text) ?? findTransactionAmount(title);
  if (!amount) return { kind: 'ignored', reason: 'no_amount' };

  const isIn = rule.incoming.some((p) => p.test(full));
  const isOut = rule.outgoing.some((p) => p.test(full));
  if (!isIn && !isOut && !CONFIRMED_TRANSACTION.test(full)) return { kind: 'ignored', reason: 'non_transaction' };
  const type = isIn === isOut ? null : isIn ? 'income' : 'expense';

  // Merchant from the rescuing unit only when there is one: a warning clause ("Saldo kurang dari
  // Rp100.000. Uang masuk Rp500.000 dari IBU") must not donate "Rp100.000" as the sender.
  const merchantSource = unit ?? text;
  let merchant: string | null = null;
  const patterns = type === 'income' ? rule.merchant.in : type === 'expense' ? rule.merchant.out : [...rule.merchant.out, ...rule.merchant.in];
  for (const p of patterns) {
    const name = p.exec(merchantSource)?.[1]?.trim().replace(/\s{2,}/g, ' ');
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
