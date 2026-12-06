import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
import '../../core/money.dart' show monthsShort;
import '../accounts/accounts_repository.dart' show watchSession;
import '../transactions/transactions_repository.dart';

class CategorySpend {
  CategorySpend.fromJson(Map<String, dynamic> j) : categoryId = j['categoryId'] as int?, name = j['name'] as String, icon = j['icon'] as String, amount = j['amount'] as String;
  final int? categoryId;
  final String name;
  final String icon;
  final String amount;
}

/// FR-009 report from the API. Transfers are excluded; their admin fees appear under Biaya Admin.
class CashflowReport {
  CashflowReport.fromJson(Map<String, dynamic> j, {this.requested})
    : from = parseYmd((j['period'] as Map)['from'] as String),
      to = parseYmd((j['period'] as Map)['to'] as String),
      income = j['income'] as String,
      expense = j['expense'] as String,
      netSurplus = j['netSurplus'] as String,
      monthlySurplus = j['monthlySurplus'] as String?,
      surplusSource = j['surplusSource'] as String?,
      categories = (j['categories'] as List).map((k) => CategorySpend.fromJson(k as Map<String, dynamic>)).toList();
  final DateTime from;
  final DateTime to;
  final String income;
  final String expense;
  final String netSurplus;

  /// Average used by Goal estimates ("history"), or the user's saving target ("target").
  final String? monthlySurplus;
  final String? surplusSource;

  /// Largest first.
  final List<CategorySpend> categories;

  /// The selection this report answers, so a stale report is never shown under a new period.
  final ReportRange? requested;
}

/// Selected period. [from]/[to] are only set for [ReportPeriod.custom].
class ReportRange {
  const ReportRange(this.period, {this.from, this.to});
  final ReportPeriod period;
  final DateTime? from;
  final DateTime? to;

  /// Inclusive dates on the Jakarta calendar (the API resolves the same ones).
  ({DateTime from, DateTime to}) dates([DateTime? now]) => period == ReportPeriod.custom ? (from: from!, to: to!) : periodDates(period, jakartaToday(now));

  @override
  bool operator ==(Object other) => other is ReportRange && other.period == period && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(period, from, to);
}

class ReportsRepository {
  ReportsRepository(this._dio);
  final Dio _dio;

  Future<CashflowReport> fetchCashflow(ReportRange range) async {
    try {
      final custom = range.period == ReportPeriod.custom;
      final res = await _dio.get<Map<String, dynamic>>('/reports/cashflow', queryParameters: {'period': range.period.api, if (custom) 'from': ymd(range.from!), if (custom) 'to': ymd(range.to!)});
      return CashflowReport.fromJson(res.data!, requested: range);
    } catch (e) {
      throw ApiException.from(e);
    }
  }
}

final reportsRepositoryProvider = Provider<ReportsRepository>((ref) => ReportsRepository(ref.watch(dioProvider)));

class ReportRangeController extends Notifier<ReportRange> {
  @override
  ReportRange build() => const ReportRange(ReportPeriod.month);

  void select(ReportRange range) => state = range;
}

final reportRangeProvider = NotifierProvider<ReportRangeController, ReportRange>(ReportRangeController.new);

final cashflowProvider = FutureProvider<CashflowReport>((ref) {
  watchSession(ref);
  ref.watch(ledgerRevisionProvider);
  return ref.watch(reportsRepositoryProvider).fetchCashflow(ref.watch(reportRangeProvider));
});

/// Search text and Filter sheet values; the period comes from [reportRangeProvider].
class HistoryFilter {
  const HistoryFilter({this.q = '', this.type, this.categoryId, this.accountId});
  final String q;
  final TxType? type;
  final int? categoryId;
  final int? accountId;

  /// Active Filter sheet values (search excluded), for the badge on "Filter".
  int get count => [type, categoryId, accountId].where((v) => v != null).length;

  bool get isEmpty => q.trim().isEmpty && count == 0;

  @override
  bool operator ==(Object other) => other is HistoryFilter && other.q == q && other.type == type && other.categoryId == categoryId && other.accountId == accountId;

