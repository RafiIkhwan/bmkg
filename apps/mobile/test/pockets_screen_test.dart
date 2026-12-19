import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/domain_cards.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/pockets/pockets_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

class FakePocketsRepo extends PocketsRepository {
  FakePocketsRepo() : super(Dio());
  final calls = <String>[];
  Object? failWith;
  List<int> cashOutIds = [101, 102];
  Completer<void>? cashOutHold;
  Completer<void>? statusHold;
  int statusAttempts = 0;

  Future<void> _record(String call) async {
    if (failWith != null) throw failWith!;
    calls.add(call);
  }

  @override
  Future<List<PocketAllocation>> allocations(int id) async => [
    PocketAllocation.fromJson({'id': 2, 'direction': 'allocate', 'amount': '300000.00', 'note': 'Gajian', 'createdAt': '2026-12-02T03:00:00.000Z'}),
    PocketAllocation.fromJson({'id': 1, 'direction': 'withdraw', 'amount': '50000.00', 'createdAt': '2026-12-01T03:00:00.000Z'}),
  ];

  @override
  Future<Pocket> create({
    required String name,
    required PocketKind kind,
    String? targetAmount,
    String? monthlyTarget,
    DateTime? targetDate,
    bool isPriority = false,
    List<({int accountId, String amount})> allocations = const [],
  }) async {
    await _record('create $name ${kind.name} $targetAmount $monthlyTarget $targetDate $isPriority $allocations');
    return Pocket.fromJson(pocketJson(77, name, kind: kind.name, target: targetAmount, monthlyTarget: monthlyTarget));
  }

  @override
  Future<Pocket> update(
    int id, {
    required String name,
    required PocketKind kind,
    String? targetAmount,
    String? monthlyTarget,
    DateTime? targetDate,
    bool isPriority = false,
    List<({int accountId, String amount})> allocations = const [],
  }) async {
    await _record('update $id $name $targetAmount $monthlyTarget $targetDate $isPriority $allocations');
    return Pocket.fromJson(pocketJson(id, name, kind: kind.name, target: targetAmount, monthlyTarget: monthlyTarget));
  }

  @override
  Future<({String allocatedAmount, List<PocketAccountAllocation> accounts})> move(
    int id, {
    required bool allocate,
    required List<({int accountId, String amount})> allocations,
    String? note,
  }) async {
    await _record('${allocate ? 'allocate' : 'withdraw'} $id $allocations $note');
    return (allocatedAmount: '0.00', accounts: const <PocketAccountAllocation>[]);
  }

  @override
  Future<({Pocket pocket, List<int> createdTransactionIds})> cashOut(int id, {int? categoryId, String? note}) async {
    if (failWith != null) throw failWith!;
    calls.add('cashOut $id $categoryId $note');
    await cashOutHold?.future;
    return (pocket: Pocket.fromJson(pocketJson(id, 'Goal', status: 'completed', lockedAt: '2026-12-19T00:00:00Z')), createdTransactionIds: cashOutIds);
  }

  @override
  Future<Pocket> setStatus(int id, PocketStatus status) async {
    statusAttempts++;
    await _record('status $id ${status.name}');
    await statusHold?.future;
    return Pocket.fromJson(pocketJson(id, 'Kantong', status: status.name));
  }

  @override
  Future<void> setMonthlySavingTarget(String? amount) => _record('monthly $amount');
}

