import '../../core/auto_category.dart';
import '../../core/money.dart' show toCents;
import '../accounts/accounts_repository.dart' show CategoryType;

/// Local guesses from OCR text for the Instant Local Preview in SCR-04. Lightweight mirror of
/// `apps/api/src/lib/parsers/receipt.ts`; the server remains the source of truth when creating Inbox Review candidates,
/// so results here are preview-only (never save or mutate balances). Every field may be null.
class ReceiptGuess {
  const ReceiptGuess({this.amount, this.merchant, this.date, this.categoryIcon});

  /// DECIMAL(15,2) as a string ("22500.00").
  final String? amount;
  final String? merchant;
  final DateTime? date;

  /// System category icon key ("belanja").
  final String? categoryIcon;

  bool get isEmpty => amount == null && merchant == null && date == null;
}

/// "15.000" / "15.000,00" / "15,000.00" / "15000" -> "15000.00". A separator followed by exactly 1-2 digits is decimal;
/// otherwise a thousands separator. Null if not a positive amount within DECIMAL(15,2).
String? normalizeRupiah(String raw) {
  final s = raw.trim().replaceFirst(RegExp(r'[.,]+$'), '');
  if (!RegExp(r'^\d[\d.,]*$').hasMatch(s)) return null;
  final decimal = RegExp(r'^(.*\d)[.,](\d{1,2})$').firstMatch(s);
  var whole = decimal?.group(1) ?? s;
  final cents = (decimal?.group(2) ?? '00').padRight(2, '0');
  // Thousands groups must be exactly 3 digits ("1.50.000" is not money).
  if (RegExp(r'[.,]').hasMatch(whole) && !RegExp(r'^\d{1,3}([.,]\d{3})+$').hasMatch(whole)) return null;
  whole = whole.replaceAll(RegExp(r'[.,]'), '').replaceFirst(RegExp(r'^0+(?=\d)'), '');
  if (whole.length > 13) return null;
  final value = '$whole.$cents';
  return RegExp('[1-9]').hasMatch(value) ? value : null;
}

// Highest priority first. "Subtotal", item count, cash, and change are not totals.
final _totalLines = <RegExp>[
  RegExp(r'\bgrand\s*total\b', caseSensitive: false),
  RegExp(r'\btotal\s*(bayar|belanja|harga|pembayaran|tagihan|transaksi)\b|\bamount\s+due\b|\btotal\s+due\b', caseSensitive: false),
  RegExp(r'\btotal\b', caseSensitive: false),
  RegExp(r'\b(jumlah(\s+bayar)?|tagihan)\b', caseSensitive: false),
];
final _notTotal = RegExp(
  r'sub\s*-?\s*total|total\s*(item|qty|disc|diskon|hemat|kuantitas)|kembali|kembalian|tunai|\bcash\b|change|\bdisc|diskon|\bppn\b|pajak|\btax\b|\bdpp\b|\bpoin\b|\bpoints?\b|tabungan',
  caseSensitive: false,
);
final _number = RegExp(r'(?:Rp\.?\s*)?(\d{1,3}(?:[.,]\d{3})+(?:[.,]\d{2})?|\d{4,}(?:[.,]\d{2})?|\d{1,3}(?:[.,]\d{2})?)(?![\d.,]*%)', caseSensitive: false);

String? _amountOnLine(String line) {
  // The total is the rightmost number on its line.
  final found = [for (final m in _number.allMatches(line)) normalizeRupiah(m.group(1)!)].whereType<String>().toList();
  return found.isEmpty ? null : found.last;
}

String? _findTotal(List<String> lines) {
  for (final pattern in _totalLines) {
    final amounts = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!pattern.hasMatch(line) || _notTotal.hasMatch(line)) continue;
      // OCR often puts the amount of a two-column line on the next line.
      final next = i + 1 < lines.length && !_notTotal.hasMatch(lines[i + 1]) ? _amountOnLine(lines[i + 1]) : null;
      final a = _amountOnLine(line.replaceAll(pattern, ' ')) ?? next;
      if (a != null) amounts.add(a);
    }
    if (amounts.isNotEmpty) return amounts.reduce((max, a) => toCents(a) > toCents(max) ? a : max);
  }
  return null;
}

