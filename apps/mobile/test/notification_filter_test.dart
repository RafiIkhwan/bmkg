import 'package:bmkg/core/api.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/notifications/monitored_apps.dart';
import 'package:bmkg/features/notifications/notification_bridge.dart';
import 'package:bmkg/features/notifications/notification_filter.dart';
import 'package:bmkg/features/notifications/notification_sync.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

final allApps = {for (final a in monitoredApps) a.id};

LocalVerdict verdict(String pkg, String text, {String title = '', Set<String>? selected}) => localVerdict(packageName: pkg, title: title, text: text, selectedAppIds: selected ?? allApps);

/// Per app: (a) keluar, (b) masuk, (c) promo, (d) OTP. Same wording as the server parser tests.
const samples = <String, ({String pkg, String out, String income, String promo, String otp})>{
  'bca': (
    pkg: 'com.bca',
    out: 'Transfer Rp 150.000,00 ke ANDI SUSANTO berhasil.',
    income: 'Dana masuk Rp 500.000,00 dari BUDI SANTOSO.',
    promo: 'Promo spesial! Cashback hingga Rp 50.000 untuk transaksi QRIS.',
    otp: 'Kode OTP BCA kamu 123456. RAHASIAKAN, jangan berikan kode ini ke siapa pun.',
  ),
  'mandiri': (
    pkg: 'id.bmri.livin',
    out: 'Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.',
    income: 'Kamu menerima transfer Rp 1.000.000 dari SITI AMINAH.',
    promo: "Diskon 50% pakai Livin' Sukha! Voucher terbatas.",
    otp: 'Kode verifikasi kamu 482913. Jangan bagikan kode ini.',
  ),
  'jago': (
    pkg: 'com.jago.digitalBanking',
    out: 'Uang keluar Rp35.000 ke GOJEK dari Kantong Utama.',
    income: 'Kamu menerima Rp200.000 dari RINA WIJAYA.',
    promo: 'Bunga hingga 4%? Cek promo Kantong Jago sekarang!',
    otp: 'Jangan berikan PIN dan OTP kepada siapa pun. Kode: 5521',
  ),
  'gopay': (
    pkg: 'com.gojek.gopay',
    out: 'Pembayaran Rp 32.000 ke Warung Bu Siti berhasil.',
    income: 'Kamu terima Rp50.000 dari Dimas Pratama.',
    promo: 'Voucher GoFood diskon s.d. Rp 25.000 khusus hari ini!',
    otp: 'Kode OTP GoPay kamu: 9182. Jangan kasih kode ini ke siapa pun.',
  ),
  'ovo': (
    pkg: 'ovo.id',
    out: 'Pembayaran Rp 15.000 di Indomaret Margonda berhasil.',
    income: 'Top Up OVO Cash Rp 200.000 berhasil.',
    promo: 'Cashback hingga 60% pakai OVO di merchant favoritmu!',
    otp: 'JANGAN BERIKAN kode ini kepada siapa pun. Kode verifikasi OVO: 4412',
  ),
  'dana': (
    pkg: 'id.dana',
    out: 'Kamu berhasil bayar Rp20.000 ke Alfamart pakai DANA.',
    income: 'Kamu menerima Rp75.000 dari Rizky lewat DANA.',
    promo: 'Ada voucher DANA Deals buat kamu, cek sekarang!',
    otp: 'Kode OTP DANA kamu 662781, berlaku 2 menit. Jangan bagikan ke siapa pun.',
  ),
  'shopeepay': (
    pkg: 'com.shopee.id',
    out: 'Pembayaran ShopeePay Rp 45.000 di Kopi Janji Jiwa berhasil.',
    income: 'Isi saldo ShopeePay Rp100.000 berhasil.',
    promo: 'Flash Sale 12.12! Gratis Ongkir + Cashback s.d. Rp 100.000',
    otp: '[Shopee] Kode verifikasi: 381920. JANGAN BERIKAN kode ini kepada siapa pun.',
  ),
};

