/// Calendar dates on the Asia/Jakarta calendar, matching the API (apps/api/src/lib/calendar.ts).
/// Dates are plain `DateTime(y, m, d)` values; only their year/month/day matter.
library;

import 'money.dart' show monthsShort;

const monthsLong = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
const weekdaysLong = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];

/// Today in Asia/Jakarta (UTC+7, no DST), whatever the device time zone is.
DateTime jakartaToday([DateTime? now]) {
  final t = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 7));
  return DateTime(t.year, t.month, t.day);
}

/// "2026-12-02".
String ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// "2026-12-02" -> DateTime(2026, 12, 2).
DateTime parseYmd(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

/// "2 Des 2026".
String formatDate(DateTime d) => '${d.day} ${monthsShort[d.month - 1]} ${d.year}';

enum ReportPeriod {
  week('Minggu Ini', 'week'),
  month('Bulan Ini', 'month'),
  threeMonths('3 Bulan', '3months'),
  custom('Kustom', 'custom');

  const ReportPeriod(this.label, this.api);
  final String label;

  /// Value of the `period` query parameter.
  final String api;
}

/// Inclusive dates of a report period: the week starts Monday; 3 months = this month and the 2 before.
({DateTime from, DateTime to}) periodDates(ReportPeriod period, DateTime today) {
  final endOfMonth = DateTime(today.year, today.month + 1, 0);
  return switch (period) {
    ReportPeriod.week => () {
      final from = today.subtract(Duration(days: today.weekday - 1));
      return (from: from, to: DateTime(from.year, from.month, from.day + 6));
    }(),
    ReportPeriod.month => (from: DateTime(today.year, today.month), to: endOfMonth),
    ReportPeriod.threeMonths => (from: DateTime(today.year, today.month - 2), to: endOfMonth),
    ReportPeriod.custom => throw ArgumentError('custom has no fixed dates'),
  };
}
