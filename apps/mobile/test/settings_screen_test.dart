import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/core/theme_mode.dart';
import 'package:bmkg/design_system/domain_cards.dart';
import 'package:bmkg/design_system/theme_transition.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/notifications/notification_bridge.dart';
import 'package:bmkg/features/settings/app_update_service.dart';
import 'package:bmkg/features/settings/app_update_sheet.dart';
import 'package:bmkg/features/settings/daily_nudge.dart';
import 'package:bmkg/features/settings/settings_screen.dart';
import 'package:dio/dio.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'app_update_service_test.dart' show FakeUpdateServer, manifestJson;
import 'fixtures.dart';

void main() {
  late FakeNudgeScheduler os;

  Future<void> pump(
    WidgetTester tester, {
    FakeNudgeScheduler? scheduler,
    NudgePrefs? prefs,
    AuthController Function()? auth,
    AppUpdateService? updateService,
  }) async {
    os = scheduler ?? FakeNudgeScheduler();
    tester.view.physicalSize = const Size(1080, 4800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs()),
          authControllerProvider.overrideWith(auth ?? FakeAuth.new),
          nudgeSchedulerProvider.overrideWithValue(os),
          nudgePrefsProvider.overrideWithValue(prefs ?? NudgePrefs()),
          notificationBridgeProvider.overrideWithValue(FakeNotificationBridge()),
          appUpdateServiceProvider.overrideWithValue(updateService ?? fakeAppUpdateService()),
        ],
        child: MaterialApp(
          builder: (context, child) => BmkgThemeTransition(child: child ?? const SizedBox.shrink()),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool switchValue(WidgetTester tester, String title) =>
      tester.widget<Switch>(find.descendant(of: find.widgetWithText(BmkgListRow, title), matching: find.byType(Switch))).value;

  testWidgets('groups follow Figma: Keuangan, Tampilan & Privasi, Akun & Akses, Keluar (Jam Pengingat only while ON)', (tester) async {
    await pump(tester);
    for (final t in [
      'Dina Putri',
      'dina@test.bmkg',
      'Keuangan',
      'Dompet & Rekening',
      'Jadwal Rutin',
      'Tampilan & Privasi',
      'Tema Aplikasi',
      'Sistem', // Theme row value; full options are in the bottom sheet
      'Sembunyikan Saldo',
      'Pengingat Harian',
      'Akun & Akses',
      'Edit Profil',
      'Ganti Kata Sandi',
      'Keluar',
      'Versi Aplikasi',
      'v1.0.1 (build 2)',
      'Periksa Update',
      'BMKG v1.0.1',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    // Off explicitly while permission was never asked for, so there is no time row yet; the admin entry is admin-only.
    expect(switchValue(tester, 'Pengingat Harian'), isFalse);
    expect(find.text('Jam Pengingat'), findsNothing);
    expect(find.text('Kelola Undangan'), findsNothing);
    expect(find.text('Izin notifikasi belum diberikan'), findsNothing);
  });

  testWidgets('Tema Aplikasi switches the app theme mode', (tester) async {
    await pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)));
    expect(container.read(themeModeProvider), ThemeMode.system);
    expect(find.text('Gelap'), findsNothing);
    await tester.tap(find.text('Tema Aplikasi'));
    await tester.pumpAndSettle();
    for (final t in ['Terang', 'Gelap', 'Sistem']) {
      expect(find.text(t), findsWidgets, reason: t);
    }
    await tester.tap(find.text('Gelap'));
    await tester.pumpAndSettle();
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(find.text('Terang'), findsNothing); // sheet closed
  });

  testWidgets('Keluar asks for confirmation before signing out', (tester) async {
    await pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)));
    await tester.tap(find.text('Keluar'));
    await tester.pumpAndSettle();
    expect(find.text('Keluar dari BMKG?'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(container.read(authControllerProvider).value?.user, isNotNull);

    await tester.tap(find.text('Keluar'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Keluar'));
    await tester.pumpAndSettle();
    expect(container.read(authControllerProvider).value?.user, isNull);
  });

  testWidgets('turning it on asks for permission, schedules at the chosen time and persists', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await pump(tester, scheduler: FakeNudgeScheduler(grantOnRequest: true), prefs: await NudgePrefs.load());
    await tester.tap(find.text('Pengingat Harian'));
    await tester.pump(); // the switch flips on the next frame, before the OS answers
    expect(switchValue(tester, 'Pengingat Harian'), isTrue);
    await tester.pumpAndSettle();
    expect(os.calls, ['request', 'schedule 20:0']);
    expect(find.text('Jam Pengingat'), findsOneWidget);
    expect(find.text('20.00'), findsOneWidget);
    expect(await const FlutterSecureStorage().read(key: 'nudge_enabled'), 'true');
    expect(await const FlutterSecureStorage().read(key: 'nudge_time'), '20:0');

    await tester.tap(find.text('Pengingat Harian'));
    await tester.pumpAndSettle();
    expect(switchValue(tester, 'Pengingat Harian'), isFalse);
    expect(os.calls.last, 'cancel');
    expect(await const FlutterSecureStorage().read(key: 'nudge_enabled'), 'false');
  });

  testWidgets('permission denied: toggle returns to off and the Tanpa Izin card leads to OS settings', (tester) async {
    await pump(tester, scheduler: FakeNudgeScheduler(grantOnRequest: false));
    await tester.tap(find.text('Pengingat Harian'));
    await tester.pumpAndSettle();
    expect(switchValue(tester, 'Pengingat Harian'), isFalse);
    expect(os.calls, ['request']); // nothing scheduled
    expect(find.text('Izin notifikasi belum diberikan'), findsOneWidget);
    expect(find.text('Pengingat Harian dimatikan lagi. Izinkan notifikasi BMKG di Pengaturan HP untuk menyalakannya.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Izinkan'));
    await tester.pumpAndSettle();
    expect(os.calls.last, 'settings');

    // Back from the OS settings with permission granted: the card goes away.
    os.granted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Izin notifikasi belum diberikan'), findsNothing);
  });

  testWidgets('already granted: no prompt, scheduled straight away', (tester) async {
    await pump(tester, scheduler: FakeNudgeScheduler(granted: true));
    await tester.tap(find.text('Pengingat Harian'));
    await tester.pumpAndSettle();
    expect(os.calls, ['schedule 20:0']);
    expect(switchValue(tester, 'Pengingat Harian'), isTrue);
  });

  testWidgets('scheduling failure: off again with an error and Coba Lagi', (tester) async {
    final scheduler = FakeNudgeScheduler(granted: true)..failSchedule = PlatformException(code: 'error');
    await pump(tester, scheduler: scheduler);
    await tester.tap(find.text('Pengingat Harian'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(switchValue(tester, 'Pengingat Harian'), isFalse);
    expect(find.text('Gagal mengatur pengingat'), findsOneWidget);

    scheduler.failSchedule = null;
    await tester.tap(find.text('Coba Lagi'));
    await tester.pumpAndSettle();
    expect(switchValue(tester, 'Pengingat Harian'), isTrue);
    expect(find.text('Gagal mengatur pengingat'), findsNothing);
    expect(os.calls, ['schedule 20:0']);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('admins see Kelola Undangan under Akun & Akses', (tester) async {
    await pump(tester, auth: _AdminAuth.new);
    expect(find.text('Kelola Undangan'), findsOneWidget);
  });

  testWidgets('Edit Profil lets the signed-in user edit name and email (asking current password only if email changes)', (tester) async {
    await pump(tester, auth: _EditableAuth.new);
    await tester.tap(find.text('Edit Profil'));
    await tester.pumpAndSettle();

    expect(find.text('Simpan Profil'), findsOneWidget);
    expect(find.text('Kata Sandi Saat Ini'), findsNothing);

    await tester.enterText(find.byType(TextFormField).at(0), 'Admin BMKG');
    await tester.tap(find.text('Simpan Profil'));
    await tester.pumpAndSettle();
    expect(find.text('Admin BMKG'), findsOneWidget);

    await tester.tap(find.text('Edit Profil'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), 'owner@bmkg.id');
    await tester.pumpAndSettle();
    expect(find.text('Kata Sandi Saat Ini'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(2), 'rahasia123');
    await tester.tap(find.text('Simpan Profil'));
    await tester.pumpAndSettle();
    expect(find.text('owner@bmkg.id'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('Jam Pengingat (only while the reminder is ON) opens a 24-hour time picker', (tester) async {
    await pump(tester, scheduler: FakeNudgeScheduler(granted: true), prefs: NudgePrefs(enabled: true));
    await tester.tap(find.text('Jam Pengingat'));
    await tester.pumpAndSettle();
    expect(find.text('Jam pengingat'), findsOneWidget);
    expect(find.text('AM'), findsNothing); // 24-hour clock
  });

  test('changing the time reschedules only while enabled; resync turns off a revoked permission', () async {
    final os = FakeNudgeScheduler(granted: true);
    final c = ProviderContainer(
      overrides: [nudgeSchedulerProvider.overrideWithValue(os), nudgePrefsProvider.overrideWithValue(NudgePrefs(enabled: true, hour: 20, minute: 0))],
    );
    addTearDown(c.dispose);
    final nudge = c.read(nudgeControllerProvider.notifier);

    await nudge.setTime(21, 30);
    expect(c.read(nudgeControllerProvider).label, '21.30');
    expect(os.calls, ['schedule 21:30']);

    // Startup/resume while still allowed keeps the reminder in sync with the local time zone.
    await nudge.resync();
    expect(os.calls.last, 'schedule 21:30');

    // Revoked in the OS while the app was closed.
    os.granted = false;
    await nudge.resync();
    expect(c.read(nudgeControllerProvider).enabled, isFalse);
    expect(c.read(nudgeControllerProvider).permissionDenied, isTrue);
    expect(os.calls.last, 'cancel');

    await nudge.setTime(7, 0);
    expect(os.calls.last, 'cancel'); // disabled: nothing scheduled
  });
  group('in-app update (Gelombang B)', () {
    AppUpdateService serviceWith(Map<String, dynamic> manifest, {int status = 200}) {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'))..httpClientAdapter = FakeUpdateServer(manifest, status: status);
      return fakeAppUpdateService(dio: dio);
    }

    testWidgets('sudah terbaru menampilkan toast persis', (tester) async {
      await pump(tester, updateService: serviceWith(manifestJson(latestVersion: '1.0.1', latestBuildNumber: 2)));
      await tester.tap(find.text('Periksa Update'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Kamu sudah memakai versi terbaru.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('manifest belum terkonfigurasi menampilkan toast persis', (tester) async {
      await pump(tester, updateService: serviceWith(manifestJson(configured: false)));
      await tester.tap(find.text('Periksa Update'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Info update belum tersedia. Coba lagi nanti.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('update tersedia: tombol jadi pill Update ke v… dan sheet changelog terbuka', (tester) async {
      await pump(tester, updateService: serviceWith(manifestJson()));
      await tester.tap(find.text('Periksa Update'));
      await tester.pumpAndSettle();
      expect(find.text('Update ke v1.0.2'), findsWidgets); // button + sheet title
      expect(find.text('Perbaikan laporan'), findsOneWidget);
      expect(find.text('Update Sekarang'), findsOneWidget);
      expect(find.text('Nanti'), findsOneWidget);
      await tester.tap(find.text('Nanti'));
      await tester.pumpAndSettle();
      expect(find.text('Update Sekarang'), findsNothing);
      expect(find.text('Update ke v1.0.2'), findsOneWidget); // pill remains
    });

    testWidgets('B1 sweep: manifest semver raksasa = toast belum tersedia, tombol aktif lagi', (tester) async {
      await pump(tester, updateService: serviceWith(manifestJson(latestVersion: '99999999999999999999999.0.0')));
      await tester.tap(find.text('Periksa Update'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Info update belum tersedia. Coba lagi nanti.'), findsOneWidget);
      expect(find.text('Memeriksa…'), findsNothing);
      expect(find.text('Periksa Update'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('iOS tidak memanggil endpoint Android dan menampilkan toast TestFlight', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pump(tester, updateService: serviceWith(manifestJson()));
      await tester.tap(find.text('Periksa Update'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Update melalui TestFlight atau App Store.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });
  });
  group('sheet update sweep B4/B2', () {
    final manifest = UpdateManifest(
      latestVersion: '1.0.2',
      latestBuildNumber: 3,
      minSupportedVersion: '1.0.0',
      downloadUrl: Uri.parse('https://updates.example.test/bmkg.apk'),
      sha256: 'a' * 64,
      changelog: const ['Perbaikan laporan'],
      forceUpdate: false,
    );

    Future<void> pumpSheet(WidgetTester tester, _SheetService service, {bool mandatory = false}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showAppUpdateSheet(context, service: service, manifest: manifest, mandatory: mandatory),
                  child: const Text('Buka Sheet'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buka Sheet'));
      await tester.pumpAndSettle();
      expect(find.text('Update Sekarang'), findsOneWidget);
    }

    testWidgets('progress tampil dan Batal membatalkan unduhan', (tester) async {
      final service = _SheetService();
      await pumpSheet(tester, service);
      await tester.tap(find.text('Update Sekarang'));
      await tester.pump();
      expect(find.textContaining('Mengunduh update… 50%'), findsOneWidget);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(find.text('Update Sekarang'), findsOneWidget);
      expect(find.text('Nanti'), findsOneWidget);
    });

    testWidgets('busy: drag/barrier/back tidak menutup; sukses menutup tanpa dismissal', (tester) async {
      final service = _SheetService()..hold = Completer<void>();
      await pumpSheet(tester, service);
      await tester.tap(find.text('Update Sekarang'));
      await tester.pump();
      await tester.drag(find.text('Update ke v1.0.2'), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(find.text('Batal'), findsOneWidget, reason: 'drag saat busy tidak menutup');
      await tester.tapAt(const Offset(180, 40));
      await tester.pumpAndSettle();
      expect(find.text('Batal'), findsOneWidget, reason: 'barrier saat busy tidak menutup');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Batal'), findsOneWidget, reason: 'back saat busy tidak menutup');
      service.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Buka Sheet'), findsOneWidget);
      expect(service.dismissals, isEmpty, reason: 'instalasi sukses tidak mencatat dismissal');
    });

    testWidgets('tutup idle lewat barrier dan drag mencatat dismissal build', (tester) async {
      final service = _SheetService();
      await pumpSheet(tester, service);
      await tester.tapAt(const Offset(180, 40));
      await tester.pumpAndSettle();
      expect(find.text('Buka Sheet'), findsOneWidget);
      expect(service.dismissals, [3]);

      await tester.tap(find.text('Buka Sheet'));
      await tester.pumpAndSettle();
      await tester.fling(find.text('Update ke v1.0.2'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Buka Sheet'), findsOneWidget);
      expect(service.dismissals, [3, 3]);
    });

    testWidgets('double-tap Nanti hanya pop satu kali dan mencatat dismissal', (tester) async {
      final service = _SheetService();
      await pumpSheet(tester, service);
      await tester.tap(find.text('Nanti'));
      await tester.tap(find.text('Nanti'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Buka Sheet'), findsOneWidget, reason: 'route di bawah sheet tetap tampil');
      expect(service.dismissals, [3]);
    });

    testWidgets('mandatory idle tidak tertutup drag/barrier/back dan tidak mencatat dismissal', (tester) async {
      final service = _SheetService();
      await pumpSheet(tester, service, mandatory: true);
      expect(find.text('Nanti'), findsNothing);
      await tester.fling(find.text('Update ke v1.0.2'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(180, 40));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Update Sekarang'), findsOneWidget);
      expect(service.dismissals, isEmpty);
    });
  });
}

class _AdminAuth extends FakeAuth {
  @override
  Future<AuthState> build() async => const AuthState(
    user: AuthUser(id: 1, name: 'Dina Putri', email: 'dina@test.bmkg', role: 'admin'),
  );
}

class _EditableAuth extends _AdminAuth {
  @override
  Future<void> updateProfile({required String name, required String email, String? currentPassword}) async {
    state = AsyncData(
      AuthState(
        user: AuthUser(id: 1, name: name, email: email, role: 'admin'),
      ),
    );
  }
}

class _SheetService extends AppUpdateService {
  _SheetService() : super(dio: Dio());
  final dismissals = <int>[];
  Completer<void>? hold;

  @override
  Future<void> dismiss(int buildNumber) async => dismissals.add(buildNumber);

  @override
  Future<void> downloadAndInstall(
    UpdateManifest manifest, {
    void Function(int received, int total)? onProgress,
    void Function()? onVerifying,
    CancelToken? cancelToken,
  }) async {
    onProgress?.call(50, 100);
    if (hold != null) {
      await hold!.future;
      return;
    }
    await cancelToken?.whenCancel;
    throw const UpdateFailure(UpdateFailureKind.cancelled);
  }
}
