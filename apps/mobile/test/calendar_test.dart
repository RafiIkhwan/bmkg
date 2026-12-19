import 'package:bmkg/core/calendar.dart';
import 'package:bmkg/features/reports/reports_repository.dart';
import 'package:bmkg/features/transactions/transaction_tile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('jakartaToday uses UTC+7 whatever the device zone is', () {
    expect(jakartaToday(DateTime.utc(2026, 11, 30, 16, 59)), DateTime(2026, 11, 30));
    expect(jakartaToday(DateTime.utc(2026, 11, 30, 17, 0)), DateTime(2026, 12, 1));
  });

  test('report periods match the API: Monday weeks, calendar months, 3 months across years', () {
    final wed = DateTime(2026, 12, 2);
    expect(periodDates(ReportPeriod.week, wed), (from: DateTime(2026, 11, 30), to: DateTime(2026, 12, 6)));
    expect(periodDates(ReportPeriod.week, DateTime(2026, 12, 6)).from, DateTime(2026, 11, 30)); // Sunday
    expect(periodDates(ReportPeriod.month, DateTime(2028, 2, 10)), (from: DateTime(2028, 2, 1), to: DateTime(2028, 2, 29)));
    expect(periodDates(ReportPeriod.threeMonths, DateTime(2027, 1, 20)), (from: DateTime(2026, 11, 1), to: DateTime(2027, 1, 31)));
    expect(ymd(DateTime(2027, 1, 5)), '2027-01-05');
    expect(parseYmd('2027-01-05'), DateTime(2027, 1, 5));
  });

  test('year period is Jan 1 to Dec 31, including leap years; custom capped at 366 days', () {
    expect(periodDates(ReportPeriod.year, DateTime(2028, 2, 29)), (from: DateTime(2028, 1, 1), to: DateTime(2028, 12, 31)));
    expect(ReportPeriod.year.api, 'year');
    expect(isCustomRangeAllowed(DateTime(2028, 1, 1), DateTime(2028, 12, 31)), isTrue); // 366, leap
    expect(isCustomRangeAllowed(DateTime(2027, 1, 1), DateTime(2028, 1, 1)), isTrue); // 366
    expect(isCustomRangeAllowed(DateTime(2027, 1, 1), DateTime(2028, 1, 2)), isFalse); // 367
    expect(isCustomRangeAllowed(DateTime(2027, 1, 2), DateTime(2027, 1, 1)), isFalse); // reversed
    expect(isCustomRangeAllowed(DateTime(2027, 5, 5), DateTime(2027, 5, 5)), isTrue);
  });

  test('custom range uses its own dates and compares by value', () {
    final a = ReportRange(ReportPeriod.custom, from: DateTime(2026, 3, 1), to: DateTime(2026, 3, 31));
    expect(a.dates(), (from: DateTime(2026, 3, 1), to: DateTime(2026, 3, 31)));
    expect(a, ReportRange(ReportPeriod.custom, from: DateTime(2026, 3, 1), to: DateTime(2026, 3, 31)));
    expect(const ReportRange(ReportPeriod.month), isNot(a));
  });

  test('history labels: today with time, yesterday, this year, another year', () {
    final now = DateTime(2026, 12, 2, 10);
    expect(historyWhen(DateTime(2026, 12, 2, 9, 5), now: now), 'Hari ini 09.05');
    expect(historyWhen(DateTime(2026, 12, 1, 23), now: now), 'Kemarin');
    expect(historyWhen(DateTime(2026, 11, 28), now: now), '28 Nov');
    expect(historyWhen(DateTime(2025, 11, 28), now: now), '28 Nov 2025');
  });
}