void main() {
  late FakePocketsRepo repo;
  final wallets = [
    account(1, 'BCA', 'bank', '3000000.00', allocatedAmount: '2000000.00'),
    account(2, 'GoPay', 'ewallet', '450000.00', allocatedAmount: '500000.00', unallocatedAmount: '-50000.00'),
    account(3, 'Tunai', 'cash', '200000.00'),
  ];
  final categories = [...testCategories, category(13, 'Lainnya', 'expense', icon: 'lainnya')];

  Future<void> pump(
    WidgetTester tester,
    FutureOr<PocketsData> Function() data, {
    bool hidden = false,
    List<Account>? accounts,
    Object? accountsError,
    FutureOr<AccountsData> Function()? accountsData,
  }) async {
    repo = FakePocketsRepo();
    tester.view.physicalSize = const Size(1080, 3600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          pocketsRepositoryProvider.overrideWithValue(repo),
          pocketsProvider.overrideWith((ref) => data()),
          accountsProvider.overrideWith((ref) {
            if (accountsError != null) throw accountsError;
            if (accountsData != null) return accountsData();
            return AccountsData(accounts ?? wallets, '3650000.00', totalAllocated: '2500000.00', totalUnallocated: '1150000.00');
          }),
          categoriesProvider.overrideWith((ref) => categories),
        ],
        child: const MaterialApp(home: PocketsScreen()),
      ),
    );
  }

  Future<void> tapVisible(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> drainToast(WidgetTester tester) => tester.pump(const Duration(seconds: 6));

  Finder field(String key) => find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText));
  Finder inSheet(String label) => find.descendant(of: find.byType(BmkgSheetBody), matching: find.text(label));
  Future<void> tapSheet(WidgetTester tester, String label) => tapVisible(tester, inSheet(label));

  /// Tap that may show a toast: pumpAndSettle would run the toast animation to completion.
  Future<void> tapAction(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Kantong tab default: summary, BmkgPocketCard with wallet badge and actions', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    expect(find.text('Rp 2.500.000'), findsOneWidget);
    expect(find.text('Disisihkan · 52%'), findsOneWidget);
    expect(find.text('Kantong'), findsOneWidget);
    expect(find.text('Goals'), findsOneWidget);
    expect(find.text('Aktif'), findsOneWidget);
    expect(find.text('Arsip'), findsOneWidget);
    expect(find.byType(BmkgPocketCard), findsOneWidget);
    expect(find.textContaining('Pos Kantong'), findsNothing);
    expect(find.textContaining('Tabungan Goal'), findsNothing);
    expect(find.text('Makan & Minum'), findsOneWidget);
    expect(find.text('Uang Makan Bulanan'), findsOneWidget);
    expect(find.text('Saldo Kantong'), findsOneWidget);
    expect(find.descendant(of: find.byType(BmkgPocketCard), matching: find.text('Rp 800.000')), findsOneWidget);
    expect(find.text('BCA'), findsOneWidget); // wallet badge
    expect(find.widgetWithText(FilledButton, 'Isi'), findsOneWidget);
    expect(find.text('Tarik'), findsOneWidget);
    expect(find.text('Pakai'), findsOneWidget);
    expect(find.text('Laptop Baru'), findsNothing); // Goal does not leak into Kantong tab
  });

  testWidgets('Goals tab: priority hero, Goal lainnya, estimasi 3 kondisi, badge header', (tester) async {
    await pump(tester, () => pocketsData(monthlySurplus: '860000.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(find.text('Selesai'), findsOneWidget);
    expect(find.bySemanticsLabel('Prioritas'), findsOneWidget);
    expect(find.text('Goal lainnya'), findsOneWidget);
    expect(find.text('Estimasi tercapai Agu 2027'), findsOneWidget);
    expect(find.text('Target per Bulan terlalu kecil untuk memperkirakan tanggal tercapai. Naikkan Target per Bulan.'), findsOneWidget);
    expect(find.textContaining('bln lagi'), findsNothing);
    expect(find.textContaining('Tanggal target'), findsNothing); // date shown only in detail
    expect(find.text('Rp 500.000'), findsOneWidget);
    expect(find.text('dari Rp 5.000.000'), findsOneWidget);
  });

  testWidgets('sub-tab badges, archived/completed data tampil, sub-tab diingat per jenis', (tester) async {
    final pockets = [
      Pocket.fromJson(pocketJson(2, 'Makan', kind: 'pocket', allocated: '100.00')),
      Pocket.fromJson(pocketJson(3, 'Makan Lama', kind: 'pocket', status: 'archived')),
      Pocket.fromJson(pocketJson(4, 'Tiket', target: '900.00', status: 'completed')),
      Pocket.fromJson(pocketJson(5, 'Liburan Lama', target: '900.00', status: 'archived')),
      Pocket.fromJson(pocketJson(6, 'Warisan', kind: 'pocket', allocated: '50.00', status: 'completed')),
    ];
    await pump(tester, () => pocketsData(pockets: pockets));
    await tester.pumpAndSettle();
    expect(find.text('Warisan'), findsOneWidget); // legacy completed pocket in active Kantong
    expect(find.text('Selesai'), findsOneWidget); // badge in card header
    expect(find.bySemanticsLabel('Arsip, 1 item'), findsNothing);
    await tester.tap(find.text('Arsip'));
    await tester.pumpAndSettle();
    expect(find.text('Makan Lama'), findsOneWidget);
    expect(find.text('Diarsipkan'), findsOneWidget);
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Selesai, 1 item'), findsNothing);
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    expect(find.text('Tiket'), findsOneWidget);
    await tester.tap(find.text('Kantong'));
    await tester.pumpAndSettle();
    expect(find.text('Makan Lama'), findsOneWidget); // Kantong sub-tab remembered (Arsip)
  });

  testWidgets('empty states per kombinasi dan CTA kontekstual', (tester) async {
    await pump(tester, () => pocketsData(pockets: [Pocket.fromJson(pocketJson(1, 'Goal A', target: '100.00'))]));
    await tester.pumpAndSettle();
    expect(find.text('Tidak ada kantong aktif'), findsOneWidget);
    expect(find.text('Buat kantong untuk menyisihkan dana belanja dari dompetmu.'), findsOneWidget);
    await tester.tap(find.text('Arsip'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada kantong diarsipkan'), findsOneWidget);
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada Goal selesai'), findsOneWidget);
    await tester.tap(find.text('Arsip'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada Goal diarsipkan'), findsOneWidget);
  });

  testWidgets('tombol + kontekstual membuka form jenis yang benar tanpa switcher/global', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Buat Kantong'));
    await tester.pumpAndSettle();
    expect(find.text('Buat Kantong'), findsWidgets);
    expect(find.text('Kantong Biasa'), findsNothing);
    expect(find.text('Goal Bertarget'), findsNothing);
    expect(find.text('Target Tabungan per Bulan (semua goal)'), findsNothing);
    expect(find.text('Dompet Sumber'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Buat Goal'));
    await tester.pumpAndSettle();
    expect(find.text('Buat Goal'), findsWidgets);
    // Order: Target per Bulan above Tanggal Target.
    final monthlyY = tester.getTopLeft(find.text('Target per Bulan (opsional)')).dy;
    final dateY = tester.getTopLeft(find.text('Tanggal Target (opsional)')).dy;
    expect(monthlyY, lessThan(dateY));
  });

  testWidgets('buat kantong multi-dompet Per Dompet mengirim alokasi eksplisit; saldo bebas <=0 nonaktif', (tester) async {
    await pump(tester, () => pocketsData(pockets: []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    expect(find.text('Saldo bebas -Rp 50.000'), findsOneWidget); // deficit GoPay disabled
    await tester.enterText(find.byType(TextFormField).first, 'Dana Makan');
    await tester.pump();
    await tapVisible(tester, find.text('BCA'));
    await tester.enterText(field('picker-amount-1'), '300000');
    await tester.pump();
    await tapVisible(tester, inSheet('Tunai'));
    await tester.enterText(field('picker-amount-3'), '100000');
    await tester.pump();
    expect(find.text('Total disisihkan Rp 400.000'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('create Dana Makan pocket null null null false'));
    expect(repo.calls.single, contains('(accountId: 1, amount: 300000)'));
    expect(repo.calls.single, contains('(accountId: 3, amount: 100000)'));
    expect(find.text('Kantong berhasil dibuat.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('alokasi melebihi saldo bebas satu dompet ditolak inline tanpa request', (tester) async {
    await pump(tester, () => pocketsData(pockets: []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Dana');
    await tester.pump();
    await tapVisible(tester, find.text('Tunai'));
    await tester.enterText(field('picker-amount-3'), '200001');
    await tester.pump();
    await tester.pump();
    expect(find.text('Melebihi saldo bebas Tunai (maks. Rp 200.000).'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls, isEmpty);
  });

  testWidgets('Bagi Otomatis: pratinjau berurutan dan total melebihi cap ditolak', (tester) async {
    await pump(tester, () => pocketsData(pockets: []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Dana');
    await tester.pump();
    await tapVisible(tester, find.text('Bagi Otomatis'));
    await tapVisible(tester, find.text('BCA'));
    await tapVisible(tester, find.text('Tunai'));
    await tester.enterText(field('picker-total'), '1100000');
    await tester.pump();
    await tester.pump();
    expect(find.text('BCA — Rp 1.000.000'), findsOneWidget); // BCA unallocated balance
    expect(find.text('Tunai — Rp 100.000'), findsOneWidget);
    await tester.enterText(field('picker-total'), '1300000');
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Total saldo bebas dompet terpilih hanya Rp 1.200.000'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls, isEmpty);
    await tester.enterText(field('picker-total'), '1100000');
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('(accountId: 1, amount: 1000000)'));
    expect(repo.calls.single, contains('(accountId: 3, amount: 100000)'));
    await drainToast(tester);
  });

  testWidgets('form Goal: surplus referensi, auto-fill+kunci tanggal, kosongkan membuka lagi, alert non-blocking', (tester) async {
    await pump(tester, () => pocketsData(pockets: [], monthlySurplus: '400000.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Buat Goal'));
    await tester.pumpAndSettle();
    expect(find.text('Rata-rata surplus bulananmu: Rp 400.000/bln'), findsOneWidget);
    await tester.enterText(field('pocket-name'), 'Liburan');
    await tester.pump();
    await tester.enterText(field('pocket-target'), '8000000');
    await tester.pump();
    await tester.enterText(field('pocket-monthly'), '500000');
    await tester.pump();
    await tester.pump();
    expect(find.text('Otomatis mengikuti Target per Bulan'), findsOneWidget);
    expect(find.text('Melebihi rata-rata surplus'), findsOneWidget);
    expect(find.textContaining('Kamu tetap bisa menyimpannya.'), findsOneWidget);
    // 8M / 500k = 16 months from Jakarta today; date displays as locked.
    expect(find.bySemanticsLabel(RegExp('Tanggal Target, .* terkunci')), findsOneWidget);
    await tester.enterText(field('pocket-monthly'), '');
    await tester.pump();
    await tester.pump();
    expect(find.text('Otomatis mengikuti Target per Bulan'), findsNothing);
    expect(find.text('Tanpa tenggat'), findsNothing); // last auto-filled date kept as manual
    await tester.enterText(field('pocket-monthly'), '500000');
    await tester.pump();
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('create Liburan goal 8000000 500000'));
    expect(find.text('Goal berhasil dibuat.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('Target per Bulan terlalu kecil (>1200 bulan) error inline memblokir simpan', (tester) async {
    await pump(tester, () => pocketsData(pockets: []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Buat Goal'));
    await tester.pumpAndSettle();
    await tester.enterText(field('pocket-name'), 'Rumah');
    await tester.pump();
    await tester.enterText(field('pocket-target'), '200000000');
    await tester.pump();
    await tester.enterText(field('pocket-monthly'), '100000');
    await tester.pump();
    await tester.pump();
    expect(find.text('Target per Bulan terlalu kecil untuk target ini. Naikkan Target per Bulan, lalu coba lagi.'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls, isEmpty);
  });

  testWidgets('edit absolut hanya mengirim baris berubah termasuk pengosongan 0; kind tidak dikirim', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uang Makan Bulanan'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Ubah');
    expect(find.text('Ubah Kantong'), findsOneWidget);
    expect(find.text('Alokasi per Dompet'), findsOneWidget);
    await tester.enterText(field('edit-amount-1'), '0');
    await tester.pump();
    await tester.enterText(field('edit-amount-3'), '50000');
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('update 2 Uang Makan Bulanan'));
    expect(repo.calls.single, contains('(accountId: 1, amount: 0)'));
    expect(repo.calls.single, contains('(accountId: 3, amount: 50000)'));
    expect(find.text('Perubahan disimpan.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('dompet arsip beralokasi hanya bisa diturunkan pada edit', (tester) async {
    final pocket = Pocket.fromJson(
      pocketJson(
        2,
        'Makan',
        kind: 'pocket',
        allocated: '100000.00',
        accounts: [
          {'accountId': 9, 'accountName': 'Mandiri', 'allocatedAmount': '100000.00'},
        ],
      ),
    );
    final accounts = [...wallets, account(9, 'Mandiri', 'bank', '100000.00', archived: true, allocatedAmount: '100000.00')];
    await pump(tester, () => pocketsData(pockets: [pocket]), accounts: accounts);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Makan'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Ubah');
    await tester.enterText(field('edit-amount-9'), '150000');
    await tester.pump();
    await tester.pump();
    expect(find.text('Dompet ini sudah diarsipkan. Alokasinya hanya bisa dikurangi.'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls, isEmpty);
  });

  testWidgets('Goal selesai tidak bisa menaikkan alokasi pada edit, tetap editable nama', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Tiket',
        allocated: '500000.00',
        target: '900000.00',
        status: 'completed',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tiket'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Ubah');
    expect(find.text('Ubah Goal'), findsOneWidget);
    await tester.enterText(field('edit-amount-1'), '600000');
    await tester.pump();
    await tester.pump();
    expect(find.text('Aktifkan lagi untuk menambah dana.'), findsOneWidget);
    await tester.enterText(field('edit-amount-1'), '500000');
    await tester.pump();
    await tester.enterText(field('pocket-name'), 'Tiket Konser');
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('update 4 Tiket Konser'));
    await drainToast(tester);
  });

  testWidgets('detail: Tersimpan di, aksi matriks, riwayat ber-catatan', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laptop Baru'));
    await tester.pumpAndSettle();
    expect(find.text('Tersimpan di'), findsOneWidget);
    expect(inSheet('Tanggal target'), findsOneWidget);
    expect(inSheet('31 Agu 2027'), findsOneWidget);
    expect(inSheet('Estimasi tercapai'), findsOneWidget);
    expect(inSheet('Agu 2027'), findsOneWidget);
    expect(tester.getTopLeft(inSheet('Isi')).dy, lessThan(tester.getTopLeft(inSheet('Tersimpan di')).dy));
    expect(find.text('Rp 1.200.000'), findsWidgets);
    expect(find.text('Isi'), findsOneWidget);
    expect(find.text('Tarik'), findsOneWidget);
    expect(find.text('Ubah'), findsOneWidget);
    expect(find.text('Tandai sebagai Selesai'), findsOneWidget);
    expect(find.text('Cairkan'), findsOneWidget);
    expect(find.text('Arsipkan'), findsOneWidget);
    expect(find.text('Riwayat alokasi'), findsOneWidget);
    expect(find.text('Gajian'), findsNothing);
    await tapSheet(tester, 'Riwayat alokasi');
    expect(find.text('Gajian'), findsOneWidget);
    expect(find.text('+Rp 300.000'), findsOneWidget);
  });

  testWidgets('kartu tanpa ikon titik tiga: tap kartu membuka detail dengan daftar aksi lengkap', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Menu Uang Makan Bulanan'), findsNothing);
    await tester.tap(find.text('Uang Makan Bulanan'));
    await tester.pumpAndSettle();
    for (final label in ['Isi', 'Tarik', 'Pakai', 'Ubah', 'Arsipkan']) {
      expect(inSheet(label), findsOneWidget, reason: label);
    }
    expect(inSheet('Cairkan'), findsNothing);
  });

  testWidgets('Isi multi-dompet mengirim rincian + catatan, pratinjau Aman Dipakai', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Isi'));
    await tester.pumpAndSettle();
    expect(find.text('Isi Uang Makan Bulanan'), findsOneWidget);
    await tapVisible(tester, inSheet('BCA'));
    await tester.enterText(field('picker-amount-1'), '200000');
    await tester.pump();
    await tapVisible(tester, inSheet('Tunai'));
    await tester.enterText(field('picker-amount-3'), '100000');
    await tester.pump();
    await tester.enterText(field('allocation-note'), 'Gajian');
    await tester.pump();
    await tester.pump();
    expect(find.text('Aman Dipakai jadi Rp 2.050.000. Saldo dompet tidak berubah (penyisihan virtual).'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Isi Kantong'));
    expect(repo.calls.single, contains('allocate 2'));
    expect(repo.calls.single, contains('(accountId: 1, amount: 200000)'));
    expect(repo.calls.single, contains('Gajian'));
    expect(find.text('Uang Makan Bulanan berhasil diisi.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('Tarik multi-dompet + Tarik Semua + error server mempertahankan isian', (tester) async {
    final pocket = Pocket.fromJson(
      pocketJson(
        2,
        'Makan',
        kind: 'pocket',
        allocated: '800000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
          {'accountId': 3, 'accountName': 'Tunai', 'allocatedAmount': '300000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [pocket]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tarik'));
    await tester.pumpAndSettle();
    expect(find.text('Tarik dari Makan'), findsOneWidget);
    await tapVisible(tester, find.text('Tarik Semua'));
    expect(find.text('Total ditarik Rp 800.000'), findsOneWidget);
    repo.failWith = const ApiException(
      'Saldo bebas BCA hanya Rp 0. Kurangi nominal untuk dompet ini atau pilih dompet lain.',
      code: 'EXCEEDS_ACCOUNT_FREE_BALANCE',
    );
    await tapAction(tester, find.widgetWithText(FilledButton, 'Tarik Dana'));
    expect(find.textContaining('Saldo bebas BCA hanya Rp 0'), findsOneWidget);
    expect(find.text('Total ditarik Rp 800.000'), findsOneWidget); // input preserved
    repo.failWith = null;
    await tapAction(tester, find.widgetWithText(FilledButton, 'Tarik Dana'));
    expect(repo.calls.single, contains('withdraw 2'));
    expect(repo.calls.single, contains('(accountId: 1, amount: 500000.00)'));
    expect(find.text('Dana ditarik dari Makan.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('tarik Goal selesai: peringatan lalu toast kembali aktif', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Tiket',
        allocated: '500000.00',
        target: '900000.00',
        status: 'completed',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tiket'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Tarik');
    expect(find.text('Menarik dana akan mengaktifkan Goal ini lagi.'), findsOneWidget);
    await tapVisible(tester, find.text('Tarik Semua'));
    await tapAction(tester, find.widgetWithText(FilledButton, 'Tarik Dana'));
    expect(find.text('Tiket kembali aktif.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('arsip berisi: konfirmasi rincian per dompet, tombol tidak disabled, toast persis', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uang Makan Bulanan'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Arsipkan');
    expect(find.text('Arsipkan Uang Makan Bulanan?'), findsOneWidget);
    expect(find.textContaining('Saldo Rp 800.000 akan dikembalikan ke saldo bebas pada dompet asal'), findsOneWidget);
    expect(find.textContaining('• BCA: Rp 800.000'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Arsipkan')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(repo.calls, ['status 2 archived']);
    expect(find.text('Kantong dipindahkan ke Arsip.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('arsip kosong langsung tanpa konfirmasi', (tester) async {
    final kosong = Pocket.fromJson(pocketJson(5, 'Dana Kosong', kind: 'pocket'));
    await pump(tester, () => pocketsData(pockets: [kosong], allocated: '0.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dana Kosong'));
    await tester.pumpAndSettle();
    await tapAction(tester, inSheet('Arsipkan'));
    expect(find.text('Arsipkan Dana Kosong?'), findsNothing);
    expect(repo.calls, ['status 5 archived']);
    expect(find.text('Kantong dipindahkan ke Arsip.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('Tandai sebagai Selesai toast persis; aktifkan lagi dari Selesai', (tester) async {
    final sepatu = Pocket.fromJson(
      pocketJson(
        4,
        'Sepatu Lari',
        allocated: '600000.00',
        target: '600000.00',
        est: estimate('reached', months: 0, basis: 'monthlyTarget'),
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '600000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [sepatu]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(find.text('Tercapai'), findsOneWidget);
    await tapAction(tester, find.text('Tandai sebagai Selesai'));
    expect(repo.calls, ['status 4 completed']);
    expect(find.text('Sepatu Lari ditandai selesai. Saldo tetap tersisih dan masih bisa diubah atau ditarik.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('Cairkan: rincian, kategori tebakan, catatan default, sukses toast jumlah transaksi', (tester) async {
    final sepatu = Pocket.fromJson(
      pocketJson(
        4,
        'Sepatu Lari',
        allocated: '600000.00',
        target: '600000.00',
        est: estimate('reached', months: 0, basis: 'monthlyTarget'),
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '400000.00'},
          {'accountId': 3, 'accountName': 'Tunai', 'allocatedAmount': '200000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [sepatu]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Cairkan'));
    expect(find.text('Cairkan Sepatu Lari?'), findsOneWidget);
    expect(find.text('• BCA: Rp 400.000'), findsOneWidget);
    expect(find.text('• Tunai: Rp 200.000'), findsOneWidget);
    expect(find.text('Lainnya'), findsOneWidget);
    expect(find.text('Pencairan Goal: Sepatu Lari'), findsOneWidget);
    expect(find.textContaining('Aman Dipakai tidak terpotong dua kali.'), findsOneWidget);
    await tapAction(tester, find.descendant(of: find.byType(BmkgSheetBody), matching: find.widgetWithText(FilledButton, 'Cairkan')));
    expect(repo.calls.single, 'cashOut 4 13 Pencairan Goal: Sepatu Lari');
    expect(find.text('Goal dicairkan. 2 transaksi keluar dicatat.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('Cairkan alokasi nol tanpa pemilih kategori', (tester) async {
    final goal = Pocket.fromJson(pocketJson(4, 'Kosong', target: '100000.00', status: 'completed'));
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kosong'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Cairkan');
    expect(find.text('Tidak ada transaksi yang dicatat. Goal pindah ke Selesai dalam kondisi terkunci.'), findsOneWidget);
    expect(find.text('Kategori'), findsNothing);
    repo.cashOutIds = [];
    await tapAction(tester, find.descendant(of: find.byType(BmkgSheetBody), matching: find.widgetWithText(FilledButton, 'Cairkan')));
    expect(repo.calls.single, 'cashOut 4 null null');
    expect(find.text('Goal dicairkan dan terkunci.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('Cairkan pra-cek saldo kurang menonaktifkan tombol', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Sepatu',
        allocated: '600000.00',
        target: '600000.00',
        accounts: [
          {'accountId': 3, 'accountName': 'Tunai', 'allocatedAmount': '600000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sepatu'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Cairkan');
    expect(find.textContaining('Saldo Tunai tidak cukup untuk mencairkan alokasi Rp 600.000'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.descendant(of: find.byType(BmkgSheetBody), matching: find.widgetWithText(FilledButton, 'Cairkan')));
    expect(button.onPressed, isNull);
    expect(repo.calls, isEmpty);
  });

  testWidgets('INSUFFICIENT_BALANCE server mempertahankan sheet dan isian', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Sepatu',
        allocated: '100000.00',
        target: '100000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sepatu'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Cairkan');
    repo.failWith = const ApiException(
      'Saldo BCA tidak cukup untuk mencairkan alokasi Rp 100.000. Saldo dompet itu Rp 50.000. Tambah saldo atau tarik sebagian alokasi dulu, lalu coba lagi.',
      code: 'INSUFFICIENT_BALANCE',
      status: 409,
    );
    await tapAction(tester, find.descendant(of: find.byType(BmkgSheetBody), matching: find.widgetWithText(FilledButton, 'Cairkan')));
    expect(find.text('Cairkan Sepatu?'), findsOneWidget);
    expect(find.textContaining('Saldo dompet itu Rp 50.000'), findsOneWidget);
    expect(find.text('Pencairan Goal: Sepatu'), findsOneWidget);
  });

  testWidgets('Goal terkunci badge Dicairkan tanpa aksi mutasi di kartu/menu/detail', (tester) async {
    final goal = Pocket.fromJson(pocketJson(4, 'Sepatu', target: '100000.00', status: 'completed', lockedAt: '2026-12-19T00:00:00Z'));
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selesai'));
    await tester.pumpAndSettle();
    expect(find.text('Dicairkan'), findsOneWidget);
    expect(find.bySemanticsLabel('Menu Sepatu'), findsNothing);
    await tester.tap(find.text('Sepatu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Goal ini sudah dicairkan dan terkunci.'), findsOneWidget);
    expect(find.text('Ubah'), findsNothing);
    expect(find.text('Riwayat alokasi'), findsOneWidget);
  });

  testWidgets('double-tap Cairkan hanya satu request', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Sepatu',
        allocated: '100000.00',
        target: '100000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sepatu'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Cairkan');
    repo.cashOutHold = Completer<void>();
    final button = find.descendant(of: find.byType(BmkgSheetBody), matching: find.widgetWithText(FilledButton, 'Cairkan'));
    final center = tester.getCenter(button);
    await tester.tapAt(center);
    await tester.pump();
    await tester.tapAt(center);
    await tester.pump();
    expect(repo.calls.length, 1);
    repo.cashOutHold!.complete();
    await tester.pumpAndSettle();
    await drainToast(tester);
  });

  testWidgets('Hide Balance memask nominal kartu dan detail, badge tetap tampil', (tester) async {
    await pump(tester, () => pocketsData(), hidden: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text(maskedAmount), findsWidgets);
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text('Estimasi tercapai Agu 2027'), findsOneWidget);
  });

  testWidgets('defisit Sesuaikan membuka Tarik Bagi Otomatis terisi defisit', (tester) async {
    await pump(tester, () => pocketsData(total: '2950000.00', allocated: '3100000.00'));
    await tester.pumpAndSettle();
    expect(find.text('Kantong Melebihi Saldo Rp 150.000'), findsOneWidget);
    await tester.tap(find.text('Sesuaikan'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Uang Makan Bulanan')));
    await tester.pumpAndSettle();
    expect(find.text('Tarik dari Uang Makan Bulanan'), findsOneWidget);
    expect(find.text('150.000'), findsOneWidget);
    expect(find.text('BCA — Rp 150.000'), findsOneWidget);
    await tapAction(tester, find.widgetWithText(FilledButton, 'Tarik Dana'));
    expect(repo.calls.single, contains('withdraw 2'));
    expect(repo.calls.single, contains('(accountId: 1, amount: 150000)'));
    await drainToast(tester);
  });

  testWidgets('loading skeleton dan error Coba Lagi', (tester) async {
    await pump(tester, () => Completer<PocketsData>().future);
    await tester.pump();
    expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
  });

  testWidgets('error Coba Lagi', (tester) async {
    var attempts = 0;
    await pump(tester, () {
      attempts++;
      throw const ApiException('Periksa koneksimu, lalu coba lagi.');
    });
    await tester.pumpAndSettle();
    expect(find.text('Kantong belum bisa dimuat'), findsOneWidget);
    final before = attempts;
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(attempts, greaterThan(before));
  });

  testWidgets('Pakai multi-dompet: sheet pilih dompet lalu form terisi preset', (tester) async {
    final pocket = Pocket.fromJson(
      pocketJson(
        2,
        'Makan',
        kind: 'pocket',
        allocated: '800000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '500000.00'},
          {'accountId': 3, 'accountName': 'Tunai', 'allocatedAmount': '300000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [pocket]));
    await tester.pumpAndSettle();
    expect(find.text('BCA · Tunai'), findsOneWidget); // 2-wallet badge
    await tester.tap(find.text('Pakai'));
    await tester.pumpAndSettle();
    expect(find.text('Pakai dari dompet mana?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Tunai')));
    await tester.pumpAndSettle();
    expect(find.text('Catat Transaksi'), findsOneWidget);
    expect(find.text('Sumber Alokasi'), findsOneWidget);
    expect(find.text('Makan'), findsOneWidget);
    expect(find.text('Tunai'), findsOneWidget);
    expect(find.text('Habiskan Semua'), findsOneWidget);
  });

  testWidgets('edit Goal: monthlyTarget awal dari pocket, sen tak disentuh dikirim persis', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Liburan',
        allocated: '100000.50',
        target: '8000000.50',
        monthlyTarget: '500000.50',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.50'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal], monthlySurplus: '900000.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liburan'));
    await tester.pumpAndSettle();
    expect(inSheet('Target per bulan'), findsOneWidget);
    expect(inSheet('Rp 500.000,50'), findsOneWidget);
    await tapSheet(tester, 'Ubah');
    expect(find.text('500.000'), findsOneWidget); // not the 900.000 surplus
    await tester.enterText(field('pocket-name'), 'Liburan Bali');
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('update 4 Liburan Bali 8000000.50 500000.50'));
    expect(repo.calls.single, contains('[]')); // unchanged allocations not sent
    await drainToast(tester);
  });

  testWidgets('Cairkan kategori dapat diganti dari tebakan', (tester) async {
    final goal = Pocket.fromJson(
      pocketJson(
        4,
        'Kopi Enak',
        allocated: '100000.00',
        target: '100000.00',
        accounts: [
          {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '100000.00'},
        ],
      ),
    );
    await pump(tester, () => pocketsData(pockets: [goal]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kopi Enak'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Cairkan');
    expect(find.text('Makan & Minum'), findsOneWidget); // guessed from name
    await tester.tap(find.text('Makan & Minum'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Belanja')).last);
    await tester.pumpAndSettle();
    await tapAction(tester, find.descendant(of: find.byType(BmkgSheetBody), matching: find.widgetWithText(FilledButton, 'Cairkan')));
    expect(repo.calls.single, contains('cashOut 4 11'));
    await drainToast(tester);
  });

  testWidgets('tanpa dompet aktif: callout + Tambah Dompet, simpan tanpa alokasi diizinkan', (tester) async {
    await pump(tester, () => pocketsData(pockets: []), accounts: [account(1, 'BCA', 'bank', '0.00', archived: true)]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada dompet aktif untuk menyimpan alokasi.'), findsOneWidget);
    expect(find.text('Tambah Dompet'), findsOneWidget);
    await tester.enterText(field('pocket-name'), 'Dana');
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('create Dana pocket'));
    await drainToast(tester);
  });

  testWidgets('akun gagal dimuat saat membuat: simpan tanpa alokasi diizinkan', (tester) async {
    await pump(tester, () => pocketsData(pockets: []), accountsError: const ApiException('Server tidak terjangkau.'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    expect(find.text('Dompet belum bisa dimuat'), findsOneWidget);
    await tester.enterText(field('pocket-name'), 'Dana');
    await tester.pump();
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(repo.calls.single, contains('create Dana pocket'));
    await drainToast(tester);
  });

  testWidgets('alert surplus dari tanggal manual tampil dan Simpan tetap aktif', (tester) async {
    final goal = Pocket.fromJson(pocketJson(4, 'Liburan', allocated: '0.00', target: '12000000.00', targetDate: '2027-01-31'));
    await pump(tester, () => pocketsData(pockets: [goal], monthlySurplus: '500000.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liburan'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Ubah');
    expect(find.text('Melebihi rata-rata surplus'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Simpan'));
    expect(button.onPressed, isNotNull);
  });

  testWidgets('estimasi targetDate di kartu: bulan lagi dan bulan ini', (tester) async {
    final goals = [
      Pocket.fromJson(
        pocketJson(
          4,
          'A',
          target: '100.00',
          est: estimate('estimated', months: 5, reachMonth: '2027-05', basis: 'targetDate'),
        ),
      ),
      Pocket.fromJson(
        pocketJson(
          5,
          'B',
          target: '100.00',
          est: estimate('estimated', months: 0, reachMonth: '2026-12', basis: 'targetDate'),
        ),
      ),
    ];
    await pump(tester, () => pocketsData(pockets: goals));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(find.text('Target tercapai 5 bulan lagi'), findsOneWidget);
    expect(find.text('Target tercapai bulan ini'), findsOneWidget);
  });

  testWidgets('layout 360dp: Goals 3 sub-tab, form picker, sheet Cairkan tanpa overflow', (tester) async {
    await pump(tester, () => pocketsData());
    tester.view.physicalSize = const Size(1080, 2400); // 360x800 dp
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.bySemanticsLabel('Buat Goal'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laptop Baru'));
    await tester.pumpAndSettle();
    await tapSheet(tester, 'Cairkan');
    expect(find.text('Cairkan Laptop Baru?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('error server form mempertahankan isian', (tester) async {
    await pump(tester, () => pocketsData(pockets: []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Dana');
    await tester.pump();
    repo.failWith = const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.');
    await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
    expect(find.textContaining('Isianmu tetap tersimpan.'), findsOneWidget);
    expect(find.text('Dana'), findsOneWidget);
  });

  group('sweep akhir Gelombang C', () {
    testWidgets('C1: tanggal target >50 tahun membuka picker tanpa crash dan simpan tanpa sentuh mempertahankan tanggal', (tester) async {
      final goal = Pocket.fromJson(pocketJson(4, 'Pensiun', target: '10000000.00', targetDate: '2080-01-31'));
      await pump(tester, () => pocketsData(pockets: [goal]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pensiun'));
      await tester.pumpAndSettle();
      await tapSheet(tester, 'Ubah');
      expect(find.text('31 Jan 2080'), findsOneWidget);
      await tapVisible(tester, find.text('31 Jan 2080'));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('2080'), findsWidgets, reason: 'picker mencakup tanggal tersimpan');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls.single, contains('2080-01-31'), reason: 'tanggal tidak ter-clamp diam-diam');
      await drainToast(tester);
    });

    testWidgets('C1: tanggal target sebelum 2000 membuka picker dan dapat dihapus', (tester) async {
      final goal = Pocket.fromJson(pocketJson(4, 'Warisan', target: '10000000.00', targetDate: '1995-06-15'));
      await pump(tester, () => pocketsData(pockets: [goal]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Warisan'));
      await tester.pumpAndSettle();
      await tapSheet(tester, 'Ubah');
      expect(find.text('15 Jun 1995'), findsOneWidget);
      await tapVisible(tester, find.text('15 Jun 1995'));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.bySemanticsLabel('Hapus tanggal'));
      expect(find.text('Tanpa tenggat'), findsOneWidget);
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls.single, contains('update 4 Warisan 10000000.00 null null'));
      await drainToast(tester);
    });

    testWidgets('C2: double-tap Tandai sebagai Selesai hanya satu request; gagal dapat dicoba lagi', (tester) async {
      final sepatu = Pocket.fromJson(
        pocketJson(
          4,
          'Sepatu Lari',
          allocated: '600000.00',
          target: '600000.00',
          est: estimate('reached', months: 0, basis: 'monthlyTarget'),
          accounts: [
            {'accountId': 1, 'accountName': 'BCA', 'allocatedAmount': '600000.00'},
          ],
        ),
      );
      await pump(tester, () => pocketsData(pockets: [sepatu]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();
      repo.statusHold = Completer<void>();
      await tester.ensureVisible(find.text('Tandai sebagai Selesai'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tandai sebagai Selesai'));
      await tester.tap(find.text('Tandai sebagai Selesai'), warnIfMissed: false);
      await tester.pump();
      expect(repo.statusAttempts, 1);
      repo.statusHold!.complete();
      repo.statusHold = null;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.calls, ['status 4 completed']);
      await drainToast(tester);

      // Failure re-enables the action.
      repo.failWith = const ApiException('Server sibuk.');
      await tester.tap(find.text('Tandai sebagai Selesai'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Server sibuk.'), findsOneWidget);
      await drainToast(tester);
      repo.failWith = null;
      await tester.tap(find.text('Tandai sebagai Selesai'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.calls.where((c) => c == 'status 4 completed'), hasLength(2));
      await drainToast(tester);
    });

    testWidgets('C2: double-tap konfirmasi Arsip hanya satu sheet/request', (tester) async {
      await pump(tester, () => pocketsData());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uang Makan Bulanan'));
      await tester.pumpAndSettle();
      await tapSheet(tester, 'Arsipkan');
      expect(find.text('Arsipkan Uang Makan Bulanan?'), findsOneWidget);
      repo.statusHold = Completer<void>();
      final confirm = find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Arsipkan'));
      await tester.tap(confirm);
      await tester.tap(confirm, warnIfMissed: false);
      await tester.pump();
      expect(repo.statusAttempts, 1);
      repo.statusHold!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(repo.calls, ['status 2 archived']);
      await drainToast(tester);
    });

    testWidgets('C4+C3: Aktifkan Lagi dari form gagal tetap terbuka, isian utuh, error termask; sukses menutup', (tester) async {
      final lama = Pocket.fromJson(pocketJson(5, 'Dana Lama', kind: 'pocket', status: 'archived'));
      await pump(tester, () => pocketsData(pockets: [lama], allocated: '0.00'), hidden: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arsip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dana Lama'));
      await tester.pumpAndSettle();
      await tapSheet(tester, 'Ubah');
      expect(find.text('Ubah Kantong'), findsOneWidget);
      repo.failWith = const ApiException('Saldo bebas hanya Rp 123.456. Coba lagi.', code: 'EXCEEDS_ACCOUNT_FREE_BALANCE');
      await tapVisible(tester, find.text('Aktifkan Lagi'));
      expect(find.text('Ubah Kantong'), findsOneWidget, reason: 'form tidak pop saat gagal');
      expect(find.text('Dana Lama'), findsWidgets, reason: 'isian utuh');
      expect(find.textContaining('123.456'), findsNothing, reason: 'nominal error termask');
      expect(find.textContaining(maskedAmount), findsWidgets);
      repo.failWith = null;
      await tapAction(tester, find.text('Aktifkan Lagi'));
      expect(find.text('Ubah Kantong'), findsNothing, reason: 'sukses menutup form');
      expect(find.text('Dana Lama aktif lagi.'), findsOneWidget);
      await drainToast(tester);
    });

    testWidgets('C3: error muat kantong dan dompet termask saat Hide Balance aktif', (tester) async {
      await pump(tester, () => throw const ApiException('Gagal memuat, saldo Rp 987.654 tidak terbaca.'), hidden: true);
      await tester.pumpAndSettle();
      expect(find.text('Kantong belum bisa dimuat'), findsOneWidget);
      expect(find.textContaining('987.654'), findsNothing);
      expect(find.textContaining(maskedAmount), findsWidgets);
    });

    testWidgets('C3: error muat dompet di picker termask saat Hide Balance aktif', (tester) async {
      await pump(tester, () => pocketsData(pockets: []), hidden: true, accountsError: const ApiException('Dompet Rp 555.444 gagal dimuat.'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buat Kantong Pertama'));
      await tester.pumpAndSettle();
      expect(find.text('Dompet belum bisa dimuat'), findsOneWidget);
      expect(find.textContaining('555.444'), findsNothing);
    });

    testWidgets('C7-i: dompet terpilih yang saldo bebasnya jadi 0 sesudah refresh dapat dibatalkan', (tester) async {
      var current = [account(1, 'BCA', 'bank', '3000000.00', allocatedAmount: '2000000.00'), account(3, 'Tunai', 'cash', '200000.00')];
      await pump(tester, () => pocketsData(pockets: []), accountsData: () => AccountsData(current, '3200000.00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buat Kantong Pertama'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Dana');
      await tapVisible(tester, inSheet('BCA'));
      await tester.enterText(field('picker-amount-1'), '100000');
      await tester.pump();
      current = [account(1, 'BCA', 'bank', '2000000.00', allocatedAmount: '2000000.00'), account(3, 'Tunai', 'cash', '200000.00')];
      final container = ProviderScope.containerOf(tester.element(find.byType(PocketsScreen)));
      container.invalidate(accountsProvider);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue, reason: 'masih terpilih');
      await tapVisible(tester, inSheet('BCA'));
      expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isFalse, reason: 'dapat dibatalkan');
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls.single, contains('create Dana pocket'));
      expect(repo.calls.single, isNot(contains('accountId: 1')));
      await drainToast(tester);
    });

    testWidgets('C7-i: dompet hilang memblokir simpan sampai pilihan dibersihkan', (tester) async {
      var current = [account(1, 'BCA', 'bank', '3000000.00'), account(3, 'Tunai', 'cash', '200000.00')];
      await pump(tester, () => pocketsData(pockets: []), accountsData: () => AccountsData(current, '3200000.00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buat Kantong Pertama'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Dana');
      await tapVisible(tester, inSheet('BCA'));
      await tester.enterText(field('picker-amount-1'), '100000');
      current = [account(3, 'Tunai', 'cash', '200000.00')];
      ProviderScope.containerOf(tester.element(find.byType(PocketsScreen))).invalidate(accountsProvider);
      await tester.pumpAndSettle();
      expect(find.text('Dompet terpilih tidak tersedia'), findsOneWidget);
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls, isEmpty);
      expect(find.text('Buat Kantong'), findsWidgets);
      await tapVisible(tester, find.text('Batalkan Pilihan'));
      expect(find.text('Dompet terpilih tidak tersedia'), findsNothing);
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls.single, contains('create Dana pocket'));
      expect(repo.calls.single, isNot(contains('accountId: 1')));
      await drainToast(tester);
    });

    testWidgets('C7-i: dompet terpilih yang menjadi arsip tampil, memblokir simpan, lalu dapat dibatalkan', (tester) async {
      var current = [account(1, 'BCA', 'bank', '3000000.00', allocatedAmount: '2000000.00'), account(3, 'Tunai', 'cash', '200000.00')];
      await pump(tester, () => pocketsData(pockets: []), accountsData: () => AccountsData(current, '3200000.00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buat Kantong Pertama'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Dana');
      await tapVisible(tester, inSheet('BCA'));
      await tester.enterText(field('picker-amount-1'), '100000');
      await tester.pump();
      current = [account(1, 'BCA', 'bank', '3000000.00', allocatedAmount: '2000000.00', archived: true), account(3, 'Tunai', 'cash', '200000.00')];
      final container = ProviderScope.containerOf(tester.element(find.byType(PocketsScreen)));
      container.invalidate(accountsProvider);
      await tester.pumpAndSettle();
      expect(find.textContaining('Diarsipkan · tidak ikut disimpan'), findsOneWidget);
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls, isEmpty, reason: 'tidak hilang diam-diam dari hasil simpan');
      expect(find.text('Buat Kantong'), findsWidgets);
      await tapVisible(tester, inSheet('BCA'));
      await tapAction(tester, find.widgetWithText(FilledButton, 'Simpan'));
      expect(repo.calls.single, contains('create Dana pocket'));
      expect(repo.calls.single, isNot(contains('accountId: 1')));
      await drainToast(tester);
    });
  });
}