final _notMerchant = RegExp(
  r'\b(jl\.?|jln\.?|jalan|telp|tel\.|phone|hp\b|npwp|no\.|struk|receipt|kasir|cashier|tanggal|date|www\.|http|\.com|ruko|kec\.|kel\.|kota|blok)\b|\d{2}[/\-.]\d{2}|@',
  caseSensitive: false,
);

String? _findMerchant(List<String> lines) {
  for (final line in lines.take(4)) {
    final letters = line.replaceAll(RegExp(r'[^A-Za-z]'), '').length;
    final compact = line.replaceAll(RegExp(r'\s'), '').length;
    if (letters < 3 || letters / compact < 0.6 || _notMerchant.hasMatch(line)) continue;
    final clean = line.replaceAll(RegExp(r'\s{2,}'), ' ');
    return clean.length > 120 ? clean.substring(0, 120) : clean;
  }
  return null;
}

const _months = {
  'jan': 1,
  'feb': 2,
  'peb': 2,
  'mar': 3,
  'apr': 4,
  'mei': 5,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'agu': 8,
  'agt': 8,
  'ags': 8,
  'aug': 8,
  'sep': 9,
  'okt': 10,
  'oct': 10,
  'nov': 11,
  'nop': 11,
  'des': 12,
  'dec': 12,
};

DateTime? _findDate(String text, DateTime now) {
  int? y, m, d;
  RegExpMatch? r;
  if ((r = RegExp(r'\b(\d{4})[/\-.](\d{1,2})[/\-.](\d{1,2})\b').firstMatch(text)) != null) {
    (y, m, d) = (int.parse(r!.group(1)!), int.parse(r.group(2)!), int.parse(r.group(3)!));
  } else if ((r = RegExp(r'\b(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2}|\d{4})\b').firstMatch(text)) != null) {
    (d, m, y) = (int.parse(r!.group(1)!), int.parse(r.group(2)!), int.parse(r.group(3)!));
    if (m > 12 && d <= 12) (d, m) = (m, d); // US-style month/day format
  } else if ((r = RegExp(r'\b(\d{1,2})\s*[-\s]?\s*([A-Za-z]{3})[a-z]*\.?\s*[-\s]?\s*(\d{4}|\d{2})\b').firstMatch(text)) != null && _months.containsKey(r!.group(2)!.toLowerCase())) {
    (d, m, y) = (int.parse(r.group(1)!), _months[r.group(2)!.toLowerCase()]!, int.parse(r.group(3)!));
  }
  if (y == null || m == null || d == null) return null;
  if (y < 100) y += 2000;
  final day = DateTime(y, m, d);
  if (m < 1 || m > 12 || day.month != m) return null; // also rejects 31 Feb

  final time = RegExp(r'\b([01]?\d|2[0-3]):([0-5]\d)(?::([0-5]\d))?\b').firstMatch(text);
  final at = DateTime(y, m, d, time == null ? 12 : int.parse(time.group(1)!), time == null ? 0 : int.parse(time.group(2)!));
  // Misread years or future dates are noise; the server uses the upload time instead.
  final ageDays = now.difference(at).inDays;
  if (at.isAfter(now.add(const Duration(days: 1))) || ageDays > 400) return null;
  return at.isAfter(now) ? now : at;
}

/// Guesses Merchant, Amount, Date, and Category from receipt OCR text.
ReceiptGuess guessReceipt(String text, {DateTime? now}) {
  final lines = text.replaceAll(RegExp(r'\bT0TAL\b', caseSensitive: false), 'TOTAL').split(RegExp(r'\r?\n')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  final merchant = _findMerchant(lines);
  return ReceiptGuess(
    amount: _findTotal(lines),
    merchant: merchant,
    date: _findDate(text, now ?? DateTime.now()),
    categoryIcon: categoryHintFor(CategoryType.expense, merchant) ?? categoryHintFor(CategoryType.expense, lines.take(8).join(' ')),
  );
}
