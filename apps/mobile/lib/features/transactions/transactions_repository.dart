import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/money.dart';
import '../accounts/accounts_repository.dart';
import '../pockets/pockets_repository.dart';

enum TxType {
  expense('Keluar'),
  income('Masuk'),
  transfer('Transfer');

  const TxType(this.label);
  final String label;
}

enum TxSource {
  manual('Manual'),
  notification('Notifikasi'),
  ocr('Scan Nota'),
  recurring('Berulang'),
  adjustment('Penyesuaian saldo');

  const TxSource(this.label);
  final String label;
}

class Txn {
  Txn.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      type = TxType.values.byName(j['type'] as String),
      amount = j['amount'] as String,
      adminFee = j['adminFee'] as String,
      accountId = j['accountId'] as int,
      destinationAccountId = j['destinationAccountId'] as int?,
      categoryId = j['categoryId'] as int?,
      note = j['note'] as String?,
      merchant = j['merchant'] as String?,
      pocketId = (j['pocketId'] as num?)?.toInt(),
      pocketDeductionAmount = j['pocketDeductionAmount'] as String? ?? '0.00',
      source = TxSource.values.asNameMap()[j['source']] ?? TxSource.manual,
      hasReceipt = j['hasReceipt'] as bool? ?? false,
      transactedAt = DateTime.parse(j['transactedAt'] as String).toLocal();
  final int id;
  final TxType type;
  final String amount;
  final String adminFee;
  final int accountId;
  final int? destinationAccountId;
  final int? categoryId;
  final String? note;
  final String? merchant;

  /// Allocation source pocket (backend A); null for Saldo Bebas.
  final int? pocketId;
  final String pocketDeductionAmount;
  final TxSource source;

  /// A receipt photo is stored server-side (Scan Nota); only the authorised download serves it.
  final bool hasReceipt;
  final DateTime transactedAt;

  /// Balance change this transaction caused on [account], in cents.
  int effectOn(int account) => switch (type) {
    TxType.income => account == accountId ? toCents(amount) : 0,
    TxType.expense => account == accountId ? -toCents(amount) : 0,
    TxType.transfer => (account == accountId ? -(toCents(amount) + toCents(adminFee)) : 0) + (account == destinationAccountId ? toCents(amount) : 0),
  };
}

/// What the client sends for create/edit. Amounts are whole-Rupiah digit strings from the keypad.
class TxnDraft {
  const TxnDraft({
    required this.type,
    required this.amount,
    required this.accountId,
    this.destinationAccountId,
    this.categoryId,
    this.adminFee = '0',
    this.note,
    required this.transactedAt,
    this.pocketId,
    this.includePocketId = true,
  });
  final TxType type;
  final String amount;
  final int accountId;
  final int? destinationAccountId;
  final int? categoryId;
  final String adminFee;
  final String? note;
  final DateTime transactedAt;

  /// Allocation source; sent explicitly (id or null) unless [includePocketId] is false,
  /// which preserves the historical pointer server-side (cash-out / adjustment edits).
  final int? pocketId;
  final bool includePocketId;

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'amount': amount,
    'accountId': accountId,
    'destinationAccountId': type == TxType.transfer ? destinationAccountId : null,
    'categoryId': type == TxType.transfer ? null : categoryId,
    'adminFee': type == TxType.transfer ? adminFee : '0',
    'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
    'transactedAt': transactedAt.toUtc().toIso8601String(),
    if (includePocketId) 'pocketId': pocketId,
  };
}

class DashboardSummary {
  DashboardSummary.fromJson(Map<String, dynamic> j)
    : totalBalance = j['totalBalance'] as String,
      allocated = j['allocated'] as String,
      freeBalance = j['freeBalance'] as String,
      monthlySurplus = j['monthlySurplus'] as String?,
      priorityGoal = j['priorityGoal'] == null ? null : Pocket.fromJson(j['priorityGoal'] as Map<String, dynamic>),
      recent = (j['recentTransactions'] as List).map((t) => Txn.fromJson(t as Map<String, dynamic>)).toList(),
      pendingInboxCount = (j['pendingInboxCount'] as num?)?.toInt() ?? 0;
  final String totalBalance;
  final String allocated;

