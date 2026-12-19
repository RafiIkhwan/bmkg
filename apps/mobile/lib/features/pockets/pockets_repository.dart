import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/money.dart';
import '../accounts/accounts_repository.dart' show watchSession;

enum PocketKind { pocket, goal }

enum PocketStatus { active, completed, archived }

enum EstimateStatus { reached, estimated, insufficient, noData }

/// FR-004 estimate, computed by the API from the average monthly surplus.
class GoalEstimate {
  GoalEstimate.fromJson(Map<String, dynamic> j)
    : status = j['status'] == 'no_data' ? EstimateStatus.noData : EstimateStatus.values.byName(j['status'] as String),
      months = j['months'] as int?,
      reachMonth = j['reachMonth'] as String?,
      requiredMonthly = j['requiredMonthly'] as String?,
      basis = j['basis'] as String?,
      exceedsSurplus = j['exceedsSurplus'] as bool? ?? false;
  final EstimateStatus status;
  final int? months;

  /// "2027-08".
  final String? reachMonth;

  /// Surplus per month needed to hit the target date, when there is one.
  final String? requiredMonthly;

  /// `monthlyTarget` | `targetDate` (from the backend).
  final String? basis;
  final bool exceedsSurplus;
}

/// One wallet allocation row of a pocket (backend A `accounts[]`, amount > 0, server-ordered).
class PocketAccountAllocation {
  PocketAccountAllocation.fromJson(Map<String, dynamic> j)
    : accountId = j['accountId'] as int,
      accountName = j['accountName'] as String,
      allocatedAmount = j['allocatedAmount'] as String;
  final int accountId;
  final String accountName;
  final String allocatedAmount;
}

class Pocket {
  Pocket.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      name = j['name'] as String,
      kind = PocketKind.values.byName(j['kind'] as String),
      allocated = j['allocatedAmount'] as String,
      target = j['targetAmount'] as String?,
      monthlyTarget = j['monthlyTarget'] as String?,
      lockedAt = j['lockedAt'] == null ? null : DateTime.tryParse(j['lockedAt'] as String),
      accounts = ((j['accounts'] as List?) ?? const []).map((a) => PocketAccountAllocation.fromJson(a as Map<String, dynamic>)).toList(),
      targetDate = j['targetDate'] == null ? null : DateTime.parse(j['targetDate'] as String),
      isPriority = j['isPriority'] as bool,
      status = PocketStatus.values.byName(j['status'] as String),
      estimate = j['estimate'] == null ? null : GoalEstimate.fromJson(j['estimate'] as Map<String, dynamic>);
  final int id;
  final String name;
  final PocketKind kind;
  final String allocated;
  final String? target;
  final String? monthlyTarget;
  final DateTime? lockedAt;
  final List<PocketAccountAllocation> accounts;
  final DateTime? targetDate;
  final bool isPriority;
  final PocketStatus status;
  final GoalEstimate? estimate;

  bool get isGoal => kind == PocketKind.goal;
  bool get isLocked => lockedAt != null;

  /// Rows connected to the user's own wallets; the -1 placeholder row is never an action target.
  List<PocketAccountAllocation> get ownAccounts => accounts.where((a) => a.accountId > 0).toList();

  String allocationFor(int accountId) => accounts.where((a) => a.accountId == accountId).firstOrNull?.allocatedAmount ?? '0.00';

  /// Progress toward the target, 0–100 (whole percent, rounded down).
  int get percent {
    final t = target == null ? 0 : toCents(target!);
    return t <= 0 ? 0 : (toCents(allocated) * 100 ~/ t).clamp(0, 100);
  }

  bool get reached => isGoal && status == PocketStatus.active && target != null && toCents(allocated) >= toCents(target!);
}

class PocketsSummary {
  PocketsSummary.fromJson(Map<String, dynamic> j)
    : totalBalance = j['totalBalance'] as String,
      allocated = j['allocated'] as String,
      freeBalance = j['freeBalance'] as String,
      monthlySavingTarget = j['monthlySavingTarget'] as String?,
      monthlySurplus = j['monthlySurplus'] as String?,
      surplusSource = j['surplusSource'] as String?;
  final String totalBalance;
  final String allocated;

  /// Free-to-spend balance; negative means allocation deficit.
  final String freeBalance;
  final String? monthlySavingTarget;

  /// Average monthly surplus reference (backend A); never a default for a Goal's monthlyTarget.
  final String? monthlySurplus;
  final String? surplusSource;
}

class PocketsData {
  const PocketsData(this.pockets, this.summary);
  final List<Pocket> pockets;
  final PocketsSummary summary;
}

/// One allocation history row (Allocated / Withdrawn) in the Pocket Detail Sheet.
class PocketAllocation {
  PocketAllocation.fromJson(Map<String, dynamic> j)
    : id = (j['id'] as num?)?.toInt() ?? 0,
      allocate = j['direction'] == 'allocate',
      amount = j['amount'] as String,
      note = j['note'] as String?,
      createdAt = DateTime.parse(j['createdAt'] as String).toLocal();
  final int id;
  final bool allocate;
  final String amount;
  final String? note;
  final DateTime createdAt;
}

