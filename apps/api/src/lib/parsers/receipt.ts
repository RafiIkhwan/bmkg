import { toCents } from '../ledger.ts';
import { expenseCategoryHint } from './category-hints.ts';
import { normalizeRupiah } from './rupiah.ts';

// FR-007: guesses from on-device OCR text. Every field may be null; Inbox Review lets the user fill it.

export type ReceiptParse = {
  amount: string | null;
  merchant: string | null;
  /** Receipt date (and time when printed), as a UTC instant; null when none is readable. */
  transactedAt: Date | null;
  /** Default-category icon key ("belanja"). */
  categoryIcon: string | null;
};

const JAKARTA_OFFSET_MS = 7 * 3_600_000;

// Highest priority first. "Subtotal", item counts, cash paid and change are never the total.
const TOTAL_LINES: RegExp[] = [
  /\bgrand\s*total\b/i,
  /\btotal\s*(bayar|belanja|harga|pembayaran|tagihan|transaksi)\b|\bamount\s+due\b|\btotal\s+due\b/i,
  /\btotal\b/i,
  /\b(jumlah(\s+bayar)?|tagihan)\b/i,
];
const NOT_TOTAL = /sub\s*-?\s*total|total\s*(item|qty|disc|diskon|hemat|kuantitas)|kembali|kembalian|tunai|\bcash\b|change|\bdisc|diskon|\bppn\b|pajak|\btax\b|\bdpp\b|\bpoin\b|\bpoints?\b|tabungan/i;
// "45.500", "1,250,000.00", "45500", "Rp 45.500".
const NUMBER = /(?:Rp\.?\s*)?(\d{1,3}(?:[.,]\d{3})+(?:[.,]\d{2})?|\d{4,}(?:[.,]\d{2})?|\d{1,3}(?:[.,]\d{2})?)(?![\d.,]*%)/g;

function amountOnLine(line: string): string | null {
  // The total is the right-most figure on its line.
  const found = [...line.matchAll(NUMBER)].map((m) => normalizeRupiah(m[1])).filter((v): v is string => v !== null);
  return found.at(-1) ?? null;
}

function findTotal(lines: string[]): string | null {
  for (const pattern of TOTAL_LINES) {
    const amounts: string[] = [];
    lines.forEach((line, i) => {
      if (!pattern.test(line) || NOT_TOTAL.test(line)) return;
      // OCR often puts the figure of a two-column row on the next line.
      const a = amountOnLine(line.replace(pattern, ' ')) ?? (lines[i + 1] && !NOT_TOTAL.test(lines[i + 1]) ? amountOnLine(lines[i + 1]) : null);
      if (a) amounts.push(a);
    });
    if (amounts.length) return amounts.reduce((max, a) => (toCents(a) > toCents(max) ? a : max));
  }
  return null;
}

const NOT_MERCHANT = /\b(jl\.?|jln\.?|jalan|telp|tel\.|phone|hp\b|npwp|no\.|struk|receipt|kasir|cashier|tanggal|date|www\.|http|\.com|ruko|kec\.|kel\.|kota|blok)\b|\d{2}[/\-.]\d{2}|@/i;

function findMerchant(lines: string[]): string | null {
  for (const line of lines.slice(0, 4)) {
    const letters = line.replace(/[^A-Za-z]/g, '').length;
    if (letters < 3 || letters / line.replace(/\s/g, '').length < 0.6 || NOT_MERCHANT.test(line)) continue;
    return line.replace(/\s{2,}/g, ' ').slice(0, 120);
  }
  return null;
}

const MONTHS: Record<string, number> = {
  jan: 1, feb: 2, peb: 2, mar: 3, apr: 4, mei: 5, may: 5, jun: 6, jul: 7,
  agu: 8, agt: 8, ags: 8, aug: 8, sep: 9, okt: 10, oct: 10, nov: 11, nop: 11, des: 12, dec: 12,
};

function findDate(text: string, now: Date): Date | null {
  let y: number | undefined, m: number | undefined, d: number | undefined;
  let r: RegExpExecArray | null;
  if ((r = /\b(\d{4})[/\-.](\d{1,2})[/\-.](\d{1,2})\b/.exec(text))) [y, m, d] = [+r[1], +r[2], +r[3]];
  else if ((r = /\b(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2}|\d{4})\b/.exec(text))) {
    [d, m, y] = [+r[1], +r[2], +r[3]];
    if (m > 12 && d <= 12) [d, m] = [m, d]; // a US-style month/day print
  } else if ((r = /\b(\d{1,2})\s*[-\s]?\s*([A-Za-z]{3})[a-z]*\.?\s*[-\s]?\s*(\d{4}|\d{2})\b/.exec(text)) && MONTHS[r[2].toLowerCase()]) {
    [d, m, y] = [+r[1], MONTHS[r[2].toLowerCase()], +r[3]];
  }
  if (y === undefined || m === undefined || d === undefined) return null;
  if (y < 100) y += 2000;
  const day = new Date(Date.UTC(y, m - 1, d));
  if (m < 1 || m > 12 || day.getUTCMonth() !== m - 1) return null; // also rejects 31 Feb

  const time = /\b([01]?\d|2[0-3]):([0-5]\d)(?::([0-5]\d))?\b/.exec(text);
  const [hh, mm, ss] = time ? [+time[1], +time[2], +(time[3] ?? 0)] : [12, 0, 0];
  const at = new Date(Date.UTC(y, m - 1, d, hh, mm, ss) - JAKARTA_OFFSET_MS);
  // A misread year ("2019") or a future date is noise; Inbox Review falls back to the upload time.
  const ageMs = now.getTime() - at.getTime();
  if (ageMs < -86_400_000 || ageMs > 400 * 86_400_000) return null;
  // Printed today without a time: the upload moment is closer than noon.
  const sameDay = Math.floor((at.getTime() + JAKARTA_OFFSET_MS) / 86_400_000) === Math.floor((now.getTime() + JAKARTA_OFFSET_MS) / 86_400_000);
  if (!time && sameDay) return now;
  return at > now ? now : at;
}

export function parseReceipt(text: string, now = new Date()): ReceiptParse {
  const lines = text.replace(/\bT0TAL\b/gi, 'TOTAL').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  const merchant = findMerchant(lines);
  return {
    amount: findTotal(lines),
    merchant,
    transactedAt: findDate(text, now),
    categoryIcon: expenseCategoryHint(merchant) ?? expenseCategoryHint(lines.slice(0, 8).join(' ')),
  };
}
