import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/domain_cards.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/notifications/notification_bridge.dart';
import 'package:bmkg/features/notifications/notification_settings_screen.dart';
import 'package:bmkg/features/recurring/recurring_repository.dart';
import 'package:bmkg/features/settings/daily_nudge.dart';
import 'package:bmkg/features/settings/settings_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  late FakeNotificationBridge bridge;

  Future<void> pump(WidgetTester tester, Widget home, {FakeNotificationBridge? fake, NotificationBridge? real}) async {
    bridge = fake ?? FakeNotificationBridge();
    tester.view.physicalSize = const Size(1080, 3600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs()),
          authControllerProvider.overrideWith(FakeAuth.new),
          nudgeSchedulerProvider.overrideWithValue(FakeNudgeScheduler()),
          inboxRepositoryProvider.overrideWithValue(FakeInboxRepo()),
          notificationBridgeProvider.overrideWithValue(real ?? bridge),
          recurringProvider.overrideWith((ref) => const <RecurringRule>[]),
        ],
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> resume(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  group('SCR-10 Android', () {
    testWidgets('Pengaturan shows the Deteksi Notifikasi row with its status', (tester) async {
      await pump(tester, const SettingsScreen(), fake: FakeNotificationBridge(permissionGranted: true, enabled: true, appIds: {'bca', 'gopay'}));
      expect(find.text('Otomatisasi'), findsOneWidget);
      expect(find.text('Deteksi Notifikasi'), findsOneWidget);
      expect(find.text('Aktif · 2 aplikasi dipantau'), findsOneWidget);
      expect(find.text('Deteksi notifikasi khusus Android'), findsNothing);
    });

    testWidgets('Tanpa Izin: Notification Access card with the privacy note; enabling sends you to the OS and switches on once granted', (tester) async {
      await pump(tester, const NotificationSettingsScreen());
      expect(find.text('Izinkan akses notifikasi'), findsOneWidget);
      expect(find.textContaining('Pesan OTP dibuang di HP dan tidak pernah dikirim'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Buka Akses Notifikasi'));
      await tester.pumpAndSettle();
      expect(bridge.calls, ['listenerSettings']);

      bridge.permissionGranted = true; // granted in the OS settings
      await resume(tester);
      expect(bridge.calls.last, 'configure true ');
      expect(find.text('Izinkan akses notifikasi'), findsNothing);
      expect(tester.widget<Switch>(find.descendant(of: find.byKey(const Key('detection-status')), matching: find.byType(Switch))).value, isTrue);
    });

    testWidgets('Kosong: no app picked yet; picking the 7 apps saves them on the device', (tester) async {
      await pump(tester, const NotificationSettingsScreen(), fake: FakeNotificationBridge(permissionGranted: true, enabled: true));
      expect(find.text('Belum ada aplikasi dipilih'), findsOneWidget);
      expect(find.text('0 dari 7'), findsOneWidget);
      for (final label in ['BCA', 'Mandiri', 'Jago', 'GoPay', 'OVO', 'DANA', 'ShopeePay']) {
        expect(find.widgetWithText(BmkgListRow, label), findsOneWidget, reason: label);
      }
      await tester.tap(find.widgetWithText(BmkgListRow, 'BCA'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(BmkgListRow, 'DANA'));
      await tester.pumpAndSettle();
      expect(bridge.calls, ['configure true bca', 'configure true bca,dana']);
      expect(find.text('2 dari 7'), findsOneWidget);
      expect(find.text('Belum ada aplikasi dipilih'), findsNothing);
    });

    testWidgets('Izin Nonaktif: access revoked in the OS shows Aktifkan Ulang', (tester) async {
      await pump(tester, const NotificationSettingsScreen(), fake: FakeNotificationBridge(enabled: true, appIds: {'bca'}));
      expect(find.text('Izin Nonaktif'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Aktifkan Ulang'), findsOneWidget);
    });

    testWidgets('Error: listener stopped in the background shows the battery-optimisation warning', (tester) async {
      await pump(tester, const NotificationSettingsScreen(), fake: FakeNotificationBridge(permissionGranted: true, enabled: true, connected: false, batteryOptimized: true, appIds: {'bca'}));
      expect(find.text('Deteksi terhenti di latar belakang'), findsOneWidget);
      await tester.tap(find.text('Atur Pengaturan Baterai'));
      await tester.pumpAndSettle();
      expect(bridge.calls, ['batterySettings']);
    });

    testWidgets('offline buffer: shows what waits on the device and Kirim Sekarang sends it', (tester) async {
      final fake = FakeNotificationBridge(
        permissionGranted: true,
        enabled: true,
        appIds: {'bca'},
        buffer: [notif('1', 'com.bca', 'Transfer Rp 150.000 ke ANDI berhasil'), notif('2', 'com.bca', 'Dana masuk Rp 50.000 dari BUDI')],
      );
      await pump(tester, const NotificationSettingsScreen(), fake: fake);
      expect(find.text('2 notifikasi menunggu dikirim'), findsOneWidget);
      await tester.tap(find.text('Kirim Sekarang'));
      await tester.pumpAndSettle();
      expect(fake.buffer, isEmpty);
      expect(find.textContaining('menunggu dikirim'), findsNothing);
    });

    testWidgets('Loading: skeleton until the device answers', (tester) async {
      bridge = FakeNotificationBridge();
      tester.view.physicalSize = const Size(1080, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [notificationBridgeProvider.overrideWithValue(bridge)],
          child: const MaterialApp(home: NotificationSettingsScreen()),
        ),
      );
      expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Memuat'), findsNothing);
    });
  });

  group('SCR-10 iOS', () {
    testWidgets('friendly info card instead of the listener, pointing to the alternatives', (tester) async {
      await pump(tester, const SettingsScreen(), real: const UnsupportedNotificationBridge());
      expect(find.text('iOS membatasi baca notifikasi'), findsOneWidget);
      expect(find.text('Pakai Catat, Scan Nota, atau Jadwal Rutin untuk mencatat otomatis.'), findsOneWidget);
      expect(find.text('Deteksi Notifikasi'), findsNothing);
    });

    testWidgets('on iOS the provider never builds the Android bridge', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final b = c.read(notificationBridgeProvider);
      expect(b, isA<UnsupportedNotificationBridge>());
      expect(b.isSupported, isFalse);
      expect((await b.status()).supported, isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    test('on Android the provider builds the MethodChannel bridge', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(notificationBridgeProvider), isA<AndroidNotificationBridge>());
    });
  });
}
