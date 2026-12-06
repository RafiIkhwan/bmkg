import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/feedback.dart';
import 'package:bmkg/design_system/sheets.dart';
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

  Future<void> _record(String call) async {
    if (failWith != null) throw failWith!;
    calls.add(call);
  }

  @override
  Future<List<PocketAllocation>> allocations(int id) async => [
    PocketAllocation.fromJson({'direction': 'allocate', 'amount': '300000.00', 'createdAt': '2026-12-02T03:00:00.000Z'}),
    PocketAllocation.fromJson({'direction': 'withdraw', 'amount': '50000.00', 'createdAt': '2026-12-01T03:00:00.000Z'}),
  ];

  @override
  Future<void> move(int id, {required bool allocate, required String amount}) => _record('${allocate ? 'allocate' : 'withdraw'} $id $amount');

  @override
  Future<void> cashOut(int id) => _record('cashOut $id');

  @override
  Future<void> setStatus(int id, PocketStatus status) => _record('status $id ${status.name}');

  @override
  Future<void> save({int? id, required String name, required PocketKind kind, String? targetAmount, DateTime? targetDate, bool isPriority = false, PocketStatus? status}) =>
      _record('save $id $name ${kind.name} $targetAmount $isPriority');

  @override
  Future<void> setMonthlySavingTarget(String amount) => _record('monthly $amount');
}

