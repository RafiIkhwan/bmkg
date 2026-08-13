/// Data hasil parsing dari notifikasi aplikasi rekening digital/bank yang
/// masuk ke perangkat.
class ParsedNotificationTransaction {
  const ParsedNotificationTransaction({
    required this.sourceApp,
    required this.amount,
    required this.isIncome,
    this.merchantOrSender,
    this.rawText,
  });

  final String sourceApp;
  final double amount;
  final bool isIncome;
  final String? merchantOrSender;
  final String? rawText;
}

/// Abstraksi untuk mendengarkan notifikasi sistem dari aplikasi
/// dompet digital/bank guna mencatat pemasukan & pengeluaran secara otomatis.
///
/// - Android: butuh `NotificationListenerService` (native) yang diekspos
///   lewat platform channel atau plugin (mis. `flutter_notification_listener`),
///   plus izin "Notification Access" dari pengguna.
/// - iOS: tidak didukung platform (tidak ada API publik untuk membaca
///   notifikasi aplikasi lain), sehingga fitur ini Android-only. Sediakan
///   fallback input manual/scan nota di iOS.
abstract class NotificationListenerService {
  Stream<ParsedNotificationTransaction> get onTransactionDetected;

  Future<bool> hasPermission();

  Future<void> requestPermission();

  Future<void> start();

  Future<void> stop();
}

/// TODO: implementasikan native channel Android
/// (NotificationListenerService + parsing per-aplikasi e-wallet/bank).
class AndroidNotificationListenerService implements NotificationListenerService {
  @override
  Stream<ParsedNotificationTransaction> get onTransactionDetected =>
      const Stream.empty();

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<void> requestPermission() async {
    throw UnimplementedError('Perlu implementasi native channel Android.');
  }

  @override
  Future<void> start() async {
    throw UnimplementedError('Perlu implementasi native channel Android.');
  }

  @override
  Future<void> stop() async {}
}
