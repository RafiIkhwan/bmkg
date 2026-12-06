import 'dart:async';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/calendar.dart';
import 'package:bmkg/core/money.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/recurring/recurring_repository.dart';
import 'package:bmkg/features/recurring/recurring_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

class FakeRecurringRepo extends RecurringRepository {
  FakeRecurringRepo(this.rules) : super(Dio());
  FutureOr<List<RecurringRule>> Function() rules;
  final calls = <String>[];
  final drafts = <Map<String, dynamic>>[];
  Object? failWith;

  @override
  Future<List<RecurringRule>> fetch() async => rules();

  Future<void> _record(String call, [RecurringDraft? d]) async {
    if (failWith != null) throw failWith!;
    calls.add(call);
    if (d != null) drafts.add(d.toJson());
  }

  @override
  Future<void> create(RecurringDraft d) => _record('create', d);

  @override
  Future<void> update(int id, RecurringDraft d) => _record('update $id', d);

  @override
  Future<void> setActive(int id, bool active) => _record('${active ? 'resume' : 'pause'} $id');

  @override
  Future<void> delete(int id) => _record('delete $id');
}

Map<String, dynamic> ruleJson(
  int id,
  String note,
  String amount, {
  String type = 'expense',
  int accountId = 1,
  int categoryId = 13,
  String frequency = 'monthly',
  int anchorDay = 1,
  String mode = 'inbox',
  String next = '2027-01-01',
  bool active = true,
}) => {
  'id': id,
  'type': type,
  'amount': amount,
  'accountId': accountId,
  'categoryId': categoryId,
  'note': note,
  'frequency': frequency,
  'anchorDay': anchorDay,
  'executionMode': mode,
  'nextRunDate': next,
  'isActive': active,
};

final categories = [...testCategories, category(13, 'Kos/Tagihan', 'expense', icon: 'kos'), category(14, 'Hiburan', 'expense', icon: 'hiburan')];

/// Figma SCR-09 · Default.
final figmaRules = [
  RecurringRule.fromJson(ruleJson(1, 'Uang Kos', '1200000.00')),
  RecurringRule.fromJson(ruleJson(2, 'Uang Saku', '1500000.00', type: 'income', categoryId: 20, anchorDay: 25, mode: 'auto', next: '2026-12-25')),
  RecurringRule.fromJson(ruleJson(3, 'Langganan Musik', '55000.00', accountId: 2, categoryId: 14, anchorDay: 15, next: '2026-12-15', active: false)),
  RecurringRule.fromJson(ruleJson(4, 'Galon', '20000.00', frequency: 'weekly', anchorDay: 4, next: '2027-01-04')), // a Monday
];

/// Tanggal jatuh tempo di baris: tanpa tahun bila tahun berjalan.
String next(int y, int m, int d) => y == jakartaToday().year ? '$d ${monthsShort[m - 1]}' : '$d ${monthsShort[m - 1]} $y';