void main() {
  late FakePocketsRepo repo;

  Future<void> pump(WidgetTester tester, FutureOr<PocketsData> Function() data, {bool hidden = false}) async {
    repo = FakePocketsRepo();
    tester.view.physicalSize = const Size(1080, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          pocketsRepositoryProvider.overrideWithValue(repo),
          pocketsProvider.overrideWith((ref) => data()),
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

  /// Menutup toast yang masih tampil supaya test tidak menyisakan animasi.
  Future<void> drainToast(WidgetTester tester) => tester.pump(const Duration(seconds: 6));

  testWidgets('default: segmented summary, priority hero and compact cards', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    expect(find.text('Rp 2.500.000'), findsOneWidget); // Disisihkan
    expect(find.text('Rp 2.350.000'), findsOneWidget); // Aman Dipakai
    expect(find.text('Disisihkan · 52%'), findsOneWidget);
    expect(find.text('Aman Dipakai · 48%'), findsOneWidget);
    expect(find.text('52% dari Total Saldo Rp 4.850.000 sudah disisihkan. Saldo dompet tidak berpindah.'), findsOneWidget);
    expect(find.text('Kantong lainnya'), findsOneWidget); // ada hero prioritas: sisanya di bawah judul ini
    expect(find.text('Aktif'), findsOneWidget);
    expect(find.text('Selesai & Arsip'), findsOneWidget);

    // Goal prioritas: kartu hero dengan insight.
    expect(find.text('Prioritas'), findsOneWidget);
    expect(find.text('Rp 1.200.000'), findsOneWidget);
    expect(find.text('dari Rp 8.000.000'), findsOneWidget);
    expect(find.text('15%'), findsWidgets);
    expect(find.text('Estimasi tercapai Agu 2027 · 8 bln lagi'), findsOneWidget);

    // Kartu ringkas: ring di kanan, tanpa label jenis.
    expect(find.text('Rp 500.000 / Rp 5.000.000'), findsOneWidget);
    expect(find.text('Surplus bulanan belum mencukupi untuk mencapai target. Butuh minimal Rp 750.000/bln.'), findsOneWidget);
    expect(find.text('Kantong Biasa · tanpa target'), findsOneWidget);
    expect(find.text('Rp 800.000'), findsOneWidget);
    expect(find.byType(BmkgStatusBanner), findsNothing);
  });

  testWidgets('Hide Balance masks amounts but keeps percentages and estimates', (tester) async {
    await pump(tester, () => pocketsData(), hidden: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text('52% dari Total Saldo sudah disisihkan. Nominal disembunyikan.'), findsOneWidget);
    expect(find.text('$maskedAmount / $maskedAmount'), findsOneWidget);
    expect(find.text('dari $maskedAmount'), findsOneWidget);
    expect(find.text('Estimasi tercapai Agu 2027 · 8 bln lagi'), findsOneWidget);
    expect(find.text('Surplus bulanan belum mencukupi untuk mencapai target. Butuh minimal $maskedAmount/bln.'), findsOneWidget);
  });

  testWidgets('Hide Balance also masks amounts inside a server error toast', (tester) async {
    final sepatu = Pocket.fromJson(pocketJson(4, 'Sepatu Lari', allocated: '600000.00', target: '600000.00', targetDate: '2026-12-15', est: estimate('reached', months: 0)));
    await pump(tester, () => pocketsData(pockets: [sepatu, figmaPockets.first]), hidden: true);
    await tester.pumpAndSettle();
    repo.failWith = const ApiException('Sisa Aman Dipakai hanya Rp 2.350.000. Kurangi nominal dulu.');
    await tester.ensureVisible(find.text('Tandai Selesai'));
    await tester.tap(find.text('Tandai Selesai'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Rp 2.350.000'), findsNothing);
    expect(find.textContaining('Sisa Aman Dipakai hanya $maskedAmount.'), findsOneWidget);
    await drainToast(tester);
  });

  testWidgets('empty: invites the first pocket and opens the create sheet', (tester) async {
    await pump(tester, () => pocketsData(pockets: [], total: '2100000.00', allocated: '0.00', monthlySavingTarget: null));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada Kantong atau Goal'), findsOneWidget);
    expect(find.text('Rp 2.100.000'), findsOneWidget);
    await tester.tap(find.text('Buat Kantong Pertama'));
    await tester.pumpAndSettle();
    expect(find.text('Buat Kantong'), findsOneWidget);
    // No monthly saving target yet, so the goal form asks for one.
    expect(find.text('Target tabungan bulanan (opsional)'), findsOneWidget);

    final save = find.widgetWithText(FilledButton, 'Simpan');
    await tapVisible(tester, save);
    expect(find.text('Nama kantong wajib diisi.'), findsOneWidget);
    expect(find.text('Masukkan target lebih dari 0.'), findsOneWidget);
    expect(repo.calls, isEmpty);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Laptop Baru');
    await tester.enterText(fields.at(1), '8000000');
    await tester.enterText(fields.at(2), '1000000');
    await tapVisible(tester, find.text('Jadikan Goal prioritas'));
    await tapVisible(tester, save);
    expect(repo.calls, ['save null Laptop Baru goal 8000000 true', 'monthly 1000000']);
    expect(find.text('Buat Kantong'), findsNothing);
    await drainToast(tester);
  });

  testWidgets('the + in the TopBar opens the create sheet', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Buat kantong baru'));
    await tester.pumpAndSettle();
    expect(find.text('Buat Kantong'), findsOneWidget);
  });

  testWidgets('loading shows a skeleton', (tester) async {
    await pump(tester, () => Completer<PocketsData>().future);
    await tester.pump();
    expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
  });

  testWidgets('error shows Coba Lagi and retries', (tester) async {
    var attempts = 0;
    await pump(tester, () {
      attempts++;
      throw const ApiException('Periksa koneksimu, lalu coba lagi.');
    });
    await tester.pumpAndSettle();
    expect(find.text('Kantong belum bisa dimuat'), findsOneWidget);
    expect(find.text('Periksa koneksimu, lalu coba lagi.'), findsOneWidget);
    final before = attempts; // Riverpod also retries on its own, so only "more than before" is stable
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(attempts, greaterThan(before));
  });

  testWidgets('Kantong Melebihi Saldo: full red bar, banner, Sesuaikan opens a prefilled Tarik Dana', (tester) async {
    // Rp 3.100.000 disisihkan over Rp 2.950.000 real after an emergency expense.
    await pump(tester, () => pocketsData(total: '2950000.00', allocated: '3100000.00'));
    await tester.pumpAndSettle();
    expect(find.text('Kantong Melebihi Saldo Rp 150.000'), findsOneWidget);
    expect(find.text('-Rp 150.000'), findsOneWidget);
    expect(find.text('Melebihi saldo 5%'), findsOneWidget);
    expect(find.textContaining('Aman Dipakai 0%'), findsNothing); // tanpa bar hijau
    expect(find.text('Total Saldo tinggal Rp 2.950.000. Kurangi dana yang disisihkan agar Aman Dipakai tidak minus.'), findsOneWidget);

    await tester.tap(find.text('Sesuaikan'));
    await tester.pumpAndSettle();
    expect(find.text('Tarik dana dari kantong mana?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(BmkgSheetBody), matching: find.text('Uang Makan Bulanan')));
    await tester.pumpAndSettle();

    expect(find.text('Tarik dari Uang Makan Bulanan'), findsOneWidget);
    expect(find.text('150.000'), findsOneWidget); // prefilled with the deficit
    expect(find.text('Aman Dipakai jadi Rp 0. Saldo dompet tidak berubah (penyisihan virtual).'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Tarik Dana'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['withdraw 2 150000']);
    await drainToast(tester);
  });

  testWidgets('tapping a card opens the detail sheet with progress, Isi/Tarik/Ubah and recent history', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laptop Baru'));
    await tester.pumpAndSettle();
    expect(find.text('Isi'), findsOneWidget);
    expect(find.text('Tarik'), findsOneWidget);
    expect(find.bySemanticsLabel('Ubah'), findsOneWidget);
    expect(find.text('Riwayat alokasi'), findsOneWidget);
    expect(find.text('Diisi'), findsOneWidget);
    expect(find.text('+Rp 300.000'), findsOneWidget);
    expect(find.text('Ditarik'), findsOneWidget);
    expect(find.text('-Rp 50.000'), findsOneWidget);
  });

  testWidgets('allocation sheet: presets, capped at Aman Dipakai, live preview, keeps input on error', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laptop Baru'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Isi'));
    await tester.pumpAndSettle();
    expect(find.text('Isi Laptop Baru'), findsOneWidget);
    expect(find.text('Aman Dipakai saat ini Rp 2.350.000'), findsOneWidget);
    expect(find.text('Maks. Rp 2.350.000 (Aman Dipakai)'), findsOneWidget);
    for (final chip in ['25%', '50%', 'Maks']) {
      expect(find.text(chip), findsOneWidget);
    }

    await tester.enterText(find.byType(TextFormField), '2400000');
    await tester.tap(find.widgetWithText(FilledButton, 'Isi Kantong'));
    await tester.pumpAndSettle();
    expect(find.text('Melebihi Aman Dipakai.'), findsOneWidget);
    expect(repo.calls, isEmpty);

    await tester.tap(find.text('50%'));
    await tester.pump();
    expect(find.text('1.175.000'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '300000');
    await tester.pump();
    expect(find.text('Aman Dipakai jadi Rp 2.050.000. Saldo dompet tidak berubah (penyisihan virtual).'), findsOneWidget);
    repo.failWith = const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.');
    await tester.tap(find.widgetWithText(FilledButton, 'Isi Kantong'));
    await tester.pumpAndSettle();
    expect(find.text('Server tidak terjangkau'), findsOneWidget);
    expect(find.text('300.000'), findsOneWidget);

    repo.failWith = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['allocate 1 300000']);
    await drainToast(tester);
  });

  testWidgets('reached goal: Tercapai with Cairkan (confirmed) and Tandai Selesai', (tester) async {
    final sepatu = Pocket.fromJson(pocketJson(4, 'Sepatu Lari', allocated: '600000.00', target: '600000.00', targetDate: '2026-12-15', est: estimate('reached', months: 0)));
    await pump(tester, () => pocketsData(pockets: [sepatu, figmaPockets.first]));
    await tester.pumpAndSettle();
    expect(find.text('Tercapai'), findsOneWidget);
    expect(find.text('100%'), findsWidgets);

    await tester.tap(find.text('Cairkan'));
    await tester.pumpAndSettle();
    expect(find.text('Cairkan Sepatu Lari?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Cairkan')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(repo.calls, ['cashOut 4']);
    expect(find.text('Sepatu Lari dicairkan.'), findsOneWidget);

    await tester.tap(find.text('Tandai Selesai'));
    await tester.pump();
    expect(repo.calls.last, 'status 4 completed');
    await drainToast(tester);
  });

  testWidgets('filter Selesai & Arsip lists finished pockets only', (tester) async {
    final selesai = Pocket.fromJson(pocketJson(6, 'Tiket Konser', allocated: '0.00', target: '900000.00', status: 'completed'));
    await pump(tester, () => pocketsData(pockets: [...figmaPockets, selesai]));
    await tester.pumpAndSettle();
    expect(find.text('Kantong lainnya'), findsOneWidget);
    expect(find.text('Tiket Konser'), findsNothing);
    await tester.tap(find.text('Selesai & Arsip'));
    await tester.pumpAndSettle();
    expect(find.text('Kantong lainnya'), findsNothing); // tanpa hero, daftar langsung tanpa judul
    expect(find.text('Tiket Konser'), findsOneWidget);
    expect(find.text('Laptop Baru'), findsNothing);
  });

  testWidgets('edit sheet: archiving is blocked until the pocket is empty', (tester) async {
    await pump(tester, () => pocketsData());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uang Makan Bulanan'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Ubah'));
    await tester.pumpAndSettle();
    expect(find.text('Ubah Kantong'), findsOneWidget);
    expect(find.text('Tarik semua dana dari kantong ini dulu untuk mengarsipkannya.'), findsOneWidget);
    await tester.ensureVisible(find.text('Arsipkan Kantong'));
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Arsipkan Kantong')).onPressed, isNull);
  });

  testWidgets('edit sheet: archiving an empty pocket asks first', (tester) async {
    final kosong = Pocket.fromJson(pocketJson(5, 'Dana Kosong', kind: 'pocket'));
    await pump(tester, () => pocketsData(pockets: [kosong], allocated: '0.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dana Kosong'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Ubah'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Arsipkan Kantong'));
    expect(find.text('Arsipkan Dana Kosong?'), findsOneWidget);
    expect(repo.calls, isEmpty);
    await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Arsipkan')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(repo.calls, ['status 5 archived']);
    await drainToast(tester);
  });
}
