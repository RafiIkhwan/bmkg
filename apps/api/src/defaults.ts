// System categories (read-only for users): 9 expense + 5 income.
// `icon` is a stable key that clients map to the `category/<slug>` token slug (docs/DESIGN-BRIEF.md §7.2).
// "Biaya Admin" is reserved for internal transfer fees (FR-003) and hidden from the manual picker in the app.
export const DEFAULT_CATEGORIES = [
  { name: 'Makan & Minum', type: 'expense', icon: 'makan' },
  { name: 'Transportasi', type: 'expense', icon: 'transportasi' },
  { name: 'Kos & Tagihan', type: 'expense', icon: 'kos' },
  { name: 'Belanja', type: 'expense', icon: 'belanja' },
  { name: 'Hiburan', type: 'expense', icon: 'hiburan' },
  { name: 'Pendidikan', type: 'expense', icon: 'pendidikan' },
  { name: 'Kesehatan', type: 'expense', icon: 'kesehatan' },
  { name: 'Biaya Admin', type: 'expense', icon: 'admin' },
  { name: 'Lainnya', type: 'expense', icon: 'lainnya' },
  { name: 'Uang Saku', type: 'income', icon: 'uang-saku' },
  { name: 'Gaji & Freelance', type: 'income', icon: 'gaji' },
  { name: 'Hadiah & Bonus', type: 'income', icon: 'hadiah' },
  { name: 'Cashback & Refund', type: 'income', icon: 'cashback' },
  { name: 'Lainnya', type: 'income', icon: 'lainnya' },
] as const;

/** Icon key used when no hint matches (never `null`). */
export const FALLBACK_CATEGORY_ICON = 'lainnya';
