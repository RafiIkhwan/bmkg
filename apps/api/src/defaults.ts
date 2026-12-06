// Kategori sistem (read-only untuk pengguna, REVAMP-PLAN §7): 9 pengeluaran + 5 pemasukan.
// `icon` adalah kunci stabil yang dipetakan klien ke slug token `category/<slug>` (docs/DESIGN-BRIEF.md §7.2).
// "Biaya Admin" khusus biaya Transfer Internal (FR-003) dan disembunyikan dari picker manual di aplikasi.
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

/** Kunci ikon yang dipakai saat tidak ada petunjuk yang cocok (tidak pernah `null`). */
export const FALLBACK_CATEGORY_ICON = 'lainnya';
