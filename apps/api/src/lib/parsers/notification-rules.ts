// FR-006 rule table: one entry per bank/e-wallet (skill `notification-parser-pattern`).
// When an app changes its notification wording, edit only that app's entry and its tests.
// Package names must stay in sync with apps/mobile/lib/features/notifications/monitored_apps.dart.

export type AppId = 'bca' | 'mandiri' | 'jago' | 'gopay' | 'ovo' | 'dana' | 'shopeepay';

export type AppRule = {
  id: AppId;
  label: string;
  /** Android package names that post this app's notifications. */
  packages: string[];
  /** Words that identify the user's matching account by name ("BCA", "Livin"). */
  accountKeywords: string[];
  /** Any match means money came in. A notification matching both lists has an unknown direction. */
  incoming: RegExp[];
  /** Any match means money went out. */
  outgoing: RegExp[];
  /** Tried in order; group 1 is the merchant (money out) or the sender (money in). */
  merchant: { out: RegExp[]; in: RegExp[] };
};

// A counterpart name: starts with a letter, stops before the usual trailing words or punctuation.
const NAME = String.raw`([A-Za-z][A-Za-z0-9&'.\- ]{1,48}?)`;
const END = String.raw`(?=\s+(?:berhasil|disetujui|approved|tercatat|diproses|selesai|sebesar|senilai|pada|tgl|tanggal|rp|idr|via|lewat|telah|sudah|menggunakan|pakai|dengan|untuk|dari|ke)\b|\s*[,!]|\.\s|\.?\s*$|\s*\n)`;
const after = (words: string) => new RegExp(String.raw`\b(?:${words})\s+${NAME}${END}`, 'i');

const M = {
  holder: after(String.raw`a\.?\s?n\.?|atas nama`),
  to: after('ke|kepada'),
  at: after('di|merchant'),
  from: after('dari'),
};

// Shared direction phrases. Top-ups are money in for an e-wallet but money out for a bank.
const IN = {
  received: /\b(menerima|terima|diterima)\b/i,
  moneyIn: /\b(dana|uang|transfer|saldo)\s+masuk\b/i,
  // Statement credit, any case ("Kredit Rp500.000"); a credit CARD is not money in.
  credit: /(?<!kartu\s)\b(kredit|credit)\b|\bCR\b/i,
  topUp: /\b(top[\s-]?up|isi\s+saldo)\b/i,
  refund: /\b(refund|pengembalian\s+dana)\b/i,
  incomeWord: /\bpemasukan\b/i,
};
const OUT = {
  payment: /\b(pembayaran|bayar|dibayar|membayar)\b/i,
  moneyOut: /\b(dana|uang|saldo)\s+keluar\b/i,
  // "Transfer Rp 50.000 ke Andi", but not "Transfer dari Budi ke rekening kamu" (no "dari" before "ke").
  transferTo: /\b(transfer|kirim|mengirim)\b(?:(?!\bdari\b)[^\n])*?\bke\b/i,
  debit: /(?<!kartu\s)\b(debit|debet)\b|\bDB\b/i,
  withdraw: /\btarik\s+tunai\b/i,
  qris: /\bqris\b/i,
  purchase: /\b(pembelian|beli)\b/i,
  expenseWord: /\bpengeluaran\b/i,
  topUp: IN.topUp,
};

export const APP_RULES: AppRule[] = [
  {
    id: 'bca',
    label: 'BCA',
    packages: ['com.bca', 'com.bca.mybca.omni.android'],
    accountKeywords: ['bca', 'mybca', 'bcamobile'],
    incoming: [IN.received, IN.moneyIn, IN.credit, IN.refund, IN.incomeWord],
    outgoing: [OUT.moneyOut, OUT.transferTo, OUT.payment, OUT.debit, OUT.withdraw, OUT.qris, OUT.purchase, OUT.expenseWord, OUT.topUp],
    merchant: { out: [M.holder, M.to, M.at], in: [M.from, M.holder] },
  },
  {
    id: 'mandiri',
    label: 'Mandiri',
    packages: ['id.bmri.livin'],
    accountKeywords: ['mandiri', 'livin', 'livinmandiri'],
    incoming: [IN.received, IN.moneyIn, IN.refund],
    outgoing: [OUT.moneyOut, OUT.transferTo, OUT.payment, OUT.withdraw, OUT.qris, OUT.purchase, OUT.topUp],
    merchant: { out: [M.to, M.at, M.holder], in: [M.from, M.holder] },
  },
  {
    id: 'jago',
    label: 'Jago',
    packages: ['com.jago.digitalBanking'],
    accountKeywords: ['jago', 'bankjago'],
    incoming: [IN.received, IN.moneyIn, IN.refund],
    outgoing: [OUT.moneyOut, OUT.transferTo, OUT.payment, OUT.qris, OUT.purchase, OUT.topUp],
    merchant: { out: [M.to, M.at], in: [M.from] },
  },
  {
    id: 'gopay',
    label: 'GoPay',
    packages: ['com.gojek.gopay', 'com.gojek.app'],
    accountKeywords: ['gopay', 'gojek'],
    incoming: [IN.received, IN.moneyIn, IN.topUp, IN.refund],
    outgoing: [OUT.payment, OUT.transferTo, OUT.moneyOut, OUT.purchase],
    merchant: { out: [M.to, M.at], in: [M.from] },
  },
  {
    id: 'ovo',
    label: 'OVO',
    packages: ['ovo.id'],
    accountKeywords: ['ovo'],
    incoming: [IN.received, IN.moneyIn, IN.topUp, IN.refund],
    outgoing: [OUT.payment, OUT.transferTo, OUT.moneyOut, OUT.purchase],
    merchant: { out: [M.at, M.to], in: [M.from] },
  },
  {
    id: 'dana',
    label: 'DANA',
    packages: ['id.dana'],
    accountKeywords: ['dana'],
    // "DANA masuk" is not a phrase DANA uses, so the shared "dana masuk" rule is safe here.
    incoming: [IN.received, IN.moneyIn, IN.topUp, IN.refund],
    outgoing: [OUT.payment, OUT.transferTo, OUT.moneyOut, OUT.purchase],
    merchant: { out: [M.to, M.at], in: [M.from] },
  },
  {
    id: 'shopeepay',
    label: 'ShopeePay',
    packages: ['com.shopee.id', 'com.shopeepay.id'],
    accountKeywords: ['shopeepay', 'shopee', 'spay'],
    incoming: [IN.received, IN.moneyIn, IN.topUp, IN.refund],
    outgoing: [OUT.payment, OUT.transferTo, OUT.moneyOut, OUT.purchase],
    merchant: { out: [M.at, M.to], in: [M.from] },
  },
];

const BY_PACKAGE = new Map(APP_RULES.flatMap((r) => r.packages.map((p) => [p, r] as const)));

export const ruleForPackage = (packageName: string) => BY_PACKAGE.get(packageName) ?? null;
export const ruleById = (id: string | null | undefined) => APP_RULES.find((r) => r.id === id) ?? null;
