import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/accounts/accounts_screen.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/auth/login_screen.dart';
import 'package:bmkg/features/home/home_shell.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/scan/scan_services.dart';
import 'package:bmkg/features/transactions/transaction_detail_screen.dart';
import 'package:bmkg/features/transactions/transaction_form_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_fakes.dart';
import 'fixtures.dart';

import 'package:mocktail/mocktail.dart';

/// Audit Fase 7 (bagian 2): layar inti SCR-01/02/03/06/07/08 pada Light + Dark, 360x800 dp dan 390x844 pt, text scale 1.3x,
/// dan Hide Balance aktif. Lolos berarti tidak ada overflow atau render error.
void main() {
  const sizes = {'360x800': Size(360, 800), '390x844': Size(390, 844)};
  final now = DateTime.now();
  final recent = [
    txn(1, 'expense', '28000.00', 2, categoryId: 10, note: 'Kopi Kenangan Dekat Kampus Cabang Utama', at: now),
    txn(2, 'income', '1500000.00', 1, categoryId: 20, at: now.subtract(const Duration(days: 1))),
    txn(3, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '1000.00', categoryId: 12, at: now.subtract(const Duration(days: 1))),
  ];

  // tab: indeks tab HomeShell yang dibuka (null = layar mandiri).
  final screens = <String, ({Widget Function() build, String? tab})>{
    'SCR-02 Beranda': (build: () => const HomeShell(), tab: null),
    'SCR-07 Laporan': (build: () => const HomeShell(), tab: 'Laporan'),
    'SCR-06 Kantong': (build: () => const HomeShell(), tab: 'Kantong'),
    'SCR-10 Pengaturan (tab)': (build: () => const HomeShell(), tab: 'Pengaturan'),
    'SCR-08 Dompet & Rekening': (build: () => const AccountsScreen(), tab: null),
    'SCR-03 Catat Transaksi': (build: () => const TransactionFormScreen(), tab: null),
    'SCR-03 Edit Transfer': (build: () => TransactionFormScreen(editing: recent[2]), tab: null),
    'Detail Transaksi': (build: () => TransactionDetailScreen(txn: recent[0]), tab: null),
    'SCR-01 Masuk': (build: () => const LoginScreen(notice: 'Sesi berakhir. Masuk lagi untuk melanjutkan.'), tab: null),
  };

  for (final MapEntry(key: name, value: spec) in screens.entries) {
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
          final authRepo = MockAuthRepository();
          when(() => authRepo.restore()).thenAnswer((_) async => null);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: true)),
                if (name.startsWith('SCR-01')) authRepositoryProvider.overrideWithValue(authRepo) else authControllerProvider.overrideWith(FakeAuth.new),
                dashboardProvider.overrideWith(
                  (ref) => dashboard(recent: recent, total: '4850000.00', allocated: '2500000.00', free: '2350000.00', priorityGoal: laptopJson, monthlySurplus: '860000.00', pending: 2),
                ),
                pocketsProvider.overrideWith((ref) => pocketsData()),
                accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
                categoriesProvider.overrideWith((ref) => testCategories),
                inboxRepositoryProvider.overrideWithValue(FakeInboxRepo()),
                scanServicesProvider.overrideWithValue(FakeScanServices()),
                ...shellOverrides(),
              ],
              child: MaterialApp(theme: buildBmkgTheme(Brightness.light), darkTheme: buildBmkgTheme(Brightness.dark), themeMode: mode, home: spec.build()),
            ),
          );
          await tester.pumpAndSettle();
          if (spec.tab != null) {
            await tester.tap(find.text(spec.tab!).last);
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
