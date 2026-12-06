// Kamus kata kunci -> kunci ikon kategori sistem (lihat src/defaults.ts). Urutan penting:
// "ShopeeFood" adalah makanan sebelum "Shopee" adalah belanja, "GrabFood" sebelum "Grab" transportasi.
import { FALLBACK_CATEGORY_ICON } from '../../defaults.ts';

const EXPENSE_HINTS: [icon: string, pattern: RegExp][] = [
  ['makan', /kopi|coffee|caf[eé]|kafe|resto|restoran|warung|warteg|makan|minum|bakso|ayam|geprek|pizza|burger|mcdonald|\bmcd\b|\bkfc\b|hokben|solaria|yoshinoya|domino|starbucks|janji jiwa|kenangan|tomoro|\bfore\b|chatime|mixue|gofood|grabfood|shopeefood|bakery|roti|\bmie\b|nasi|sate|seblak|martabak|boba|es teh|jajan|sarapan|lunch|dinner/i],
  ['transportasi', /gojek|goride|gocar|gotransit|\bgrab\b|grabbike|grabcar|maxim|indrive|bensin|pertamina|\bshell\b|spbu|parkir|\btol\b|e-?toll|\bkrl\b|commuter|\bmrt\b|\blrt\b|transjakarta|kereta|\bkai\b|whoosh|damri|bluebird|traveloka|tiket\.?com|airasia|garuda|citilink|lion air|pelni|ojek|angkot|transportasi/i],
  ['kos', /\bpln\b|listrik|token|pdam|pulsa|paket data|internet|wifi|indihome|biznet|iconnet|myrepublic|first ?media|telkomsel|\bxl\b|indosat|smartfren|by\.u|\baxis\b|\bbpjs\b|tagihan|\bkos\b|kost|kontrakan|sewa|cicilan|asrama/i],
  ['belanja', /indomaret|alfamart|alfamidi|supermarket|hypermart|superindo|lawson|family ?mart|circle ?k|shopee|tokopedia|tiktok ?shop|lazada|blibli|zalora|sociolla|minimarket|\bmart\b|transmart|\bhero\b|\bgiant\b|ace hardware|mitra ?10|informa|ikea|miniso|daiso|uniqlo|h&m|erafone|belanja/i],
  ['hiburan', /netflix|spotify|youtube|bioskop|\bcgv\b|\bxxi\b|cinema|steam|playstation|disney|vidio|hbo|wetv|prime video|apple music|joox|\bgame\b|top ?up|diamond|mobile legends|genshin|karaoke|konser|nonton|hiburan/i],
  ['kesehatan', /apotek|apotik|kimia farma|\bk-?24\b|guardian|watsons|klinik|rumah sakit|\brs\b|dokter|halodoc|alodokter|century|vitamin|obat|kesehatan/i],
  ['pendidikan', /gramedia|\bbuku\b|kursus|\bles\b|\bukt\b|\bspp\b|sekolah|kampus|universitas|ruangguru|zenius|skill ?academy|udemy|coursera|toefl|ielts|fotokopi|fotocopy|print|pendidikan/i],
];

const INCOME_HINTS: [icon: string, pattern: RegExp][] = [
  ['gaji', /gaji|salary|payroll|honor|freelance|upah|fee proyek|project|\bthr\b|komisi|lembur/i],
  ['cashback', /cash ?back|refund|pengembalian|reimburse|retur|rebate|voucher/i],
  ['hadiah', /hadiah|bonus|angpao|angpau|kado|hibah|giveaway|lomba|reward|undian/i],
  ['uang-saku', /uang saku|jajan|kiriman|orang ?tua|ortu|\bmama\b|\bpapa\b|ibu|bapak|beasiswa|transfer masuk/i],
];

const firstMatch = (hints: [string, RegExp][], text: string | null | undefined): string | null => {
  if (!text) return null;
  for (const [icon, pattern] of hints) if (pattern.test(text)) return icon;
  return null;
};

/** Default-category icon key for an expense, or null when nothing in [text] is recognised. */
export const expenseCategoryHint = (text: string | null | undefined) => firstMatch(EXPENSE_HINTS, text);

/** Default-category icon key for income, or null when nothing in [text] is recognised. */
export const incomeCategoryHint = (text: string | null | undefined) => firstMatch(INCOME_HINTS, text);

/**
 * Auto-Category Engine: the icon key of the system category for a new transaction.
 * The merchant wins over the note; nothing recognised falls back to "Lainnya", never null.
 */
export function resolveAutoCategory(type: 'income' | 'expense', note?: string | null, merchant?: string | null): string {
  const hint = type === 'expense' ? expenseCategoryHint : incomeCategoryHint;
  return hint(merchant) ?? hint(note) ?? FALLBACK_CATEGORY_ICON;
}
