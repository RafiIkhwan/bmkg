import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bmkg/core/api.dart';
import 'package:bmkg/core/calendar.dart';
import 'package:bmkg/core/privacy.dart';
import 'package:bmkg/design_system/charts.dart';
import 'package:bmkg/design_system/controls.dart';
import 'package:bmkg/design_system/sheets.dart';
import 'package:bmkg/features/accounts/accounts_repository.dart';
import 'package:bmkg/features/auth/auth_controller.dart';
import 'package:bmkg/features/reports/reports_repository.dart';
import 'package:bmkg/features/reports/reports_screen.dart';
import 'package:bmkg/features/transactions/transactions_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'fixtures.dart';

class FakeReportsRepo extends ReportsRepository {
  FakeReportsRepo(this.respond) : super(Dio());
  FutureOr<CashflowReport> Function(ReportRange range) respond;
  final ranges = <ReportRange>[];

  @override
  Future<CashflowReport> fetchCashflow(ReportRange range) async {
    ranges.add(range);
    return respond(range);
  }

  final trendRanges = <ReportRange>[];
  FutureOr<TrendReport> Function(ReportRange range)? trendRespond;
  Object? trendError;

  @override
  Future<TrendReport> fetchTrend(ReportRange range) async {
    trendRanges.add(range);
    if (trendError != null) throw trendError!;
    if (trendRespond != null) return trendRespond!(range);
    return TrendReport.fromJson(trendJson(range), requested: range);
  }

  Object? exportError;
  HistoryFilter? exportedFilter;
  Completer<void>? exportHold;

  @override
  Future<Uint8List> exportCsv(ReportRange range, {HistoryFilter filter = const HistoryFilter()}) async {
    exportedFilter = filter;
    await exportHold?.future;
    if (exportError != null) throw exportError!;
    return Uint8List.fromList([1, 2, 3]);
  }
}

class FakeTxRepo extends TransactionsRepository {
  FakeTxRepo(this.pages) : super(Dio());
  final List<TxnPage> pages;
  final queries = <(TxnQuery, String?)>[];
  final deleted = <int>[];

  /// Searching for this returns nothing.
  static const noMatch = 'zzz';

  @override
  Future<TxnPage> fetchPage(TxnQuery query, {String? cursor, int limit = 20}) async {
    queries.add((query, cursor));
    if (query.q == noMatch) return const TxnPage([], null);
    return cursor == null ? pages.first : pages[1];
  }

  @override
  Future<void> delete(int id) async => deleted.add(id);
}

Map<String, dynamic> trendJson(ReportRange range) {
  final buckets = switch (range.period) {
    ReportPeriod.week => 7,
    ReportPeriod.month => 5,
    ReportPeriod.threeMonths => 3,
    ReportPeriod.year => 12,
    ReportPeriod.custom => 4,
  };
  final d = range.dates();
  return {
    'period': {'from': ymd(d.from), 'to': ymd(d.to)},
    'granularity': 'month',
    'total': '6450000.00',
    'topCategories': [
      {'categoryId': 10, 'name': 'Makan & Minum', 'icon': 'makan', 'amount': '2460000.00'},
      {'categoryId': -1, 'name': 'Lainnya', 'icon': 'lainnya', 'amount': '645000.00'},
    ],
    'buckets': [
      for (var i = 0; i < buckets; i++)
        {
          'key': 'b$i',
          'label': 'B${i + 1}',
          'rangeLabel': 'Rentang ${i + 1}',
          'total': '${(i + 1) * 100000}.00',
          'segments': [
            {'categoryId': 10, 'name': 'Makan & Minum', 'icon': 'makan', 'amount': '${(i + 1) * 60000}.00'},
            {'categoryId': -1, 'name': 'Lainnya', 'icon': 'lainnya', 'amount': '${(i + 1) * 40000}.00'},
          ],
        },
    ],
  };
}

