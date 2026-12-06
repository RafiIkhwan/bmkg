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
      requiredMonthly = j['requiredMonthly'] as String?;
  final EstimateStatus status;
  final int? months;

  /// "2027-08".
  final String? reachMonth;

  /// Surplus per month needed to hit the target date, when there is one.
  final String? requiredMonthly;
}

class Pocket {
  Pocket.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      name = j['name'] as String,
      kind = PocketKind.values.byName(j['kind'] as String),
      allocated = j['allocatedAmount'] as String,
      target = j['targetAmount'] as String?,
      targetDate = j['targetDate'] == null ? null : DateTime.parse(j['targetDate'] as String),
      isPriority = j['isPriority'] as bool,
      status = PocketStatus.values.byName(j['status'] as String),
      estimate = j['estimate'] == null ? null : GoalEstimate.fromJson(j['estimate'] as Map<String, dynamic>);
  final int id;
  final String name;
  final PocketKind kind;
  final String allocated;
  final String? target;
  final DateTime? targetDate;
  final bool isPriority;
  final PocketStatus status;
  final GoalEstimate? estimate;

  bool get isGoal => kind == PocketKind.goal;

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
      monthlySavingTarget = j['monthlySavingTarget'] as String?;
  final String totalBalance;
  final String allocated;

  /// Saldo Bebas Belanja; negative means Alokasi Defisit.
  final String freeBalance;
  final String? monthlySavingTarget;
}

class PocketsData {
  const PocketsData(this.pockets, this.summary);
  final List<Pocket> pockets;
  final PocketsSummary summary;
}

/// Satu baris riwayat alokasi (Ditambah / Ditarik) di Pocket Detail Sheet.
class PocketAllocation {
  PocketAllocation.fromJson(Map<String, dynamic> j) : allocate = j['direction'] == 'allocate', amount = j['amount'] as String, createdAt = DateTime.parse(j['createdAt'] as String).toLocal();
  final bool allocate;
  final String amount;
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
    return PocketsData((data['pockets'] as List).map((j) => Pocket.fromJson(j as Map<String, dynamic>)).toList(), PocketsSummary.fromJson(data['summary'] as Map<String, dynamic>));
  });

  /// Create (no [id]) or update. Target fields are only sent for goals; the API clears them for pockets.
  Future<void> save({int? id, required String name, required PocketKind kind, String? targetAmount, DateTime? targetDate, bool isPriority = false, PocketStatus? status}) {
    final body = {
      'name': name,
      'kind': kind.name,
      'targetAmount': kind == PocketKind.goal ? targetAmount : null,
      'targetDate': kind == PocketKind.goal && targetDate != null ? _ymd(targetDate) : null,
      'isPriority': kind == PocketKind.goal && isPriority,
      'status': ?status?.name,
    };
    return _call(() => id == null ? _dio.post<void>('/pockets', data: body) : _dio.patch<void>('/pockets/$id', data: body));
  }

  Future<void> setStatus(int id, PocketStatus status) => _call(() => _dio.patch<void>('/pockets/$id', data: {'status': status.name}));

  /// Riwayat alokasi terbaru satu kantong (API mengembalikan maks. 50, terbaru dulu).
  Future<List<PocketAllocation>> allocations(int id) => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/pockets/$id/allocations')).data!;
    return (data['allocations'] as List).map((j) => PocketAllocation.fromJson(j as Map<String, dynamic>)).toList();
  });

  /// Virtual only: moves money between Saldo Bebas Belanja and the pocket, never between accounts.
  Future<void> move(int id, {required bool allocate, required String amount}) =>
      _call(() => _dio.post<void>('/pockets/$id/allocations', data: {'direction': allocate ? 'allocate' : 'withdraw', 'amount': amount}));

  /// "Cairkan": everything back to Saldo Bebas Belanja and the goal is completed.
  Future<void> cashOut(int id) => _call(() => _dio.post<void>('/pockets/$id/cash-out'));

  Future<void> setMonthlySavingTarget(String amount) => _call(() => _dio.patch<void>('/auth/me', data: {'monthlySavingTarget': amount}));
}

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final pocketsRepositoryProvider = Provider<PocketsRepository>((ref) => PocketsRepository(ref.watch(dioProvider)));

final pocketAllocationsProvider = FutureProvider.family<List<PocketAllocation>, int>((ref, id) {
  ref.watch(pocketsProvider); // riwayat ikut segar setelah alokasi baru
  return ref.watch(pocketsRepositoryProvider).allocations(id);
});

final pocketsProvider = FutureProvider<PocketsData>((ref) {
  watchSession(ref);
  return ref.watch(pocketsRepositoryProvider).fetch();
});
