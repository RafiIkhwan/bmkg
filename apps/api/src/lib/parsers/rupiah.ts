// Indonesian money text -> DECIMAL(15,2) string. Pure; shared by the notification and receipt parsers.

/**
 * "15.000" / "15.000,00" / "15,000.00" / "15000" / "1.500.000,5" -> "15000.00" ... "1500000.50".
 * A separator followed by exactly 1-2 trailing digits is the decimal mark; any other separator
 * groups thousands. Returns null for anything that is not a positive amount within DECIMAL(15,2).
 */
export function normalizeRupiah(raw: string): string | null {
  const s = raw.trim().replace(/[.,]+$/, '');
  if (!/^\d[\d.,]*$/.test(s)) return null;
  const decimal = /^(.*\d)[.,](\d{1,2})$/.exec(s);
  let whole = decimal ? decimal[1] : s;
  const cents = decimal ? decimal[2].padEnd(2, '0') : '00';
  // Thousands groups must be exactly 3 digits ("1.50.000" is not money).
  if (/[.,]/.test(whole) && !/^\d{1,3}([.,]\d{3})+$/.test(whole)) return null;
  whole = whole.replace(/[.,]/g, '').replace(/^0+(?=\d)/, '');
  if (whole.length > 13) return null;
  const value = `${whole}.${cents}`;
  return /[1-9]/.test(value) ? value : null;
}

/** "Rp15.000", "Rp 15.000,00", "IDR 15,000.00", "Rp. 15000". Group 1 is the number. */
export const RUPIAH_PATTERN = /(?:\bRp\.?|\bIDR)\s?(\d{1,3}(?:[.,]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)/gi;

/**
 * The transaction amount in a notification: the first Rupiah amount that is not a balance,
 * limit or fee ("Saldo Rp 1.200.000", "Biaya admin Rp2.500").
 */
export function findTransactionAmount(text: string): string | null {
  for (const m of text.matchAll(RUPIAH_PATTERN)) {
    const before = text.slice(Math.max(0, m.index - 24), m.index);
    if (/(saldo|sisa|limit|biaya(\s+admin)?|fee|poin)\W*(akhir|anda|kamu|tersedia)?\W*(sebesar|:)?\s*$/i.test(before)) continue;
    const amount = normalizeRupiah(m[1]);
    if (amount) return amount;
  }
  return null;
}
