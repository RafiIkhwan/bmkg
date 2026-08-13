import 'package:intl/intl.dart';

/// Helper format tanggal berbahasa Indonesia.
class DateFormatter {
  DateFormatter._();

  static final _dayMonthYear = DateFormat('d MMM yyyy', 'id_ID');
  static final _monthYear = DateFormat('MMMM yyyy', 'id_ID');
  static final _time = DateFormat('HH:mm', 'id_ID');

  static String dayMonthYear(DateTime date) => _dayMonthYear.format(date);

  static String monthYear(DateTime date) => _monthYear.format(date);

  static String time(DateTime date) => _time.format(date);
}
