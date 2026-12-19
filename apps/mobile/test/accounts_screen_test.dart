import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/features/accounts/accounts_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

class FakeAccountsRepo extends AccountsRepository {
  FakeAccountsRepo() : super(Dio());
  final calls = <String>[];
  Object? failWith;

  @override
  Future<void> updateAccount(int id, {String? name, bool? isArchived}) async {
    if (failWith != null) throw failWith!;
    calls.add('update $id $name $isArchived');
  }

  @override
  Future<void> adjustBalance(int id, String balance) async {
    if (failWith != null) throw failWith!;
    calls.add('balance $id $balance');
  }

  @override
  Future<void> deleteAccount(int id) async {
    if (failWith != null) throw failWith!;
    calls.add('delete $id');
  }
}

void main() {
  late FakeAccountsRepo repo;
  Future<void> pump(WidgetTester tester, FutureOr<AccountsData> Function() accounts, {bool hidden = false}) async {
    repo = FakeAccountsRepo();
    tester.view.physicalSize = const Size(1080, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          accountsRepositoryProvider.overrideWithValue(repo),
          accountsProvider.overrideWith((ref) => accounts()),
          categoriesProvider.overrideWith(
            (ref) => [
              category(1, 'Makan & Minum', 'expense', icon: 'makan'),
              category(2, 'Transportasi', 'expense', icon: 'transportasi'),
              category(3, 'Uang Saku', 'income', icon: 'uang-saku'),
            ],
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
    await pump(
      tester,
      () => AccountsData([
        account(1, 'BCA', 'bank', '3000000.00'),
        account(2, 'GoPay', 'ewallet', '450000.00'),
        account(3, 'Mandiri', 'bank', '0.00', archived: true),
      ], '3450000.00'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Rp 3.450.000'), findsOneWidget);
    expect(find.text('2 dompet aktif'), findsOneWidget);
    expect(find.text('Rp 3.000.000'), findsOneWidget);
    expect(find.text('Diarsipkan (1)'), findsOneWidget);
    expect(find.text('Rekening Bank'), findsOneWidget); // account type subtitle, active rows only
    expect(find.text('E-Wallet'), findsNWidgets(2)); // group title + subtitle
    expect(find.text('Mandiri'), findsNothing); // collapsed until tapped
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
    expect(find.bySemanticsLabel('Tambah dompet'), findsOneWidget); // + icon in TopBar
  });

  testWidgets('header shows Bebas Dipakai/Disisihkan from server totals', (tester) async {
    await pump(
      tester,
      () => AccountsData(
        [account(1, 'BCA', 'bank', '3000000.00', allocatedAmount: '2000000.00')],
        '3000000.00',
        totalAllocated: '2000000.00',
        totalUnallocated: '1000000.00',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bebas Dipakai'), findsOneWidget);
    expect(find.text('Disisihkan'), findsOneWidget);
    expect(find.text('Rp 1.000.000'), findsOneWidget);
    expect(find.text('Rp 2.000.000'), findsOneWidget);
  });

  testWidgets('detail sheet: three amounts, related pockets, actions', (tester) async {
    await pump(
      tester,
      () => AccountsData(
        [
          account(
            1,
            'BCA',
            'bank',
            '3000000.00',
            allocatedAmount: '2000000.00',
            pockets: [
              {'id': 7, 'name': 'Dana Makan', 'kind': 'pocket', 'allocatedAmount': '1250000.00'},
              {'id': 8, 'name': 'Liburan', 'kind': 'goal', 'allocatedAmount': '750000.00'},
            ],
          ),
        ],
        '3000000.00',
        totalAllocated: '2000000.00',
        totalUnallocated: '1000000.00',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    final sheet = find.byType(BmkgSheetBody);
    for (final label in [
      'Total Saldo',
      'Bebas Dipakai',
      'Disisihkan',
      'Disisihkan di',
      'Dana Makan',
      'Kantong',
      'Liburan',
      'Goal',
      'Edit Saldo',
      'Ubah Nama',
      'Arsipkan',
      'Hapus',
    ]) {
      expect(
        find.descendant(of: sheet, matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
    expect(find.descendant(of: sheet, matching: find.text('Rp 1.250.000')), findsOneWidget);
  });

  testWidgets('detail sheet empty related pockets text', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00')], '3000000.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada dana yang disisihkan dari dompet ini.'), findsOneWidget);
  });

  testWidgets('archived wallet with allocations shows breakdown without Edit Saldo', (tester) async {
    await pump(
      tester,
      () => AccountsData([
        account(
          1,
          'Mandiri',
          'bank',
          '100000.00',
          archived: true,
          allocatedAmount: '100000.00',
          pockets: [
            {'id': 7, 'name': 'Dana Makan', 'kind': 'pocket', 'allocatedAmount': '100000.00'},
          ],
        ),
        account(2, 'BCA', 'bank', '1000.00'),
      ], '1000.00'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diarsipkan (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mandiri'));
    await tester.pumpAndSettle();
    expect(find.text('Dana Makan'), findsOneWidget);
    expect(find.text('Edit Saldo'), findsNothing);
    expect(find.text('Aktifkan Lagi'), findsOneWidget);
    expect(find.text('Ubah Nama'), findsOneWidget);
  });

  testWidgets('guard arsip/hapus beralokasi: pesan persis tanpa memanggil API', (tester) async {
    await pump(
      tester,
      () => AccountsData([
        account(
          1,
          'BCA',
          'bank',
          '3000000.00',
          allocatedAmount: '2000000.00',
          pockets: [
            {'id': 7, 'name': 'Dana Makan', 'kind': 'pocket', 'allocatedAmount': '2000000.00'},
          ],
        ),
      ], '3000000.00'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Arsipkan')));
    await tester.pumpAndSettle();
    expect(find.text('Dompet masih menyimpan alokasi'), findsOneWidget);
    expect(find.text('Dompet ini masih menyimpan alokasi kantong/goal. Tarik atau pindahkan alokasinya dulu, lalu arsipkan lagi.'), findsOneWidget);
    expect(repo.calls, isEmpty);
    await tester.tap(find.text('Mengerti'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Hapus')));
    await tester.pumpAndSettle();
    expect(find.text('Dompet masih menyimpan alokasi'), findsOneWidget);
    expect(repo.calls, isEmpty);
  });

  testWidgets('ACCOUNT_HAS_ALLOCATIONS balapan menampilkan pesan server', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00')], '3000000.00'));
    await tester.pumpAndSettle();
    repo.failWith = const ApiException(
      'Dompet ini masih menyimpan alokasi kantong/goal. Tarik atau pindahkan alokasinya dulu, lalu arsipkan lagi.',
      code: 'ACCOUNT_HAS_ALLOCATIONS',
      status: 409,
    );
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Arsipkan')));
    await tester.pumpAndSettle();
    expect(find.text('Dompet masih menyimpan alokasi'), findsOneWidget);
    expect(find.textContaining('Tarik atau pindahkan alokasinya dulu'), findsOneWidget);
  });

  testWidgets('IN_USE menawarkan arsip hanya bila tanpa alokasi', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00')], '3000000.00'));
    await tester.pumpAndSettle();
    repo.failWith = const ApiException('Dompet sudah dipakai transaksi.', code: 'IN_USE', status: 409, title: 'Dompet tidak bisa dihapus');
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Hapus')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Hapus')));
    await tester.pumpAndSettle();
    expect(find.text('Dompet tidak bisa dihapus'), findsOneWidget);
    expect(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Arsipkan')), findsOneWidget);
  });
  testWidgets('Hide Balance masks the total and every account balance', (tester) async {
    await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00'), account(2, 'GoPay', 'ewallet', '450000.00')], '3450000.00'), hidden: true);
    await tester.pumpAndSettle();
    expect(find.text(maskedAmount), findsNWidgets(5)); // total + unallocated + allocated + 2 account balances
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text('BCA'), findsOneWidget);
    await tester.tap(find.text('BCA'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing); // detail + related list also masked
  });

  group('sweep akhir', () {
    testWidgets('C7-iii: double-tap Simpan Saldo hanya pop satu kali, layar bawah tetap, nilai benar', (tester) async {
      await pump(tester, () => AccountsData([account(1, 'BCA', 'bank', '3000000.00')], '3000000.00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BCA'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Edit Saldo')));
      await tester.pumpAndSettle();
      expect(find.text('Edit Saldo Dompet'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '2500000');
      await tester.pump();
      await tester.tap(find.text('Simpan Saldo'));
      await tester.tap(find.text('Simpan Saldo'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Dompet & Rekening'), findsOneWidget, reason: 'layar di bawah sheet tetap tampil');
      expect(find.text('Edit Saldo Dompet'), findsNothing);
      expect(repo.calls, ['balance 1 2500000']);
    });

    testWidgets('C3: error muat dompet termask saat Hide Balance aktif', (tester) async {
      await pump(tester, () => throw const ApiException('Saldo Rp 777.111 gagal dimuat.'), hidden: true);
      await tester.pumpAndSettle();
      expect(find.text('Dompet belum bisa dimuat'), findsOneWidget);
      expect(find.textContaining('777.111'), findsNothing);
      expect(find.textContaining(maskedAmount), findsWidgets);
    });
  });
}
