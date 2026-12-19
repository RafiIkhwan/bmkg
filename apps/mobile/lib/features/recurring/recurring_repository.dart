import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/calendar.dart';
import '../accounts/accounts_repository.dart' show watchSession;
import '../transactions/transactions_repository.dart' show TxType, ledgerRevisionProvider;

enum Frequency {
  daily('Harian'),
  weekly('Mingguan'),
  monthly('Bulanan');

  const Frequency(this.label);
  final String label;
}

enum ExecutionMode {
  inbox('Masuk Inbox Review', 'Kamu cek & setujui dulu sebelum saldo berubah'),
  auto('Catat Otomatis', 'Langsung dicatat, cocok untuk nominal tetap');

  const ExecutionMode(this.label, this.description);
  final String label;
  final String description;
}

/// FR-008 schedule. `note` is its name ("Uang Kos") and becomes the transaction note.
class RecurringRule {
  RecurringRule.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      type = TxType.values.byName(j['type'] as String),
      amount = j['amount'] as String,
      accountId = j['accountId'] as int,
      categoryId = j['categoryId'] as int,
      note = j['note'] as String,
      frequency = Frequency.values.byName(j['frequency'] as String),
      anchorDay = j['anchorDay'] as int,
      executionMode = ExecutionMode.values.byName(j['executionMode'] as String),
      nextRunDate = parseYmd(j['nextRunDate'] as String),
      isActive = j['isActive'] as bool;
  final int id;

  /// Only income or expense.
  final TxType type;
  final String amount;
  final int accountId;
  final int categoryId;
  final String note;
  final Frequency frequency;

  /// Day of month picked at the start (1-31); short months fall on their last day.
  final int anchorDay;
  final ExecutionMode executionMode;
  final DateTime nextRunDate;
  final bool isActive;
}

/// Create/edit payload. [startDate] is only sent when the user picked one.
class RecurringDraft {
  const RecurringDraft({
    required this.type,
    required this.amount,
    required this.accountId,
    required this.categoryId,
    required this.note,
    required this.frequency,
    required this.executionMode,
    this.startDate,
  });
  final TxType type;
  final String amount;
  final int accountId;
  final int categoryId;
  final String note;
  final Frequency frequency;
  final ExecutionMode executionMode;
  final DateTime? startDate;

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'amount': amount,
    'accountId': accountId,
    'categoryId': categoryId,
    'note': note.trim(),
    'frequency': frequency.name,
    'executionMode': executionMode.name,
    if (startDate != null) 'startDate': ymd(startDate!),
  };
}

class RecurringRepository {
  RecurringRepository(this._dio);
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<RecurringRule>> fetch() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/recurring')).data!;
    return (data['rules'] as List).map((j) => RecurringRule.fromJson(j as Map<String, dynamic>)).toList();
  });

  Future<void> create(RecurringDraft d) => _call(() => _dio.post<void>('/recurring', data: d.toJson()));

  Future<void> update(int id, RecurringDraft d) => _call(() => _dio.patch<void>('/recurring/$id', data: d.toJson()));

  /// Pause (false) or resume (true). Resuming skips the cycles that fell inside the pause.
  Future<void> setActive(int id, bool active) => _call(() => _dio.patch<void>('/recurring/$id', data: {'isActive': active}));

  /// Past transactions and Inbox candidates stay.
  Future<void> delete(int id) => _call(() => _dio.delete<void>('/recurring/$id'));
}

final recurringRepositoryProvider = Provider<RecurringRepository>((ref) => RecurringRepository(ref.watch(dioProvider)));

final recurringProvider = FutureProvider<List<RecurringRule>>((ref) {
  watchSession(ref);
  // Saving or resuming can run a cycle due today, which is a write like any other.
  ref.watch(ledgerRevisionProvider);
  return ref.watch(recurringRepositoryProvider).fetch();
});
