import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/database_provider.dart';
import '../../accounts/providers/account_providers.dart';
import '../data/transaction_repository.dart';

final transactionRepositoryProvider = Provider<TransactionRepository>((ref) {
  return TransactionRepository(ref.watch(databaseProvider));
});

final transactionListProvider = StreamProvider<List<Transaction>>((ref) {
  return ref.watch(transactionRepositoryProvider).watchAll();
});

final recentTransactionsProvider = StreamProvider<List<Transaction>>((ref) {
  return ref.watch(transactionRepositoryProvider).watchRecent();
});

final transactionsByMonthProvider =
    StreamProvider.family<List<Transaction>, DateTime>((ref, month) {
  return ref.watch(transactionRepositoryProvider).watchByMonth(month);
});

/// Orkestrasi pencatatan transaksi: simpan baris transaksi baru sekaligus
/// menyesuaikan saldo rekening terkait. Dipakai bersama oleh form input
/// manual, hasil scan nota, maupun (nanti) hasil pembacaan notifikasi
/// otomatis, supaya logikanya konsisten di satu tempat.
class TransactionRecorder {
  TransactionRecorder(this._ref);

  final Ref _ref;

  Future<void> record({
    required String accountId,
    String? categoryId,
    String? pocketId,
    required double amount,
    required TransactionType type,
    TransactionSource source = TransactionSource.manual,
    String? merchantName,
    String? note,
    String? receiptImagePath,
    required DateTime date,
  }) async {
    await _ref.read(transactionRepositoryProvider).addTransaction(
          TransactionsCompanion.insert(
            id: const Uuid().v4(),
            accountId: accountId,
            categoryId: Value(categoryId),
            pocketId: Value(pocketId),
            amount: amount,
            type: type,
            source: Value(source),
            merchantName: Value(merchantName),
            note: Value(note),
            receiptImagePath: Value(receiptImagePath),
            date: date,
          ),
        );

    if (type != TransactionType.transfer) {
      final delta = type == TransactionType.expense ? -amount : amount;
      await _ref.read(accountRepositoryProvider).adjustBalance(accountId, delta);
    }
    // TODO: untuk type == transfer, kurangi saldo rekening asal & tambah
    // saldo rekening tujuan begitu form mendukung pemilihan dua rekening.
  }
}

final transactionRecorderProvider = Provider<TransactionRecorder>((ref) {
  return TransactionRecorder(ref);
});