void main() {
  late FakeRecurringRepo repo;

  Future<void> pump(WidgetTester tester, FutureOr<List<RecurringRule>> Function() rules, {bool hidden = false}) async {
    repo = FakeRecurringRepo(rules);
    tester.view.physicalSize = const Size(1080, 4800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          authControllerProvider.overrideWith(FakeAuth.new),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => categories),
          recurringRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(home: RecurringScreen()),
      ),
    );
  }

  testWidgets('default: info banner, mode badges, next due date and Dijeda as in Figma', (tester) async {
    await pump(tester, () => figmaRules);
    await tester.pumpAndSettle();
    expect(find.text('Inbox vs Otomatis'), findsNothing); // dipindah ke sheet `?`; daftar tetap bersih
    expect(find.text('Tiap tgl 1 · BCA'), findsOneWidget);
    expect(find.text('-Rp 1.200.000'), findsOneWidget);
    expect(find.text('Masuk Inbox Review'), findsNWidgets(2));
    expect(find.text(next(2027, 1, 1)), findsOneWidget);

    expect(find.text('Tiap tgl 25 · BCA'), findsOneWidget);
    expect(find.text('+Rp 1.500.000'), findsOneWidget);
    expect(find.text('Catat Otomatis'), findsOneWidget);
    expect(find.text(next(2026, 12, 25)), findsOneWidget);

    expect(find.text('Tiap tgl 15 · GoPay'), findsOneWidget);
    expect(find.text('Dijeda'), findsOneWidget);

    expect(find.text('Tiap Senin · BCA'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Tambah Jadwal'), findsNothing); // CTA primer hanya di Empty State
    expect(find.bySemanticsLabel('Tambah jadwal'), findsOneWidget); // ikon + di TopBar
  });

  testWidgets('the ? icon explains Inbox vs Otomatis in a sheet', (tester) async {
    await pump(tester, () => figmaRules);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Penjelasan jadwal rutin'));
    await tester.pumpAndSettle();
    expect(find.text('Inbox vs Otomatis'), findsOneWidget);
    expect(find.text('Kamu cek & setujui dulu sebelum saldo berubah'), findsOneWidget);
    await tester.tap(find.text('Mengerti'));
    await tester.pumpAndSettle();
    expect(find.text('Inbox vs Otomatis'), findsNothing);
  });

  testWidgets('Hide Balance masks schedule amounts', (tester) async {
    await pump(tester, () => figmaRules, hidden: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp'), findsNothing);
    expect(find.text(maskedAmount), findsNWidgets(4));
  });

  testWidgets('empty: explains the benefit with examples; an example prefills the form', (tester) async {
    await pump(tester, () => []);
    await tester.pumpAndSettle();
    expect(find.text('Belum ada jadwal rutin'), findsOneWidget);
    expect(find.text('Contoh yang sering dipakai:'), findsOneWidget);
    await tester.tap(find.text('Uang Kos'));
    await tester.pumpAndSettle();

    expect(find.text('Jadwal baru'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Uang Kos'), findsOneWidget);
    expect(find.text('Kos/Tagihan'), findsOneWidget); // category picked from the example
    expect(find.text('${formatDate(jakartaToday())} · berulang tiap tgl ${jakartaToday().day}'), findsOneWidget);

    final save = find.widgetWithText(FilledButton, 'Simpan Jadwal');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Masukkan nominal lebih dari 0.'), findsOneWidget);
    expect(repo.calls, isEmpty);

    await tester.enterText(find.byType(TextFormField).at(1), '1200000');
    await tester.ensureVisible(find.text('Catat Otomatis'));
    await tester.tap(find.text('Catat Otomatis'));
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.calls, ['create']);
    expect(repo.drafts.single, {
      'type': 'expense',
      'amount': '1200000',
      'accountId': 1,
      'categoryId': 13,
      'note': 'Uang Kos',
      'frequency': 'monthly',
      'executionMode': 'auto',
      'startDate': ymd(jakartaToday()),
    });
    expect(find.text('Jadwal baru'), findsNothing);
  });

  testWidgets('form validates name and category; switching to Masuk lists income categories', (tester) async {
    await pump(tester, () => figmaRules);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Tambah jadwal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Masuk'));
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Simpan Jadwal');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Nama jadwal wajib diisi.'), findsOneWidget);
    expect(find.text('Pilih kategori.'), findsOneWidget);
    expect(repo.calls, isEmpty);

    await tester.ensureVisible(find.text('Bulanan').last);
    await tester.tap(find.text('Mingguan').last);
    await tester.pump();
    final weekday = weekdaysLong[jakartaToday().weekday - 1];
    expect(find.text('${formatDate(jakartaToday())} · berulang tiap $weekday'), findsOneWidget);
  });

  testWidgets('save error keeps the input and offers Coba Lagi', (tester) async {
    await pump(tester, () => []);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uang Saku'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '1500000');
    repo.failWith = const ApiException('Server tidak terjangkau. Periksa koneksi lalu coba lagi.');
    final save = find.widgetWithText(FilledButton, 'Simpan Jadwal');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Gagal menyimpan jadwal'), findsOneWidget);
    expect(find.text('Isian kamu masih tersimpan di form. Periksa koneksi, lalu coba lagi.'), findsOneWidget);
    expect(find.text('1.500.000'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Uang Saku'), findsOneWidget);

    repo.failWith = null;
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['create']);
    expect(repo.drafts.single['type'], 'income');
    expect(repo.drafts.single['categoryId'], 20);
  });

  testWidgets('actions: pause an active schedule, resume a paused one, delete after confirmation', (tester) async {
    await pump(tester, () => figmaRules);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Uang Kos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jeda jadwal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // toast is on screen until it auto-dismisses
    expect(repo.calls, ['pause 1']);
    expect(find.text('Uang Kos dijeda. Tidak ada transaksi baru sampai dilanjutkan.'), findsOneWidget);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Langganan Musik'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lanjutkan jadwal'));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'resume 3');

    await tester.tap(find.text('Uang Saku'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hapus jadwal'));
    await tester.pumpAndSettle();
    expect(find.text('Hapus jadwal Uang Saku?'), findsOneWidget);
    expect(find.text('Tidak ada transaksi baru yang dibuat dari jadwal ini. Riwayat transaksi sebelumnya tetap utuh.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'delete 2');
  });

  testWidgets('edit keeps the stored amount and next due date unless changed', (tester) async {
    await pump(tester, () => figmaRules);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uang Kos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ubah jadwal'));
    await tester.pumpAndSettle();
    expect(find.text('Ubah jadwal'), findsOneWidget);
    expect(find.text('1 Jan 2027 · berulang tiap tgl 1'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Kos Bulanan');
    final save = find.widgetWithText(FilledButton, 'Simpan Jadwal');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.calls, ['update 1']);
    expect(repo.drafts.single['amount'], '1200000.00');
    expect(repo.drafts.single['note'], 'Kos Bulanan');
    expect(repo.drafts.single.containsKey('startDate'), isFalse);
  });

  testWidgets('loading shows a skeleton', (tester) async {
    await pump(tester, () => Completer<List<RecurringRule>>().future);
    await tester.pump();
    expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
  });

  testWidgets('error shows Jadwal rutin belum bisa dimuat and Coba Lagi', (tester) async {
    await pump(tester, () => throw const ApiException('Periksa koneksimu, lalu coba lagi.'));
    await tester.pumpAndSettle();
    expect(find.text('Jadwal rutin belum bisa dimuat'), findsOneWidget);
    repo.rules = () => figmaRules;
    await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
    await tester.pumpAndSettle();
    expect(find.text('Uang Kos'), findsOneWidget);
  });
}
