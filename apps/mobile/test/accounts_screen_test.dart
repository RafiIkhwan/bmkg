import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/accounts/accounts_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

void main() {
  Future<void> pump(WidgetTester tester, FutureOr<AccountsData> Function() accounts, {bool hidden = false}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          accountsProvider.overrideWith((ref) => accounts()),
          categoriesProvider.overrideWith(
            (ref) => [category(1, 'Makan & Minum', 'expense', icon: 'makan'), category(2, 'Transportasi', 'expense', icon: 'transportasi'), category(3, 'Uang Saku', 'income', icon: 'uang-saku')],
          ),
        ],
        child: const MaterialApp(home: AccountsScreen()),
      ),
    );
  }

  testWidgets('loading shows a skeleton', (tester) async {
    final never = Completer<AccountsData>();
    await pump(tester, () => never.future);
    expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
  });

  testWidgets('empty state offers adding the first account', (tester) async {
    await pump(tester, () => const AccountsData([], '0.00'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada dompet'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Tambah Dompet'));
    await tester.pumpAndSettle();
    expect(find.text('Saldo awal'), findsOneWidget);
  });

  testWidgets('groups accounts by type with total and archived section', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00'), account(2, 'GoPay', 'ewallet', '450000.00'), account(3, 'Mandiri', 'bank', '0.00', archived: true)], '3450000.00'));
    await tester.pumpAndSettle();
    expect(find.text('Rp 3.450.000'), findsOneWidget);
    expect(find.text('2 dompet aktif'), findsOneWidget);
    expect(find.text('Rp 3.000.000'), findsOneWidget);
    expect(find.text('Diarsipkan (1)'), findsOneWidget);
    expect(find.text('Rekening Bank'), findsOneWidget); // subjudul jenis, hanya baris aktif
    expect(find.text('E-Wallet'), findsNWidgets(2)); // judul grup + subjudul
    expect(find.text('Mandiri'), findsNothing); // lipat sampai diketuk
    await tester.tap(find.text('Diarsipkan (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Mandiri'), findsOneWidget);
  });

  testWidgets('warns when every account is archived', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '0.00', archived: true)], '0.00'));
    await tester.pumpAndSettle();
    expect(find.text('Semua dompet diarsipkan'), findsOneWidget);
  });

  testWidgets('error state shows Coba Lagi', (tester) async {
    await pump(tester, () => throw const ApiException('Server tidak terjangkau.'));
    await tester.pumpAndSettle();
    expect(find.text('Dompet belum bisa dimuat'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Coba Lagi'), findsOneWidget);
  });

  testWidgets('is titled Dompet & Rekening and has no Kategori tab or add-category action', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00')], '3000000.00'));
    await tester.pumpAndSettle();
    expect(find.text('Dompet & Rekening'), findsOneWidget);
    expect(find.text('Kategori'), findsNothing);
    expect(find.text('Tambah Kategori'), findsNothing);
    expect(find.bySemanticsLabel('Tambah dompet'), findsOneWidget); // ikon + di TopBar
  });

  testWidgets('tapping a wallet opens Ubah Nama / Arsipkan / Hapus', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00')], '3000000.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    for (final label in ['Ubah Nama', 'Arsipkan', 'Hapus']) {
      expect(find.text(label), findsOneWidget);
    }
  });
  testWidgets('Hide Balance masks the total and every account balance', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00'), account(2, 'GoPay', 'ewallet', '450000.00')], '3450000.00'), hidden: true);
    await tester.pumpAndSettle();
    expect(find.text(maskedAmount), findsNWidgets(3));
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text('BCA'), findsOneWidget);
  });
}