class PocketsRepository {
  PocketsRepository(this._dio);
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<PocketsData> fetch() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/pockets')).data!;
    return PocketsData(
      (data['pockets'] as List).map((j) => Pocket.fromJson(j as Map<String, dynamic>)).toList(),
      PocketsSummary.fromJson(data['summary'] as Map<String, dynamic>),
    );
  });

  /// Create with optional explicit per-wallet initial allocations in one atomic request.
  Future<Pocket> create({
    required String name,
    required PocketKind kind,
    String? targetAmount,
    String? monthlyTarget,
    DateTime? targetDate,
    bool isPriority = false,
    List<({int accountId, String amount})> allocations = const [],
  }) => _call(() async {
    final goal = kind == PocketKind.goal;
    final res = await _dio.post<Map<String, dynamic>>(
      '/pockets',
      data: {
        'name': name,
        'kind': kind.name,
        'targetAmount': goal ? targetAmount : null,
        'monthlyTarget': goal ? monthlyTarget : null,
        'targetDate': goal && targetDate != null ? _ymd(targetDate) : null,
        'isPriority': goal && isPriority,
        if (allocations.isNotEmpty)
          'allocations': [
            for (final a in allocations) {'accountId': a.accountId, 'amount': a.amount},
          ],
      },
    );
    return Pocket.fromJson(res.data!['pocket'] as Map<String, dynamic>);
  });

  /// Update without ever sending `kind`; [allocations] holds only changed absolute rows.
  Future<Pocket> update(
    int id, {
    required String name,
    required PocketKind kind,
    String? targetAmount,
    String? monthlyTarget,
    DateTime? targetDate,
    bool isPriority = false,
    List<({int accountId, String amount})> allocations = const [],
  }) => _call(() async {
    final goal = kind == PocketKind.goal;
    final res = await _dio.patch<Map<String, dynamic>>(
      '/pockets/$id',
      data: {
        'name': name,
        'targetAmount': goal ? targetAmount : null,
        'monthlyTarget': goal ? monthlyTarget : null,
        'targetDate': goal && targetDate != null ? _ymd(targetDate) : null,
        'isPriority': goal && isPriority,
        if (allocations.isNotEmpty)
          'allocations': [
            for (final a in allocations) {'accountId': a.accountId, 'amount': a.amount},
          ],
      },
    );
    return Pocket.fromJson(res.data!['pocket'] as Map<String, dynamic>);
  });

  Future<Pocket> setStatus(int id, PocketStatus status) => _call(() async {
    final res = await _dio.patch<Map<String, dynamic>>('/pockets/$id', data: {'status': status.name});
    return Pocket.fromJson(res.data!['pocket'] as Map<String, dynamic>);
  });

  /// Latest allocation history for one pocket (API returns max 50, newest first).
  Future<List<PocketAllocation>> allocations(int id) => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/pockets/$id/allocations')).data!;
    return (data['allocations'] as List).map((j) => PocketAllocation.fromJson(j as Map<String, dynamic>)).toList();
  });

  /// Top up/withdraw with explicit per-wallet rows previewed by the user; virtual, wallet balances unchanged.
  Future<({String allocatedAmount, List<PocketAccountAllocation> accounts})> move(
    int id, {
    required bool allocate,
    required List<({int accountId, String amount})> allocations,
    String? note,
  }) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/pockets/$id/allocations',
      data: {
        'direction': allocate ? 'allocate' : 'withdraw',
        'allocations': [
          for (final a in allocations) {'accountId': a.accountId, 'amount': a.amount},
        ],
        'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
      },
    );
    final data = res.data!;
    return (
      allocatedAmount: data['allocatedAmount'] as String,
      accounts: ((data['accounts'] as List?) ?? const []).map((a) => PocketAccountAllocation.fromJson(a as Map<String, dynamic>)).toList(),
    );
  });

  /// Cash out Goal: one expense transaction per source wallet, then completed + locked.
  Future<({Pocket pocket, List<int> createdTransactionIds})> cashOut(int id, {int? categoryId, String? note}) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/pockets/$id/cash-out',
      data: {'categoryId': categoryId, 'note': (note?.trim().isEmpty ?? true) ? null : note!.trim()},
    );
    final data = res.data!;
    return (
      pocket: Pocket.fromJson(data['pocket'] as Map<String, dynamic>),
      createdTransactionIds: ((data['createdTransactionIds'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
    );
  });

  /// Global per user (users.monthly_saving_target), not per goal. Null clears it; the API accepts that.
  Future<void> setMonthlySavingTarget(String? amount) => _call(() => _dio.patch<void>('/auth/me', data: {'monthlySavingTarget': amount}));
}

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final pocketsRepositoryProvider = Provider<PocketsRepository>((ref) => PocketsRepository(ref.watch(dioProvider)));

final pocketAllocationsProvider = FutureProvider.family<List<PocketAllocation>, int>((ref, id) {
  ref.watch(pocketsProvider); // refresh history after a new allocation
  return ref.watch(pocketsRepositoryProvider).allocations(id);
});

final pocketsProvider = FutureProvider<PocketsData>((ref) {
  watchSession(ref);
  return ref.watch(pocketsRepositoryProvider).fetch();
});
