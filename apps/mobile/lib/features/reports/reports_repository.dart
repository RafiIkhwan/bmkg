import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
import '../accounts/accounts_repository.dart' show watchSession;
import '../transactions/transactions_repository.dart';

class CategorySpend {
  CategorySpend.fromJson(Map<String, dynamic> j)
    : categoryId = j['categoryId'] as int?,
      name = j['name'] as String,
      icon = j['icon'] as String,
      amount = j['amount'] as String;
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
      final res = await _dio.get<Map<String, dynamic>>(
        '/reports/cashflow',
        queryParameters: {'period': range.period.api, if (custom) 'from': ymd(range.from!), if (custom) 'to': ymd(range.to!)},
      );
      return CashflowReport.fromJson(res.data!, requested: range);
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// One `GET /reports/trend` for the selected period; from/to only for custom.
  Future<TrendReport> fetchTrend(ReportRange range) async {
    try {
      final custom = range.period == ReportPeriod.custom;
      final res = await _dio.get<Map<String, dynamic>>(
        '/reports/trend',
        queryParameters: {'period': range.period.api, if (custom) 'from': ymd(range.from!), if (custom) 'to': ymd(range.to!)},
      );
      return TrendReport.fromJson(res.data!, requested: range);
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// The selected period plus the history filters active on screen (type/category/wallet/search).
  Future<Uint8List> exportCsv(ReportRange range, {HistoryFilter filter = const HistoryFilter()}) async {
    try {
      final d = range.dates();
      final res = await _dio.get<List<int>>(
        '/reports/export.csv',
        queryParameters: {
          'start_date': ymd(d.from),
          'end_date': ymd(d.to),
          if (filter.type != null) 'type': filter.type!.name,
          if (filter.categoryId != null) 'category_id': filter.categoryId,
          if (filter.accountId != null) 'account_id': filter.accountId,
          if (filter.q.trim().isNotEmpty) 'q': filter.q.trim(),
        },
        options: Options(responseType: ResponseType.bytes),
      );
      return Uint8List.fromList(res.data!);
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
  bool operator ==(Object other) =>
      other is HistoryFilter && other.q == q && other.type == type && other.categoryId == categoryId && other.accountId == accountId;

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

/// Transaction history for the selected period and filters, loaded a page at a time.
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

class TrendSegment {
  TrendSegment.fromJson(Map<String, dynamic> j)
    : categoryId = j['categoryId'] as int?,
      name = j['name'] as String,
      icon = j['icon'] as String,
      amount = j['amount'] as String;
  final int? categoryId;
  final String name;
  final String icon;
  final String amount;
}

class TrendBucket {
  TrendBucket.fromJson(Map<String, dynamic> j)
    : key = j['key'] as String,
      label = j['label'] as String,
      rangeLabel = j['rangeLabel'] as String,
      total = j['total'] as String,
      segments = ((j['segments'] as List?) ?? const []).map((k) => TrendSegment.fromJson(k as Map<String, dynamic>)).toList();
  final String key;
  final String label;
  final String rangeLabel;
  final String total;
  final List<TrendSegment> segments;
}

/// `GET /reports/trend` (backend A 11.3): complete ordered buckets, top categories incl. `Lainnya`.
class TrendReport {
  TrendReport.fromJson(Map<String, dynamic> j, {this.requested})
    : from = parseYmd((j['period'] as Map)['from'] as String),
      to = parseYmd((j['period'] as Map)['to'] as String),
      granularity = j['granularity'] as String,
      total = j['total'] as String,
      topCategories = ((j['topCategories'] as List?) ?? const []).map((k) => TrendSegment.fromJson(k as Map<String, dynamic>)).toList(),
      buckets = ((j['buckets'] as List?) ?? const []).map((k) => TrendBucket.fromJson(k as Map<String, dynamic>)).toList();
  final DateTime from;
  final DateTime to;
  final String granularity;
  final String total;
  final List<TrendSegment> topCategories;
  final List<TrendBucket> buckets;

  /// The selection this report answers, so a stale trend is never shown under a new period.
  final ReportRange? requested;
}

/// Stacked trend for the selected period. Only watched while the `Bar Tren` view is open (lazy).
final trendProvider = FutureProvider<TrendReport>((ref) {
  watchSession(ref);
  ref.watch(ledgerRevisionProvider);
  return ref.watch(reportsRepositoryProvider).fetchTrend(ref.watch(reportRangeProvider));
});
