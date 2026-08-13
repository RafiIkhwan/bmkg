import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

class PocketRepository {
  PocketRepository(this._db);

  final AppDatabase _db;

  Stream<List<Pocket>> watchAll() {
    return (_db.select(_db.pockets)
          ..orderBy([(p) => OrderingTerm.asc(p.name)]))
        .watch();
  }

  Future<int> addPocket(PocketsCompanion entry) {
    return _db.into(_db.pockets).insert(entry);
  }

  Future<void> addToPocket(String pocketId, double amount) async {
    final pocket =
        await (_db.select(_db.pockets)..where((p) => p.id.equals(pocketId)))
            .getSingle();
    await (_db.update(_db.pockets)..where((p) => p.id.equals(pocketId))).write(
      PocketsCompanion(currentAmount: Value(pocket.currentAmount + amount)),
    );
  }
}
