import 'package:intl/intl.dart';

/// Format angka menjadi mata uang Rupiah, mis. `Rp 150.000`.
class CurrencyFormatter {
  CurrencyFormatter._();

  static final _formatter = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  static String format(num amount) => _formatter.format(amount);
}
