import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/inbox/inbox_screen.dart';
import 'package:bmkg/features/notifications/notification_bridge.dart';
import 'package:bmkg/features/notifications/notification_settings_screen.dart';
import 'package:bmkg/features/recurring/recurring_repository.dart';
import 'package:bmkg/features/recurring/recurring_screen.dart';
import 'package:bmkg/features/scan/scan_screen.dart';
import 'package:bmkg/features/scan/scan_services.dart';
import 'package:bmkg/features/settings/daily_nudge.dart';
import 'package:bmkg/features/settings/settings_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

/// Audit Fase 7: layar SCR-04/05/09/10 pada Light + Dark, 360x800 dp dan 390x844 pt, text scale 1.3x, dan Hide Balance
/// aktif. Flutter menggagalkan test pada overflow/render error, jadi lolos berarti tidak ada layout yang pecah.
class _Repo extends RecurringRepository {
  _Repo() : super(Dio());

  @override
  Future<List<RecurringRule>> fetch() async => [
    RecurringRule.fromJson({
      'id': 1,
      'type': 'expense',
      'amount': '1200000.00',
      'accountId': 1,
      'categoryId': 10,
      'note': 'Uang Kos Bulanan Dekat Kampus',
      'frequency': 'monthly',
      'anchorDay': 1,
      'executionMode': 'inbox',
      'nextRunDate': '2027-01-01',
      'isActive': true,
    }),
    RecurringRule.fromJson({
      'id': 2,
      'type': 'income',
      'amount': '1500000.00',
      'accountId': 2,
      'categoryId': 20,
      'note': 'Uang Saku',
      'frequency': 'weekly',
      'anchorDay': 4,
      'executionMode': 'auto',
      'nextRunDate': '2027-01-04',
      'isActive': false,
    }),
  ];
}

void main() {
  const sizes = {'360x800': Size(360, 800), '390x844': Size(390, 844)};
  final screens = <String, Widget Function()>{
    'SCR-10 Pengaturan': () => const SettingsScreen(),
    'SCR-10 Deteksi Notifikasi': () => const NotificationSettingsScreen(),
    'SCR-09 Jadwal Rutin': () => const RecurringScreen(),
    'SCR-05 Inbox Review': () => const InboxScreen(),
    'SCR-04 Scan Nota (pratinjau)': () => const ScanScreen(),
  };

  for (final MapEntry(key: name, value: build) in screens.entries) {
    for (final MapEntry(key: sizeName, value: size) in sizes.entries) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets('$name · $sizeName · ${mode.name} · teks 1.3x · Hide Balance', (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(() {
            tester.view.reset();
            tester.platformDispatcher.clearAllTestValues();
          });
          final inbox = FakeInboxRepo([
            InboxItem.fromJson(inboxJson(1, duplicate: true, preview: 'BCA · Pembayaran QRIS Rp 25.000 di KOPI KENANGAN berhasil.')),
            InboxItem.fromJson(inboxJson(2, source: 'ocr', amount: '22500.00', merchant: 'INDOMARET', accountId: null, hasReceipt: true)),
          ]);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: true)),
                authControllerProvider.overrideWith(FakeAuth.new),
                nudgeSchedulerProvider.overrideWithValue(FakeNudgeScheduler(granted: true)),
                nudgePrefsProvider.overrideWithValue(NudgePrefs(enabled: true)),
                notificationBridgeProvider.overrideWithValue(FakeNotificationBridge(permissionGranted: true, enabled: true, appIds: {'bca'})),
                accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
                categoriesProvider.overrideWith((ref) => testCategories),
                dashboardProvider.overrideWith((ref) => dashboard()),
                inboxRepositoryProvider.overrideWithValue(inbox),
                recurringRepositoryProvider.overrideWithValue(_Repo()),
                scanServicesProvider.overrideWithValue(FakeScanServices(ocrText: 'INDOMARET JAKARTA PUSAT\n05/12/2026 14:30\nTOTAL 22.500')),
              ],
              child: MaterialApp(theme: buildBmkgTheme(Brightness.light), darkTheme: buildBmkgTheme(Brightness.dark), themeMode: mode, home: build()),
            ),
          );
          await tester.pumpAndSettle();
          if (name.startsWith('SCR-04')) {
            await tester.tap(find.bySemanticsLabel('Ambil foto struk'));
            await tester.pumpAndSettle();
            await tester.scrollUntilVisible(find.text('Foto Ulang'), 200);
            await tester.scrollUntilVisible(find.text('Kirim ke Inbox Review'), 200); // the CTA sits below the fold at 1.3x text
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