void main() {
  test('the 7 priority apps are all covered', () {
    expect(monitoredApps.map((a) => a.label), ['BCA', 'Mandiri', 'Jago', 'GoPay', 'OVO', 'DANA', 'ShopeePay']);
    expect(samples.keys.toSet(), allApps);
  });

  for (final MapEntry(key: id, value: s) in samples.entries) {
    group('on-device filter · $id (FR-006)', () {
      test('(a) keluar is sent', () => expect(verdict(s.pkg, s.out), LocalVerdict.send));
      test('(b) masuk is sent', () => expect(verdict(s.pkg, s.income), LocalVerdict.send));
      test('(c) promo is dropped', () => expect(verdict(s.pkg, s.promo), LocalVerdict.promo));
      test('(d) OTP is blocked before the network', () => expect(verdict(s.pkg, s.otp), LocalVerdict.security));
    });
  }

  test('OTP in the title alone is enough to block', () {
    expect(verdict('com.bca', 'Transfer Rp 50.000', title: 'Kode OTP'), LocalVerdict.security);
  });

  test('no Rupiah amount, unpicked app and unknown app are dropped', () {
    expect(verdict('com.shopee.id', 'Pesanan kamu sudah dikirim'), LocalVerdict.noAmount);
    expect(verdict('com.bca', 'Transfer Rp 50.000 ke Andi', selected: {'gopay'}), LocalVerdict.notSelected);
    expect(verdict('com.whatsapp', 'Transfer Rp 50.000 ke Andi'), LocalVerdict.notSelected);
  });

  test('amount formats Rp15.000, Rp 15.000,00 and IDR 15,000.00 all count', () {
    for (final t in ['Bayar Rp15.000', 'Bayar Rp 15.000,00', 'Debit IDR 15,000.00']) {
      expect(verdict('com.bca', t), LocalVerdict.send, reason: t);
    }
    expect(verdict('com.bca', 'Financial Diary: Pengeluaran sebesar IDR 11,000.00 di kategori Belanja.', title: 'BCA mobile'), LocalVerdict.send);
    expect(verdict('com.gojek.gopay', 'Top up Rp10.000 via BCA Mobile banking udah masuk.', title: 'Top up berhasil'), LocalVerdict.send);
  });

  test('patterns stay in the syntax the Android listener (java.util.regex) shares', () {
    for (final p in [NotificationPatterns.security, NotificationPatterns.promo, NotificationPatterns.amount]) {
      expect(p, isNot(contains('(?<')), reason: 'no named groups'); // spelled differently in Java
      expect(p, isNot(contains(r'\p{')), reason: 'no Unicode classes');
    }
  });

  group('NotificationSync', () {
    late FakeNotificationBridge bridge;
    late FakeInboxRepo repo;
    late ProviderContainer c;

    void setUpWith(List<CapturedNotification> buffer, {bool enabled = true, Set<String>? apps}) {
      bridge = FakeNotificationBridge(permissionGranted: true, enabled: enabled, appIds: apps ?? {'bca', 'gopay'}, buffer: buffer);
      repo = FakeInboxRepo();
      c = ProviderContainer(overrides: [notificationBridgeProvider.overrideWithValue(bridge), inboxRepositoryProvider.overrideWithValue(repo)]);
      addTearDown(c.dispose);
    }

    test('sends transactions, never OTP or promo, and empties the buffer', () async {
      setUpWith([
        notif('1', 'com.bca', samples['bca']!.out),
        notif('2', 'com.bca', samples['bca']!.otp),
        notif('3', 'com.gojek.gopay', samples['gopay']!.promo),
        notif('4', 'com.gojek.gopay', samples['gopay']!.out),
        notif('5', 'ovo.id', samples['ovo']!.out), // OVO not picked
      ]);
      expect(await c.read(notificationSyncProvider).flush(), 2);
      expect(repo.sent.map((n) => n.id), ['1', '4']);
      expect(repo.sent.any((n) => n.text.contains('OTP')), isFalse);
      expect(bridge.buffer, isEmpty);
    });

    test('offline: keeps what was not sent for the retry', () async {
      setUpWith([notif('1', 'com.bca', samples['bca']!.out), notif('2', 'com.bca', samples['bca']!.income)]);
      repo.failActionWith = const ApiException('Server tidak terjangkau.');
      expect(await c.read(notificationSyncProvider).flush(), 0);
      expect(bridge.buffer.map((n) => n.id), ['1', '2']);

      repo.failActionWith = null;
      expect(await c.read(notificationSyncProvider).flush(), 2);
      expect(bridge.buffer, isEmpty);
    });

    test('a payload the server rejects (4xx) is dropped instead of retried forever', () async {
      setUpWith([notif('1', 'com.bca', samples['bca']!.out)]);
      repo.failActionWith = const ApiException('Data tidak valid.', status: 400, code: 'VALIDATION');
      await c.read(notificationSyncProvider).flush();
      expect(bridge.buffer, isEmpty);
    });

    test('detection turned off: buffered items are dropped, nothing is sent', () async {
      setUpWith([notif('1', 'com.bca', samples['bca']!.out)], enabled: false);
      expect(await c.read(notificationSyncProvider).flush(), 0);
      expect(repo.sent, isEmpty);
      expect(bridge.buffer, isEmpty);
    });

    test('iOS: nothing to sync', () async {
      final c = ProviderContainer(overrides: [notificationBridgeProvider.overrideWithValue(const UnsupportedNotificationBridge())]);
      addTearDown(c.dispose);
      expect(await c.read(notificationSyncProvider).flush(), 0);
    });
  });
}
