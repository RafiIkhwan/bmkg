import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/buttons.dart';
import 'package:bmkg/design_system/cards.dart';
import 'package:bmkg/design_system/domain_cards.dart';
import 'package:bmkg/design_system/icons.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/home/home_shell.dart';
import 'package:bmkg/features/inbox/inbox_repository.dart';
import 'package:bmkg/features/scan/scan_services.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/transactions/transaction_form_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  Future<void> pump(WidgetTester tester, FutureOr<DashboardData> Function() data, {PrivacyPrefs? prefs}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(prefs ?? PrivacyPrefs()),
          authControllerProvider.overrideWith(FakeAuth.new),
          dashboardProvider.overrideWith((ref) => data()),
          pocketsProvider.overrideWith((ref) => pocketsData()),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          inboxRepositoryProvider.overrideWithValue(FakeInboxRepo()),
          scanServicesProvider.overrideWithValue(FakeScanServices()),
          ...shellOverrides(),
        ],
        child: const MaterialApp(home: HomeShell()),
      ),
    );
  }

  final now = DateTime.now();
  final recent = [
    txn(1, 'expense', '28000.00', 2, categoryId: 10, note: 'Kopi Kenangan', at: now),
    txn(2, 'income', '1500000.00', 1, categoryId: 20, at: now.subtract(const Duration(days: 1))),
    txn(3, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '1000.00', categoryId: 12, at: now.subtract(const Duration(days: 1))),
  ];

  testWidgets('loading shows a skeleton', (tester) async {
    await pump(tester, () => Completer<DashboardData>().future);
    await tester.pump(); // let the fake auth resolve for the greeting
    expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
    expect(find.text('Halo, Dina'), findsOneWidget);
  });

  testWidgets('default: three-tier balance card and recent transactions', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    expect(find.text('Aman Dipakai'), findsOneWidget);
    expect(find.text('Rp 3.450.000'), findsNWidgets(2)); // hero + Total Saldo tile
    expect(find.text('Rp 0'), findsOneWidget); // Disisihkan tile
    expect(find.text('Kopi Kenangan'), findsOneWidget);
    expect(find.text('−Rp 28.000'), findsOneWidget);
    expect(find.text('+Rp 1.500.000'), findsOneWidget);
    expect(find.text('BCA → GoPay'), findsOneWidget);
    expect(find.text('Transfer Internal'), findsOneWidget);
    expect(find.text('Kemarin'), findsNWidgets(2));
    expect(find.text('Rp 200.000'), findsOneWidget); // transfers are neither + nor -
  });

  testWidgets('empty: no transactions yet offers the first one', (tester) async {
    await pump(tester, () => dashboard());
    await tester.pumpAndSettle();
    expect(find.text('Belum ada transaksi'), findsOneWidget);
    await tester.ensureVisible(find.text('Catat Transaksi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Catat Transaksi'));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionFormScreen), findsOneWidget);
  });

  testWidgets('header avatar and greeting column are vertically centered', (tester) async {
    await pump(tester, () => dashboard());
    await tester.pumpAndSettle();
    final avatar = tester.getRect(find.ancestor(of: find.text('D'), matching: find.byType(Container)).first);
    final hello = tester.getRect(find.text('Halo, Dina'));
    final greetingCol = tester.getRect(find.ancestor(of: find.text('Halo, Dina'), matching: find.byType(Column)).first);
    expect((avatar.center.dy - greetingCol.center.dy).abs(), lessThanOrEqualTo(2.0));
    expect(hello.top, greaterThan(avatar.top - 4));
  });

  testWidgets('empty: no active account offers adding one', (tester) async {
    await pump(tester, () => dashboard(accounts: [account(1, 'BCA', 'bank', '0.00', archived: true)], total: '0.00'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada dompet aktif'), findsOneWidget);
    expect(find.text('Tambah Dompet'), findsOneWidget);
  });

  testWidgets('error shows Coba Lagi', (tester) async {
    await pump(tester, () => throw const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.'));
    await tester.pumpAndSettle();
    expect(find.text('Beranda belum bisa dimuat'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Coba Lagi'), findsOneWidget);
  });

  testWidgets('Hide Balance toggle masks every amount on the next frame and persists', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await PrivacyPrefs.load();
    await pump(tester, () => dashboard(recent: recent), prefs: prefs);
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Sembunyikan saldo'));
    await tester.pump(); // a single frame: the toggle is local and synchronous (<= 100 ms)
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text(maskedAmount), findsNWidgets(6)); // hero, 2 sub-metrics, 3 transactions
    expect(find.bySemanticsLabel(RegExp('Nominal disembunyikan')), findsOneWidget);
    expect(await const FlutterSecureStorage().read(key: 'hide_balance'), 'true');

    await tester.tap(find.bySemanticsLabel('Tampilkan saldo'));
    await tester.pump();
    expect(find.text('−Rp 28.000'), findsOneWidget);
    expect(await const FlutterSecureStorage().read(key: 'hide_balance'), 'false');
  });

  testWidgets('Hide Balance stored as on is applied from the first frame', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'hide_balance': 'true'});
    await pump(tester, () => dashboard(recent: recent), prefs: await PrivacyPrefs.load());
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.bySemanticsLabel('Tampilkan saldo'), findsOneWidget);
  });

  testWidgets('long-press on + opens menu cepat with two outline shortcuts, no Transfer', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    await tester.longPress(find.bySemanticsLabel('Catat transaksi'));
    await tester.pumpAndSettle();
    expect(find.text('Catat Transaksi'), findsOneWidget);
    expect(find.text('Scan Nota'), findsWidgets);
    expect(find.text('Transfer'), findsNothing);
    await tester.tap(find.text('Catat Transaksi'));
    await tester.pumpAndSettle();
    expect(find.text('Keluar'), findsOneWidget); // SCR-03, two tabs
    expect(find.text('Transfer'), findsNothing);
  });

  testWidgets('Beranda: Inbox ghost, exactly three Quick Actions without Transfer', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    final inbox = tester.widgetList<BmkgIconButton>(find.byType(BmkgIconButton)).firstWhere((b) => b.icon == BmkgIcons.inbox);
    expect(inbox.style, BmkgIconButtonStyle.ghost);
    expect(find.byType(BmkgQuickAction), findsNWidgets(3));
    expect(find.ancestor(of: find.byType(BmkgQuickAction), matching: find.byType(BmkgCard)), findsNothing);
    for (final label in ['Catat', 'Scan Nota', 'Dompet']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Transfer'), findsNothing);
  });

  testWidgets('fallback Goal pertama tampil tanpa badge Prioritas dan tanpa prompt', (tester) async {
    await pump(tester, () => dashboard(priorityGoal: pocketJson(9, 'Liburan', allocated: '100000.00', target: '1000000.00')));
    await tester.pumpAndSettle();
    expect(find.text('Liburan'), findsOneWidget);
    expect(find.text('Prioritas'), findsNothing);
    expect(find.text('Mulai nabung buat sesuatu'), findsNothing);
  });

  testWidgets('Goal prioritas sejati berikon bintang di Beranda', (tester) async {
    await pump(
      tester,
      () => dashboard(
        priorityGoal: pocketJson(9, 'Liburan', allocated: '100000.00', target: '1000000.00', priority: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Prioritas'), findsOneWidget);
  });

  testWidgets('prompt Goal hanya bila tidak ada Goal aktif', (tester) async {
    await pump(tester, () => dashboard());
    await tester.pumpAndSettle();
    expect(find.text('Mulai nabung buat sesuatu'), findsOneWidget);
  });

  testWidgets('Goal fallback tanpa target berlabel Goal, bukan Kantong Biasa', (tester) async {
    await pump(tester, () => dashboard(priorityGoal: pocketJson(9, 'Tabungan Bebas', allocated: '50000.00')));
    await tester.pumpAndSettle();
    expect(find.text('Goal · tanpa target nominal'), findsOneWidget);
    expect(find.textContaining('Kantong Biasa'), findsNothing);
  });

  testWidgets('Quick Action Scan Nota opens SCR-04 whose Manual falls back to Quick-Add', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan Nota'));
    await tester.pumpAndSettle();
    expect(find.text('Posisikan struk di dalam bingkai'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Manual'));
    await tester.pumpAndSettle();
    expect(find.text('Catat Transaksi'), findsOneWidget);
  });

  testWidgets('pending Inbox items: amber badge and a strip that opens Inbox Review', (tester) async {
    await pump(tester, () => dashboard(recent: recent, pending: 3));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Inbox Review, 3 menunggu ditinjau')), findsOneWidget);
    expect(find.text('3 transaksi perlu dicek'), findsOneWidget);
    await tester.tap(find.text('3 transaksi perlu dicek'));
    await tester.pumpAndSettle();
    expect(find.text('Inbox Review'), findsOneWidget);
    expect(find.text('Semua beres!'), findsOneWidget); // the fake repo has nothing left
  });

  testWidgets('nothing pending: no dot and no strip', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Inbox Review')), findsOneWidget);
    expect(find.textContaining('perlu dicek'), findsNothing);
  });

  testWidgets('bottom nav switches tabs; Pengaturan holds Hide Balance and account actions', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pengaturan'));
    await tester.pumpAndSettle();
    expect(find.text('Dompet & Rekening'), findsOneWidget);
    expect(find.text('Jadwal Rutin'), findsOneWidget);
    expect(find.text('Pengingat Harian'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Keluar'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('Ganti Kata Sandi'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Sembunyikan Saldo'), -200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Sembunyikan Saldo'));
    await tester.tap(find.text('Beranda'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
  });

  testWidgets('Goal Prioritas: real allocation split, goal card, and Lihat semua opens Goals', (tester) async {
    await pump(tester, () => dashboard(recent: recent, total: '4850000.00', allocated: '2500000.00', free: '2350000.00', priorityGoal: laptopJson));
    await tester.pumpAndSettle();
    expect(find.text('Rp 2.350.000'), findsOneWidget); // spendable balance hero
    expect(find.text('Rp 2.500.000'), findsOneWidget); // allocated funds
    expect(find.text('Laptop Baru'), findsOneWidget);
    expect(find.text('Rp 1.200.000'), findsOneWidget);
    expect(find.text('dari Rp 8.000.000'), findsOneWidget);
    expect(find.text('15%'), findsOneWidget);
    expect(find.text('Estimasi tercapai Agu 2027'), findsNothing);

    await tester.tap(find.text('Laptop Baru'));
    await tester.pumpAndSettle();
    expect(find.text('Kantong & Goals'), findsOneWidget); // SCR-06 tab
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(find.text('Goal lainnya'), findsOneWidget);
  });

  testWidgets('no priority goal: the section is hidden', (tester) async {
    await pump(tester, () => dashboard(recent: recent));
    await tester.pumpAndSettle();
    expect(find.text('Goal Prioritas'), findsNothing);
  });
}