  @override
  int get hashCode => Object.hash(q, type, categoryId, accountId);
}

class HistoryFilterController extends Notifier<HistoryFilter> {
  @override
  HistoryFilter build() => const HistoryFilter();

  void search(String q) => state = HistoryFilter(q: q, type: state.type, categoryId: state.categoryId, accountId: state.accountId);

  void apply({TxType? type, int? categoryId, int? accountId}) => state = HistoryFilter(q: state.q, type: type, categoryId: categoryId, accountId: accountId);
}

final historyFilterProvider = NotifierProvider<HistoryFilterController, HistoryFilter>(HistoryFilterController.new);

class HistoryState {
  const HistoryState({required this.items, this.nextCursor, this.loadingMore = false, this.moreError});
  final List<Txn> items;
  final String? nextCursor;
  final bool loadingMore;

  /// The last "load more" failed; the loaded items stay.
  final ApiException? moreError;

  bool get hasMore => nextCursor != null;

  HistoryState copyWith({List<Txn>? items, String? nextCursor, bool? loadingMore, ApiException? moreError}) =>
      HistoryState(items: items ?? this.items, nextCursor: nextCursor, loadingMore: loadingMore ?? false, moreError: moreError);
}

/// Riwayat Transaksi for the selected period and filters, loaded a page at a time.
class HistoryController extends AsyncNotifier<HistoryState> {
  static const pageSize = 20;
  late TxnQuery _query;

  @override
  Future<HistoryState> build() async {
    watchSession(ref);
    ref.watch(ledgerRevisionProvider);
    final f = ref.watch(historyFilterProvider);
    final dates = ref.watch(reportRangeProvider).dates();
    _query = TxnQuery(q: f.q, type: f.type, categoryId: f.categoryId, accountId: f.accountId, from: ymd(dates.from), to: ymd(dates.to));
    final page = await ref.read(transactionsRepositoryProvider).fetchPage(_query, limit: pageSize);
    return HistoryState(items: page.items, nextCursor: page.nextCursor);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.loadingMore || state.isLoading) return;
    final query = _query;
    state = AsyncData(current.copyWith(nextCursor: current.nextCursor, loadingMore: true));
    try {
      final page = await ref.read(transactionsRepositoryProvider).fetchPage(query, cursor: current.nextCursor, limit: pageSize);
      // Filters changed while this page was loading: the rebuild owns the state now.
      if (!ref.mounted || query != _query) return;
      state = AsyncData(HistoryState(items: [...current.items, ...page.items], nextCursor: page.nextCursor));
    } on ApiException catch (e) {
      if (!ref.mounted || query != _query) return;
      state = AsyncData(current.copyWith(nextCursor: current.nextCursor, moreError: e));
    }
  }
}

final historyProvider = AsyncNotifierProvider<HistoryController, HistoryState>(HistoryController.new);

/// Satu bar di tampilan `Bar Tren`: total pengeluaran satu bulan.
class TrendPoint {
  const TrendPoint({required this.label, required this.amount});
  final String label;

  /// Desimal string seperti API (mis. "1250000.00").
  final String amount;
}

/// Tren pengeluaran 6 bulan terakhir (bulan ini terakhir). Hanya diminta saat tampilan `Bar Tren` dibuka:
/// 6 laporan cashflow bulanan diambil paralel dari endpoint yang sama.
final spendTrendProvider = FutureProvider<List<TrendPoint>>((ref) async {
  watchSession(ref);
  ref.watch(ledgerRevisionProvider);
  final repo = ref.watch(reportsRepositoryProvider);
  final today = jakartaToday();
  final months = [for (var i = 5; i >= 0; i--) DateTime(today.year, today.month - i)];
  final reports = await Future.wait([
    for (final m in months) repo.fetchCashflow(ReportRange(ReportPeriod.custom, from: m, to: m.month == today.month && m.year == today.year ? today : DateTime(m.year, m.month + 1, 0))),
  ]);
  return [for (var i = 0; i < months.length; i++) TrendPoint(label: monthsShort[months[i].month - 1], amount: reports[i].expense)];
});
