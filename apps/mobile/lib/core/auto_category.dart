import '../features/accounts/accounts_repository.dart';

/// Auto-Category Engine di sisi klien (real-time saat mengetik `Catatan`). Kamus ini cermin dari
/// `apps/api/src/lib/parsers/category-hints.ts`; server tetap menjadi sumber kebenaran saat menyimpan.
/// Urutan penting: "ShopeeFood" makanan sebelum "Shopee" belanja, "GrabFood" sebelum "Grab".
final _expense = <(String, RegExp)>[
  (
    'makan',
    RegExp(
      r'kopi|coffee|caf[eé]|kafe|resto|restoran|warung|warteg|makan|minum|bakso|ayam|geprek|pizza|burger|mcdonald|\bmcd\b|\bkfc\b|hokben|solaria|yoshinoya|domino|starbucks|janji jiwa|kenangan|tomoro|\bfore\b|chatime|mixue|gofood|grabfood|shopeefood|bakery|roti|\bmie\b|nasi|sate|seblak|martabak|boba|es teh|jajan|sarapan|lunch|dinner',
      caseSensitive: false,
    ),
  ),
  (
    'transportasi',
    RegExp(
      r'gojek|goride|gocar|gotransit|\bgrab\b|grabbike|grabcar|maxim|indrive|bensin|pertamina|\bshell\b|spbu|parkir|\btol\b|e-?toll|\bkrl\b|commuter|\bmrt\b|\blrt\b|transjakarta|kereta|\bkai\b|whoosh|damri|bluebird|traveloka|tiket\.?com|airasia|garuda|citilink|lion air|pelni|ojek|angkot',
      caseSensitive: false,
    ),
  ),
  (
    'kos',
    RegExp(
      r'\bpln\b|listrik|token|pdam|pulsa|paket data|internet|wifi|indihome|biznet|iconnet|myrepublic|first ?media|telkomsel|\bxl\b|indosat|smartfren|by\.u|\baxis\b|\bbpjs\b|tagihan|\bkos\b|kost|kontrakan|sewa|cicilan|asrama',
      caseSensitive: false,
    ),
  ),
  (
    'belanja',
    RegExp(
      r'indomaret|alfamart|alfamidi|supermarket|hypermart|superindo|lawson|family ?mart|circle ?k|shopee|tokopedia|tiktok ?shop|lazada|blibli|zalora|sociolla|minimarket|\bmart\b|transmart|\bhero\b|\bgiant\b|ace hardware|mitra ?10|informa|ikea|miniso|daiso|uniqlo|h&m|erafone|belanja',
      caseSensitive: false,
    ),
  ),
  (
    'hiburan',
    RegExp(
      r'netflix|spotify|youtube|bioskop|\bcgv\b|\bxxi\b|cinema|steam|playstation|disney|vidio|hbo|wetv|prime video|apple music|joox|\bgame\b|top ?up|diamond|mobile legends|genshin|karaoke|konser|nonton',
      caseSensitive: false,
    ),
  ),
  ('kesehatan', RegExp(r'apotek|apotik|kimia farma|\bk-?24\b|guardian|watsons|klinik|rumah sakit|\brs\b|dokter|halodoc|alodokter|century|vitamin|obat', caseSensitive: false)),
  (
    'pendidikan',
    RegExp(r'gramedia|\bbuku\b|kursus|\bles\b|\bukt\b|\bspp\b|sekolah|kampus|universitas|ruangguru|zenius|skill ?academy|udemy|coursera|toefl|ielts|fotokopi|fotocopy|print', caseSensitive: false),
  ),
];

final _income = <(String, RegExp)>[
  ('gaji', RegExp(r'gaji|salary|payroll|honor|freelance|upah|fee proyek|project|\bthr\b|komisi|lembur', caseSensitive: false)),
  ('cashback', RegExp(r'cash ?back|refund|pengembalian|reimburse|retur|rebate|voucher', caseSensitive: false)),
  ('hadiah', RegExp(r'hadiah|bonus|angpao|angpau|kado|hibah|giveaway|lomba|reward|undian', caseSensitive: false)),
  ('uang-saku', RegExp(r'uang saku|jajan|kiriman|orang ?tua|ortu|\bmama\b|\bpapa\b|ibu|bapak|beasiswa|transfer masuk', caseSensitive: false)),
];

/// Kunci ikon kategori sistem untuk [text], atau null bila tidak ada petunjuk yang cocok.
String? categoryHintFor(CategoryType type, String? text) {
  if (text == null || text.trim().isEmpty) return null;
  for (final (icon, pattern) in type == CategoryType.expense ? _expense : _income) {
    if (pattern.hasMatch(text)) return icon;
  }
  return null;
}

/// Kategori yang dipilih mesin untuk catatan ini: yang cocok, atau "Lainnya" bila tidak ada (tidak pernah null selama
/// "Lainnya" tersedia). Kategori terarsip dilewati. Daftar kosong menghasilkan null.
Category? autoCategoryFor(CategoryType type, String? note, Iterable<Category> categories) {
  final ofType = categories.where((c) => c.type == type && !c.isArchived).toList();
  Category? byIcon(String key) => ofType.where((c) => c.icon == key).firstOrNull;
  final hint = categoryHintFor(type, note);
  return (hint == null ? null : byIcon(hint)) ?? byIcon('lainnya');
}