/// Figma SCR-07 · Default: Rp 9.000.000 in, Rp 6.450.000 out, five categories.
final figmaReport = cashflowJson(
  income: '9000000.00',
  expense: '6450000.00',
  monthlySurplus: '850000.00',
  surplusSource: 'history',
  categories: [
    {'categoryId': 10, 'name': 'Makan & Minum', 'icon': 'makan', 'amount': '2460000.00'},
    {'categoryId': 13, 'name': 'Kos & Tagihan', 'icon': 'kos', 'amount': '1800000.00'},
    {'categoryId': 14, 'name': 'Transportasi', 'icon': 'transportasi', 'amount': '900000.00'},
    {'categoryId': 11, 'name': 'Belanja', 'icon': 'belanja', 'amount': '645000.00'},
    {'categoryId': 12, 'name': 'Biaya Admin', 'icon': 'admin', 'amount': '645000.00'},
  ],
);

void main() {
  late FakeReportsRepo reports;
  late List<ShareParams> shared;
  late List<bool> sharedFileExisted;
  late Directory exportDir;
  late FakeTxRepo txs;
  late int added;
  final now = DateTime.now();
  final hmNow = '${now.hour.toString().padLeft(2, '0')}.${now.minute.toString().padLeft(2, '0')}';
  final page = [
    txn(1, 'expense', '28000.00', 2, categoryId: 10, note: 'Kopi Kenangan', at: now),
    txn(2, 'income', '1500000.00', 1, categoryId: 20, note: 'Uang Saku Desember', at: now.subtract(const Duration(days: 1))),
  ];

  Future<void> pump(WidgetTester tester, {FutureOr<CashflowReport> Function(ReportRange)? report, List<TxnPage>? pages, bool hidden = false}) async {
    reports = FakeReportsRepo(report ?? (_) => CashflowReport.fromJson(figmaReport));
    shared = [];
    sharedFileExisted = [];
    exportDir = Directory.systemTemp.createTempSync('bmkg-export-test');
    addTearDown(() {
      if (exportDir.existsSync()) exportDir.deleteSync(recursive: true);
    });
    txs = FakeTxRepo(pages ?? [TxnPage(page, null)]);
    added = 0;
    tester.view.physicalSize = const Size(1080, 4200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyPrefsProvider.overrideWithValue(PrivacyPrefs(hideBalance: hidden)),
          authControllerProvider.overrideWith(FakeAuth.new),
          accountsProvider.overrideWith((ref) => AccountsData(testAccounts, '3450000.00')),
          categoriesProvider.overrideWith((ref) => testCategories),
          reportsRepositoryProvider.overrideWithValue(reports),
          exportTempDirProvider.overrideWithValue(() async => exportDir),
          exportShareProvider.overrideWithValue((params) async {
            shared.add(params);
            sharedFileExisted.add(params.files != null && params.files!.isNotEmpty && File(params.files!.first.path).existsSync());
          }),
          transactionsRepositoryProvider.overrideWithValue(txs),
        ],
        child: MaterialApp(home: ReportsScreen(onAddTransaction: () => added++)),
      ),
    );
  }

  Future<void> openHistory(WidgetTester tester) async {
    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
  }

  Future<void> drainToast(WidgetTester tester) => tester.pump(const Duration(seconds: 6));

  Future<void> waitForSharedExport() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (shared.isEmpty || File(shared.single.files!.single.path).existsSync()) {
      if (DateTime.now().isAfter(deadline)) fail('Export did not finish sharing and deleting its temporary file.');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }


  for (final hidden in [false, true]) {
    testWidgets('legacy report load error masks amount when hidden=$hidden', (tester) async {
      await pump(tester, hidden: hidden, report: (_) => throw const ApiException('Saldo Rp 123.456 tidak cukup', status: 409));
      await tester.pumpAndSettle();
      expect(find.textContaining('Rp 123.456'), hidden ? findsNothing : findsOneWidget);
      expect(find.textContaining('Saldo $maskedAmount tidak cukup'), hidden ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('export CSV: full-width button setelah pengeluaran per kategori, loading state, filter diteruskan', (tester) async {
    await pump(tester);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(ReportsScreen)));
    container.read(historyFilterProvider.notifier).apply(type: TxType.expense, categoryId: 10, accountId: 2);
    await tester.pumpAndSettle();
    reports.exportHold = Completer<void>();
    reports.exportError = const ApiException(
      'Hasil export melebihi 10.000 baris. Persempit rentang tanggal.',
      status: 400,
      code: 'EXPORT_TOO_LARGE',
      title: 'Export terlalu besar',
    );
    final exportBtn = find.widgetWithText(FilledButton, 'Unduh Laporan CSV');
    await tester.ensureVisible(exportBtn);
    await tester.pumpAndSettle();
    expect(exportBtn, findsOneWidget);
    await tester.tap(exportBtn);
    await tester.pump();
    expect(find.text('Menyiapkan Laporan CSV…'), findsOneWidget);
    expect(find.bySemanticsLabel('Unduh Laporan CSV, sedang memproses'), findsOneWidget);
    // Double-tap while loading does not trigger a second export.
    await tester.tap(find.bySemanticsLabel('Unduh Laporan CSV, sedang memproses'), warnIfMissed: false);
    expect(reports.exportedFilter, const HistoryFilter(type: TxType.expense, categoryId: 10, accountId: 2));
    reports.exportHold!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('melebihi 10.000 baris'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Unduh Laporan CSV'), findsOneWidget);
    expect(shared, isEmpty);
    await drainToast(tester);
  });

  testWidgets('export sukses: file temp fisik dibagikan lalu dihapus, filter aktif dari Ringkasan', (tester) async {
    await pump(tester);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(ReportsScreen)));
    container.read(historyFilterProvider.notifier).apply(type: TxType.income, accountId: 1);
    await tester.pumpAndSettle();
    final exportBtn = find.widgetWithText(FilledButton, 'Unduh Laporan CSV');
    await tester.ensureVisible(exportBtn);
    await tester.pumpAndSettle();
    // Real file IO does not run in testWidgets' fake-async zone: tap inside runAsync.
    await tester.runAsync(() async {
      await tester.tap(exportBtn);
      await waitForSharedExport();
    });
    await tester.pump();
    expect(reports.exportedFilter, const HistoryFilter(type: TxType.income, accountId: 1));
    expect(shared, hasLength(1));
    final file = shared.single.files!.single;
    expect(file.mimeType, 'text/csv');
    expect(file.path, contains('bmkg-laporan-'));
    expect(file.path, endsWith('.csv'));
    expect(sharedFileExisted.single, isTrue); // physical file exists during share
    expect(File(file.path).existsSync(), isFalse); // deleted afterwards
  });

  group('Ringkasan', () {
    testWidgets('default: simplified cashflow card, donut with total in the middle, two-line category breakdown', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      final month = jakartaToday();
      expect(find.text('Surplus Bersih · ${monthsLong[month.month - 1]} ${month.year}'), findsOneWidget);
      expect(find.text('+Rp 2.550.000'), findsOneWidget);
      expect(find.text('Rp 9.000.000'), findsOneWidget);
      expect(find.text('Rp 6.450.000'), findsNWidgets(2)); // cashflow card + donut center total
      expect(find.text('Tanpa transfer antar dompet'), findsNothing);
      expect(find.textContaining('dipakai untuk estimasi Goal'), findsNothing);

      expect(find.text('Pengeluaran per kategori'), findsOneWidget);
      expect(find.byType(BmkgDonutChart), findsOneWidget);
      expect(tester.getSize(find.byType(BmkgDonutChart)).width, 212 + 28); // 212dp + tooltip margin
      expect(find.text('Pengeluaran'), findsNWidgets(2)); // cashflow card label + donut center label
      // Two lines per category: full name, then amount + percentage badge.
      expect(find.text('Makan & Minum'), findsOneWidget);
      expect(find.text('Rp 2.460.000'), findsOneWidget);
      expect(find.text('38%'), findsOneWidget);
      expect(find.text('28%'), findsOneWidget);
      expect(find.text('14%'), findsOneWidget);
      expect(find.text('10%'), findsNWidgets(2));
      expect(find.text('Biaya Admin'), findsOneWidget); // transfer fee stays in its own category
      // History is not loaded until its sub-tab is opened.
      expect(txs.queries, isEmpty);
    });

    testWidgets('tapping a donut slice dims the others and shows the category in the middle', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      final donut = find.byType(BmkgDonutChart);
      final rect = tester.getRect(donut);
      // First slice (Makan & Minum, 38%) starts at 12 o'clock clockwise: 2 o'clock falls inside it.
      await tester.tapAt(Offset(rect.center.dx + 60, rect.top + 14 + 13));
      await tester.pumpAndSettle();
      expect(tester.widget<BmkgDonutChart>(donut).selectedIndex, 0);
      expect(find.text('Lihat transaksi →'), findsOneWidget);
      // Tapping outside the ring resets.
      await tester.tapAt(rect.topLeft + const Offset(4, 4)); // outside the ring
      await tester.pumpAndSettle();
      expect(tester.widget<BmkgDonutChart>(donut).selectedIndex, isNull);
    });

    testWidgets('Lihat transaksi jumps to Riwayat filtered by that category', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byType(BmkgDonutChart));
      await tester.tapAt(Offset(rect.center.dx + 60, rect.top + 14 + 13));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lihat transaksi →'));
      await tester.pumpAndSettle();
      expect(txs.queries.last.$1.categoryId, 10);
      expect(txs.queries.last.$1.type, TxType.expense);
      expect(find.text('Kopi Kenangan'), findsOneWidget);
    });

    testWidgets('toggle bar tren: satu request trend periode terpilih, stacked + legenda Lainnya', (tester) async {
      await pump(tester, report: (r) => CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      expect(reports.trendRanges, isEmpty); // lazy: not requested before toggling
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgStackedBarTrend), findsOneWidget);
      expect(find.byType(BmkgDonutChart), findsNothing);
      expect(reports.trendRanges, [const ReportRange(ReportPeriod.month)]); // single request
      expect(find.text('Lainnya'), findsOneWidget); // legend
      final trend = find.byType(BmkgStackedBarTrend);
      final first = tester.widget<BmkgStackedBarTrend>(trend).bars.first;
      final tooltip = find.text('${first.rangeLabel} · ${first.totalText}');
      expect(tester.widget<BmkgStackedBarTrend>(trend).activeIndex, isNull);
      expect(tooltip, findsNothing);
      final bar = find.descendant(of: trend, matching: find.text(first.label)).first;
      await tester.ensureVisible(bar);
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(tooltip, findsOneWidget);
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(tooltip, findsNothing);
      await tester.ensureVisible(find.bySemanticsLabel('Tampilan donut'));
      await tester.tap(find.bySemanticsLabel('Tampilan donut'));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgDonutChart), findsOneWidget);
    });

    testWidgets('chip Tahun ini memilih periode year, label tahun ini, tren 12 bucket', (tester) async {
      await pump(tester, report: (r) => CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Tahun ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tahun ini'));
      await tester.pumpAndSettle();
      expect(find.textContaining('· tahun ini'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(reports.trendRanges.last, const ReportRange(ReportPeriod.year));
      final chart = tester.widget<BmkgStackedBarTrend>(find.byType(BmkgStackedBarTrend));
      expect(chart.bars, hasLength(12));
      expect(tester.takeException(), isNull);
    });

    testWidgets('B2 sweep: Bar Tren bertahan melewati skeleton saat ganti periode', (tester) async {
      final hold = Completer<CashflowReport>();
      await pump(tester, report: (r) => r.period == ReportPeriod.year ? hold.future : CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgStackedBarTrend), findsOneWidget);
      await tester.ensureVisible(find.text('Tahun ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tahun ini'));
      await tester.pump();
      expect(find.bySemanticsLabel('Memuat'), findsOneWidget, reason: 'skeleton periode baru');
      hold.complete(CashflowReport.fromJson(figmaReport, requested: const ReportRange(ReportPeriod.year)));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgStackedBarTrend), findsOneWidget, reason: 'tetap Bar Tren, bukan kembali ke Donut');
      expect(find.byType(BmkgDonutChart), findsNothing);
      expect(tester.widget<BmkgStackedBarTrend>(find.byType(BmkgStackedBarTrend)).bars, hasLength(12));
    });

    testWidgets('B2 sweep: error tren sesudah data tampil mengganti grafik lama dengan callout, retry pulih', (tester) async {
      await pump(tester, report: (r) => CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgStackedBarTrend), findsOneWidget);
      reports.trendError = const ApiException('Server sibuk.');
      final container = ProviderScope.containerOf(tester.element(find.byType(ReportsScreen)));
      container.invalidate(trendProvider);
      await tester.pumpAndSettle();
      expect(find.text('Gagal memuat tren'), findsOneWidget);
      expect(find.byType(BmkgStackedBarTrend), findsNothing, reason: 'grafik lama tidak dipertahankan');
      reports.trendError = null;
      await tester.tap(find.text('Coba Lagi'));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgStackedBarTrend), findsOneWidget);
    });

    testWidgets('B2 sweep: respons tren periode lama yang terlambat tidak dirender', (tester) async {
      final hold = Completer<TrendReport>();
      await pump(tester, report: (r) => CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      reports.trendRespond = (r) => r.period == ReportPeriod.year ? hold.future : TrendReport.fromJson(trendJson(r), requested: r);
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(tester.widget<BmkgStackedBarTrend>(find.byType(BmkgStackedBarTrend)).bars, hasLength(5));
      await tester.ensureVisible(find.text('Tahun ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tahun ini'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(BmkgStackedBarTrend), findsNothing, reason: 'tren bulan lama tidak tampil di bawah label tahun');
      hold.complete(TrendReport.fromJson(trendJson(const ReportRange(ReportPeriod.year)), requested: const ReportRange(ReportPeriod.year)));
      await tester.pumpAndSettle();
      expect(tester.widget<BmkgStackedBarTrend>(find.byType(BmkgStackedBarTrend)).bars, hasLength(12));
    });

    testWidgets('B5 sweep: legenda kategori sangat panjang tidak overflow', (tester) async {
      await pump(tester, report: (r) => CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      reports.trendRespond = (r) {
        final j = trendJson(r);
        (j['topCategories'] as List)[0] = {
          'categoryId': 10,
          'name': 'Kategori dengan nama yang sangat panjang sekali sampai melebihi lebar kartu laporan',
          'icon': 'makan',
          'amount': '2460000.00',
        };
        return TrendReport.fromJson(j, requested: r);
      };
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final legend = tester.widget<Text>(find.textContaining('Kategori dengan nama yang sangat panjang'));
      expect(legend.overflow, TextOverflow.ellipsis);
    });

    testWidgets('error tren menampilkan callout dan Coba Lagi memuat ulang', (tester) async {
      await pump(tester, report: (r) => CashflowReport.fromJson(figmaReport, requested: r));
      await tester.pumpAndSettle();
      reports.trendError = const ApiException('Server sibuk.');
      await tester.tap(find.bySemanticsLabel('Tampilan bar tren'));
      await tester.pumpAndSettle();
      expect(find.text('Gagal memuat tren'), findsOneWidget);
      reports.trendError = null;
      await tester.tap(find.text('Coba Lagi'));
      await tester.pumpAndSettle();
      expect(find.byType(BmkgStackedBarTrend), findsOneWidget);
    });

    testWidgets('a deficit is shown as Defisit Bersih in coral', (tester) async {
      await pump(
        tester,
        report: (_) => CashflowReport.fromJson(cashflowJson(income: '100000.00', expense: '250000.00')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Defisit Bersih ·'), findsOneWidget);
      expect(find.text('-Rp 150.000'), findsOneWidget);
    });

    testWidgets('Hide Balance masks every amount, including the middle of the donut, but keeps percentages', (tester) async {
      await pump(tester, hidden: true);
      await tester.pumpAndSettle();
      expect(find.textContaining('Rp'), findsNothing);
      expect(find.text('38%'), findsOneWidget);
      expect(find.text(maskedAmount), findsWidgets);
    });

    testWidgets('more than 5 categories paginates into slides and selecting one moves it to the top of slide 1', (tester) async {
      final seven = cashflowJson(
        income: '9000000.00',
        expense: '7000000.00',
        categories: [
          {'categoryId': 10, 'name': 'Makan & Minum', 'icon': 'makan', 'amount': '2500000.00'},
          {'categoryId': 13, 'name': 'Kos & Tagihan', 'icon': 'kos', 'amount': '1800000.00'},
          {'categoryId': 14, 'name': 'Transportasi', 'icon': 'transportasi', 'amount': '1200000.00'},
          {'categoryId': 11, 'name': 'Belanja', 'icon': 'belanja', 'amount': '700000.00'},
          {'categoryId': 15, 'name': 'Hiburan', 'icon': 'hiburan', 'amount': '400000.00'},
          {'categoryId': 16, 'name': 'Pendidikan', 'icon': 'pendidikan', 'amount': '250000.00'},
          {'categoryId': 12, 'name': 'Biaya Admin', 'icon': 'admin', 'amount': '150000.00'},
        ],
      );
      await pump(tester, report: (_) => CashflowReport.fromJson(seven));
      await tester.pumpAndSettle();
      // Donut groups the top 4 + 1 combined "3 kategori lainnya" slice to keep the ring tidy.
      final donut = tester.widget<BmkgDonutChart>(find.byType(BmkgDonutChart));
      expect(donut.segments.length, 5);
      expect(donut.segments.last.label, '3 kategori lainnya');
      expect(find.text('Slide 1 dari 2 (7 kategori)'), findsOneWidget);
      await tester.ensureVisible(find.text('Hiburan'));
      await tester.pumpAndSettle();
      expect(find.text('Hiburan'), findsOneWidget);
      expect(find.text('Pendidikan'), findsNothing);

      // Swipe left opens slide 2.
      await tester.drag(find.text('Hiburan'), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('Slide 2 dari 2 (7 kategori)'), findsOneWidget);
      expect(find.text('Pendidikan'), findsOneWidget);
      expect(find.text('Biaya Admin'), findsOneWidget);

      // Tap a category on slide 2: jumps back to slide 1 and moves it to the top.
      await tester.ensureVisible(find.text('Pendidikan'));
      await tester.tap(find.text('Pendidikan'));
      await tester.pumpAndSettle();
      expect(find.text('Slide 1 dari 2 (7 kategori)'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Pendidikan').last).dy, lessThan(tester.getTopLeft(find.text('Makan & Minum')).dy));

      // Previous/next arrow buttons also switch slides smoothly.
      await tester.drag(find.byType(ListView).first, const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Slide kategori berikutnya'));
      await tester.pumpAndSettle();
      expect(find.text('Slide 2 dari 2 (7 kategori)'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Slide kategori sebelumnya'));
      await tester.pumpAndSettle();
      expect(find.text('Slide 1 dari 2 (7 kategori)'), findsOneWidget);
    });

    testWidgets('empty period: zeros, a placeholder and Catat Transaksi', (tester) async {
      await pump(tester, report: (_) => CashflowReport.fromJson(cashflowJson()), pages: [const TxnPage([], null)]);
      await tester.pumpAndSettle();
      expect(find.text('Rp 0'), findsNWidgets(3));
      expect(find.text('Belum ada transaksi pada periode ini'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Catat Transaksi'));
      expect(added, 1);
    });

    testWidgets('loading shows a skeleton', (tester) async {
      await pump(tester, report: (_) => Completer<CashflowReport>().future);
      await tester.pump();
      expect(find.bySemanticsLabel('Memuat'), findsOneWidget);
    });

    testWidgets('error shows Laporan belum bisa dimuat and Coba Lagi refetches', (tester) async {
      await pump(tester, report: (_) => throw const ApiException('Periksa koneksimu, lalu coba lagi.'));
      await tester.pumpAndSettle();
      expect(find.text('Laporan belum bisa dimuat'), findsOneWidget);
      final before = reports.ranges.length;
      reports.respond = (_) => CashflowReport.fromJson(figmaReport);
      await tester.tap(find.widgetWithText(FilledButton, 'Coba Lagi'));
      await tester.pumpAndSettle();
      expect(reports.ranges.length, greaterThan(before));
      expect(find.text('+Rp 2.550.000'), findsOneWidget);
    });
  });

  group('periode', () {
    testWidgets('three pills fit and no calendar chip exists until a custom range is chosen', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      for (final p in ['Minggu ini', 'Bulan ini', '3 Bulan']) {
        expect(find.text(p), findsOneWidget);
      }
      expect(find.text('Kustom'), findsNothing);
    });

    testWidgets('3 Bulan reloads; the calendar icon in the AppBar opens a custom range shown as a pill with ×', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('3 Bulan')); // the pills scroll sideways; the test font is wider than the real one
      await tester.tap(find.text('3 Bulan'));
      await tester.pumpAndSettle();
      expect(reports.ranges.last.period, ReportPeriod.threeMonths);
      expect(find.text('Surplus Bersih · 3 bulan terakhir'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Pilih rentang tanggal'));
      await tester.pumpAndSettle();
      expect(find.text('Pilih rentang tanggal'), findsWidgets);
      await tester.tap(find.text('Terapkan'));
      await tester.pumpAndSettle();
      final custom = reports.ranges.last;
      expect(custom.period, ReportPeriod.custom);
      expect(custom.from!.isAfter(custom.to!), isFalse); // the picker never returns end < start
      expect(find.byType(BmkgPillChip), findsNWidgets(5));

      await tester.ensureVisible(find.bySemanticsLabel(RegExp('^Hapus .*')).last);
      await tester.tap(find.bySemanticsLabel(RegExp('^Hapus .*')).last);
      await tester.pumpAndSettle();
      expect(reports.ranges.last.period, ReportPeriod.month);
      expect(find.byType(BmkgPillChip), findsNWidgets(4));
    });
  });

  group('sweep B2 celah widget', () {
    testWidgets('kustom 367 hari: toast persis dan periode tidak berubah', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      final before = reports.ranges.length;
      await tester.tap(find.bySemanticsLabel('Pilih rentang tanggal'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.first, '01/01/2025');
      await tester.enterText(fields.last, '01/02/2026'); // 367 days inclusive
      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Rentang kustom maksimal 366 hari. Persempit rentang lalu coba lagi.'), findsOneWidget);
      expect(reports.ranges.length, before, reason: 'periode tidak berubah');
      await drainToast(tester);
    });

    testWidgets('double-tap Export hanya satu panggilan share', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      final exportBtn = find.widgetWithText(FilledButton, 'Unduh Laporan CSV');
      await tester.ensureVisible(exportBtn);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        reports.exportHold = Completer<void>();
        await tester.tap(exportBtn);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.tap(exportBtn, warnIfMissed: false);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        reports.exportHold!.complete();
        await waitForSharedExport();
      });
      await tester.pump();
      expect(shared, hasLength(1));
    });
  });

  group('Riwayat', () {
    testWidgets('grouped by date, one-line rows, limited to the selected period', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      await openHistory(tester);
      expect(find.text('Hari ini'), findsOneWidget);
      expect(find.text('Kemarin'), findsOneWidget);
      expect(find.text('Kopi Kenangan'), findsOneWidget);
      expect(find.text('Makan & Minum · GoPay · $hmNow'), findsOneWidget);
      expect(find.text('-Rp 28.000'), findsOneWidget);
      expect(find.text('Uang Saku Desember'), findsOneWidget);
      expect(find.text('+Rp 1.500.000'), findsOneWidget);
      final dates = periodDates(ReportPeriod.month, jakartaToday());
      expect(txs.queries.single.$1.toQuery(), {'from': ymd(dates.from), 'to': ymd(dates.to)});
    });

    testWidgets('filter chips set the type, search is debounced, Filter applies the category', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      await openHistory(tester);
      for (final chip in ['Semua', 'Keluar', 'Masuk', 'Transfer', 'Filter']) {
        expect(find.widgetWithText(BmkgPillChip, chip), findsOneWidget);
      }
      await tester.tap(find.widgetWithText(BmkgPillChip, 'Keluar'));
      await tester.pumpAndSettle();
      expect(txs.queries.last.$1.type, TxType.expense);

      await tester.enterText(find.widgetWithText(TextField, 'Cari catatan atau merchant'), 'kopi');
      await tester.pump(const Duration(milliseconds: 100));
      expect(txs.queries.where((q) => q.$1.q == 'kopi'), isEmpty); // still typing
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(txs.queries.last.$1.q, 'kopi');

      await tester.ensureVisible(find.widgetWithText(BmkgPillChip, 'Filter'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(BmkgPillChip, 'Filter'));
      await tester.pumpAndSettle();
      expect(find.text('Filter Riwayat'), findsOneWidget);
      await tester.tap(find.text('Semua kategori'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(BmkgSheetBody).last, matching: find.text('Belanja')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terapkan'));
      await tester.pumpAndSettle();
      expect(txs.queries.last.$1.categoryId, 11);
      expect(txs.queries.last.$1.type, TxType.expense);
      expect(txs.queries.last.$1.q, 'kopi');
      expect(find.text('Filter (1)'), findsOneWidget);
    });

    testWidgets('no match keeps the search and offers a reset', (tester) async {
      await pump(tester);
      await tester.pumpAndSettle();
      await openHistory(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Cari catatan atau merchant'), FakeTxRepo.noMatch);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Tidak ada transaksi yang cocok'), findsOneWidget);
      await tester.tap(find.text('Reset Pencarian & Filter'));
      await tester.pumpAndSettle();
      expect(txs.queries.last.$1.q, '');
      expect(find.text('Kopi Kenangan'), findsOneWidget);
    });

    testWidgets('pagination appends the next page with the cursor', (tester) async {
      final more = [txn(3, 'expense', '15000.00', 1, categoryId: 11, note: 'Nasi Padang', at: now.subtract(const Duration(days: 3)))];
      await pump(tester, pages: [TxnPage(page, '123_2'), TxnPage(more, null)]);
      await tester.pumpAndSettle();
      await openHistory(tester);
      expect(find.text('Nasi Padang'), findsNothing);
      await tester.ensureVisible(find.text('Muat lebih banyak'));
      await tester.tap(find.text('Muat lebih banyak'));
      await tester.pumpAndSettle();
      expect(txs.queries.last.$2, '123_2');
      expect(find.text('Nasi Padang'), findsOneWidget);
      expect(find.text('Muat lebih banyak'), findsNothing);
    });

    testWidgets('detail: full info, receipt placeholder, and Hapus after confirmation refreshes the list', (tester) async {
      final receipt = txn(
        5,
        'expense',
        '54300.00',
        1,
        categoryId: 11,
        merchant: 'Indomaret Kaliurang',
        source: 'ocr',
        hasReceipt: true,
        at: DateTime(2026, 12, 1, 19, 42),
      );
      await pump(
        tester,
        pages: [
          TxnPage([receipt], null),
        ],
      );
      await tester.pumpAndSettle();
      await openHistory(tester);
      await tester.tap(find.text('Indomaret Kaliurang'));
      await tester.pumpAndSettle();

      expect(find.text('Detail Transaksi'), findsOneWidget);
      expect(find.text('-Rp 54.300'), findsOneWidget);
      expect(find.text('Belanja'), findsOneWidget);
      expect(find.text('BCA'), findsOneWidget);
      expect(find.text('1 Des 2026, 19.42'), findsOneWidget);
      expect(find.text('Scan Nota'), findsOneWidget);
      expect(find.text('Foto Struk'), findsOneWidget);

      final fetchesBefore = txs.queries.length;
      await tester.tap(find.text('Hapus'));
      await tester.pumpAndSettle();
      expect(find.text('Hapus transaksi ini?'), findsOneWidget);
      expect(txs.deleted, isEmpty);
      await tester.tap(find.descendant(of: find.byType(BmkgConfirmSheetBody), matching: find.text('Hapus')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(txs.deleted, [5]);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Detail Transaksi'), findsNothing);
      expect(find.text('Transaksi dihapus.'), findsOneWidget);
      // The write bumps the ledger revision: report and history refetch.
      expect(txs.queries.length, greaterThan(fetchesBefore));
      await drainToast(tester);
    });

    testWidgets('detail of a transfer lists both wallets and the admin fee', (tester) async {
      final transfer = txn(6, 'transfer', '200000.00', 1, destinationAccountId: 2, adminFee: '2500.00', categoryId: 12, note: 'Top up');
      await pump(
        tester,
        pages: [
          TxnPage([transfer], null),
        ],
      );
      await tester.pumpAndSettle();
      await openHistory(tester);
      await tester.tap(find.text('BCA → GoPay'));
      await tester.pumpAndSettle();
      expect(find.text('Transfer Internal'), findsOneWidget);
      expect(find.text('Dari dompet'), findsOneWidget);
      expect(find.text('Ke dompet'), findsOneWidget);
      expect(find.text('Rp 2.500'), findsOneWidget);
      expect(find.text('Top up'), findsOneWidget);
      expect(find.text('Foto Struk'), findsNothing);
    });
  });
}
