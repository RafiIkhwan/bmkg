import 'monitored_apps.dart';

/// FR-006 on-device pre-filter. Runs before anything touches the network: OTP/security and promo
/// text, notifications without a Rupiah amount, and apps the user did not pick never leave the phone.
///
/// The patterns are plain strings so the Android listener applies the very same rules before it
/// even buffers a notification (java.util.regex and Dart RegExp share this syntax; keep it to
/// \b, \s, \d, groups and alternation). The server repeats the check as defense in depth.
abstract final class NotificationPatterns {
  static const security =
      r'\b(otp|kode\s+(verifikasi|otp|rahasia|keamanan|aktivasi|akses)|verification\s+code|one[\s-]?time\s+password|pin|m-?pin|rahasiakan|jangan\s+(bagikan|berikan|beritahu|sebarkan)|kata\s+sandi|password)\b';
  static const promo =
      r'\b(promo|diskon|voucher|kupon|cashback\s+(hingga|s\.?d\.?|sampai|up\s+to)|gratis\s+ongkir|flash\s+sale|hemat\s+(hingga|s\.?d\.?|sampai)|potongan\s+(hingga|s\.?d\.?|sampai)|spesial\s+(buat|untuk)\s+kamu|hadiah\s+menanti|undian)\b';

  /// "Rp15.000", "Rp 15.000,00", "IDR 15,000.00".
  static const amount = r'(\bRp\.?|\bIDR)\s?\d';
}

enum LocalVerdict {
  /// Looks like a transaction from a picked app: may be sent to the server.
  send,

  /// OTP, PIN or other security text: dropped, never stored or sent.
  security,

  /// Promo or ad: dropped.
  promo,

  /// No Rupiah amount, so not a transaction: dropped.
  noAmount,

  /// From an app the user did not pick: dropped.
  notSelected,
}

final _security = RegExp(NotificationPatterns.security, caseSensitive: false);
final _promo = RegExp(NotificationPatterns.promo, caseSensitive: false);
final _amount = RegExp(NotificationPatterns.amount, caseSensitive: false);

LocalVerdict localVerdict({required String packageName, required String title, required String text, required Set<String> selectedAppIds}) {
  final app = appForPackage(packageName);
  if (app == null || !selectedAppIds.contains(app.id)) return LocalVerdict.notSelected;
  final full = '$title\n$text';
  if (_security.hasMatch(full)) return LocalVerdict.security;
  if (_promo.hasMatch(full)) return LocalVerdict.promo;
  if (!_amount.hasMatch(full)) return LocalVerdict.noAmount;
  return LocalVerdict.send;
}
