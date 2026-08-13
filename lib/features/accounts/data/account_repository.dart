import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

class AccountRepository {
  AccountRepository(this._db);

  final AppDatabase _db;

  Stream<List<Account>> watchAll() {
    return (_db.select(_db.accounts)
          ..where((a) => a.isArchived.equals(false))
          ..orderBy([(a) => OrderingTerm.asc(a.name)]))
        .watch();
  }

  Future<double> totalBalance() async {
    final rows = await (_db.select(_db.accounts)
          ..where((a) => a.isArchived.equals(false)))
        .get();
    return rows.fold<double>(0, (sum, a) => sum + a.balance);
  }

  Future<int> addAccount(AccountsCompanion entry) {
    return _db.into(_db.accounts).insert(entry);
  }

  Future<bool> updateAccount(AccountsCompanion entry) {
    return _db.update(_db.accounts).replace(entry);
  }

  /// Menambah/mengurangi saldo rekening, dipanggil setiap ada transaksi baru.
  Future<void> adjustBalance(String accountId, double delta) async {
    final account =
        await (_db.select(_db.accounts)..where((a) => a.id.equals(accountId)))
            .getSingle();
    await (_db.update(_db.accounts)..where((a) => a.id.equals(accountId)))
        .write(AccountsCompanion(balance: Value(account.balance + delta)));
  }
}