  /// Free-to-spend balance = Total Real Balance - Allocated Funds (computed by the API).
  final String freeBalance;

  /// Average monthly surplus (or the saving target) behind Goal estimates; null when unknown.
  final String? monthlySurplus;
  final Pocket? priorityGoal;
  final List<Txn> recent;

  /// FR-005 badge: candidates waiting in Inbox Review.
  final int pendingInboxCount;
}

class TransactionsRepository {
  TransactionsRepository(this._dio);
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<DashboardSummary> fetchSummary() => _call(() async => DashboardSummary.fromJson((await _dio.get<Map<String, dynamic>>('/dashboard/summary')).data!));

  Future<void> create(TxnDraft draft) => _call(() => _dio.post<void>('/transactions', data: draft.toJson()));

  Future<void> update(int id, TxnDraft draft) => _call(() => _dio.patch<void>('/transactions/$id', data: draft.toJson()));

  Future<void> delete(int id) => _call(() => _dio.delete<void>('/transactions/$id'));

  Future<Txn> fetchOne(int id) => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/transactions/$id')).data!;
    return Txn.fromJson(data['transaction'] as Map<String, dynamic>);
  });

  /// One page of history, newest first. Pass the previous page's [cursor] to continue.
  Future<TxnPage> fetchPage(TxnQuery query, {String? cursor, int limit = 20}) => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/transactions', queryParameters: {...query.toQuery(), 'limit': limit, 'cursor': ?cursor})).data!;
    return TxnPage((data['transactions'] as List).map((t) => Txn.fromJson(t as Map<String, dynamic>)).toList(), data['nextCursor'] as String?);
  });
}

/// History filters (FR-009). Dates are inclusive "YYYY-MM-DD" on the Jakarta calendar.
class TxnQuery {
  const TxnQuery({this.q = '', this.type, this.categoryId, this.accountId, this.from, this.to});
  final String q;
  final TxType? type;
  final int? categoryId;
  final int? accountId;
  final String? from;
  final String? to;

  Map<String, dynamic> toQuery() => {
    if (q.trim().isNotEmpty) 'q': q.trim(),
    'type': ?type?.name,
    'categoryId': ?categoryId,
    'accountId': ?accountId,
    'from': ?from,
    'to': ?to,
  };

  @override
  bool operator ==(Object other) =>
      other is TxnQuery &&
      other.q == q &&
      other.type == type &&
      other.categoryId == categoryId &&
      other.accountId == accountId &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(q, type, categoryId, accountId, from, to);
}

class TxnPage {
  const TxnPage(this.items, this.nextCursor);
  final List<Txn> items;
  final String? nextCursor;
}

final transactionsRepositoryProvider = Provider<TransactionsRepository>((ref) => TransactionsRepository(ref.watch(dioProvider)));

/// Everything Home shows, loaded together so the screen has one loading/error state.
class DashboardData {
  DashboardData({required this.summary, required this.accounts, required this.categories, DateTime? fetchedAt}) : fetchedAt = fetchedAt ?? DateTime.now();
  final DashboardSummary summary;
  final List<Account> accounts;
  final List<Category> categories;
  final DateTime fetchedAt;
}

final dashboardProvider = FutureProvider<DashboardData>((ref) async {
  watchSession(ref);
  // Future.wait rethrows the first ApiException and keeps the others from going unhandled.
  final r = await Future.wait<Object>([
    ref.watch(transactionsRepositoryProvider).fetchSummary(),
    ref.watch(accountsProvider.future),
    ref.watch(categoriesProvider.future),
  ]);
  return DashboardData(summary: r[0] as DashboardSummary, accounts: (r[1] as AccountsData).accounts, categories: r[2] as List<Category>);
});

/// Bumped after every write so screens outside this file (Reports, History) refetch without
/// this file importing them.
class LedgerRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final ledgerRevisionProvider = NotifierProvider<LedgerRevision, int>(LedgerRevision.new);

/// After any write (transactions, allocations, recurring): balances, Home, SCR-06, SCR-07 and SCR-08 all change.
void refreshAfterWrite(WidgetRef ref) {
  ref.invalidate(accountsProvider);
  ref.invalidate(dashboardProvider);
  ref.invalidate(pocketsProvider);
  ref.read(ledgerRevisionProvider.notifier).bump();
}
