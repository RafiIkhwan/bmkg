/// Money stays a decimal string end to end (the API sends DECIMAL(15,2) as "150000.00");
/// we never round-trip through double.
library;

/// "1500000.50" -> "Rp 1.500.000,50"; "250000.00" -> "Rp 250.000".
String formatRupiah(String decimal) {
  final negative = decimal.startsWith('-');
  final parts = (negative ? decimal.substring(1) : decimal).split('.');
  final digits = parts[0].replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final grouped = digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  final cents = parts.length > 1 ? parts[1].padRight(2, '0') : '00';
  return '${negative ? '-' : ''}Rp $grouped${cents == '00' ? '' : ',$cents'}';
}

/// Ringkas untuk tooltip grafik: "1240000.00" -> "Rp 1,24 jt", "850000.00" -> "Rp 850 rb", "999.00" -> "Rp 999".
String formatRupiahCompact(String decimal) {
  final negative = decimal.startsWith('-');
  final rupiah = int.parse((negative ? decimal.substring(1) : decimal).split('.').first);
  String fmt(int v, int unit, String suffix) {
    // Dua desimal, nol di belakang dibuang; pembagian bilangan bulat (tanpa double).
    final hundredths = v * 100 ~/ unit;
    final whole = hundredths ~/ 100;
    final frac = (hundredths % 100).toString().padLeft(2, '0').replaceFirst(RegExp(r'0+$'), '');
    return '${frac.isEmpty ? '$whole' : '$whole,$frac'} $suffix';
  }

  final body = switch (rupiah) {
    >= 1000000000 => fmt(rupiah, 1000000000, 'M'),
    >= 1000000 => fmt(rupiah, 1000000, 'jt'),
    >= 1000 => fmt(rupiah, 1000, 'rb'),
    _ => '$rupiah',
  };
  return '${negative ? '-' : ''}Rp $body';
}

/// Keypad/field input "1.500.000" -> "1500000"; returns null when it is not a whole Rupiah amount.
String? parseRupiahInput(String input) {
  final digits = input.replaceAll(RegExp(r'[\s.]'), '').replaceFirst(RegExp(r'^Rp', caseSensitive: false), '');
  if (!RegExp(r'^\d{1,13}$').hasMatch(digits)) return null;
  return digits.replaceFirst(RegExp(r'^0+(?=\d)'), '');
}

/// "1500000" -> "1.500.000" for live thousand separators while typing.
String groupThousands(String digits) => digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');

/// "-150000.5" -> -15000050. Ints are 64-bit on Android/iOS, enough for DECIMAL(15,2).
int toCents(String decimal) {
  final negative = decimal.startsWith('-');
  final parts = (negative ? decimal.substring(1) : decimal).split('.');
  final cents = int.parse(parts[0]) * 100 + int.parse(parts.length > 1 ? parts[1].padRight(2, '0').substring(0, 2) : '0');
  return negative ? -cents : cents;
}

const monthsShort = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

/// "2027-08" -> "Agu 2027", shifted by [plusMonths].
String formatMonth(String yearMonth, {int plusMonths = 0}) {
  final parts = yearMonth.split('-');
  final index = int.parse(parts[0]) * 12 + int.parse(parts[1]) - 1 + plusMonths;
  return '${monthsShort[index % 12]} ${index ~/ 12}';
}

/// -15000050 -> "-150000.50".
String fromCents(int cents) {
  final abs = cents.abs();
  return '${cents < 0 ? '-' : ''}${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
}
