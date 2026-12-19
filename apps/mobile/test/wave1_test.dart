import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/icons.dart';
import 'package:bmkg/design_system/navigation.dart';
import 'package:bmkg/design_system/theme.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/inbox/inbox_screen.dart';
import 'package:bmkg/features/notifications/monitored_apps.dart';
import 'package:bmkg/features/notifications/notification_filter.dart';
import 'package:bmkg/features/scan/receipt_guess.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solar_iconkit/solar_iconkit.dart';

import 'fixtures.dart';

void main() {
  test('non-transactions are dropped, valid top up is sent', () {
    final all = {for (final a in monitoredApps) a.id};
    LocalVerdict v(String p, String t) => localVerdict(packageName: p, title: '', text: t, selectedAppIds: all);
    expect(v('com.jago.digitalBanking', 'Your card limits are increasing to Rp 10.000.000'), LocalVerdict.nonTransaction);
    expect(v('com.gojek.gopay', 'Pembayaran gagal Rp 32.000, saldo kurang'), LocalVerdict.nonTransaction);
    expect(v('com.gojek.gopay', 'Top up Rp10.000 udah masuk'), LocalVerdict.send);
  });

  test('four Indonesian supermarket receipts', () {
    final cases = {
      'INDOMARET\nTOTAL BELANJA Rp 25.500\nTUNAI 50.000': '25500.00',
      'ALFAMART\nT0TAL 18.500\nPPN 1.500': '18500.00',
      'SUPERINDO\nGRAND TOTAL 125.000\nCASH 150.000': '125000.00',
      'YOGYA\nTOTAL BAYAR\n75.500': '75500.00',
    };
    for (final e in cases.entries) {
      expect(guessReceipt(e.key).amount, e.value, reason: e.key);
    }
  });

  testWidgets('Beranda active icon asset loads and nav index 0 is bold', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await precacheNavigationIcons();
    final data = await rootBundle.load('packages/solar_iconkit/${SolarIcon.assetPath(BmkgIcons.home, SolarIconStyle.bold)}');
    expect(data.lengthInBytes, greaterThan(0));
    await tester.pumpWidget(MaterialApp(theme: buildBmkgTheme(Brightness.light), home: Scaffold(bottomNavigationBar: BmkgBottomNav(index: 0, onSelect: (_) {}, onAdd: () {}))));
    await tester.pump();
    expect(find.text('Beranda'), findsOneWidget);
    expect(tester.widgetList<SolarIcon>(find.byType(SolarIcon)).first.style, SolarIconStyle.bold);
  });

  testWidgets('empty wallets show Tambah Dompet & Rekening', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    addTearDown(tester.view.reset);
    final repo = FakeInboxRepo([InboxItem.fromJson(inboxJson(1, accountId: null))]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: false)),
          authControllerProvider.overrideWith(FakeAuth.new),
          accountsProvider.overrideWith((ref) => AccountsData(const [], '0.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          dashboardProvider.overrideWith((ref) => dashboard()),
          inboxRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(home: InboxScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Lengkapi & Setujui'));
    await tester.pumpAndSettle();
    expect(find.text('Tambah Dompet & Rekening'), findsOneWidget);
  });
}
