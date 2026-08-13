import 'package:drift/drift.dart';

import 'accounts_table.dart';

/// Money Pocket: kantong keuangan terpisah di dalam satu rekening
/// (mis. Dana Darurat, Liburan, Cicilan) untuk memisahkan alokasi dana
/// tanpa perlu membuka rekening baru.
class Pockets extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  TextColumn get accountId => text().references(Accounts, #id)();
  RealColumn get targetAmount => real().nullable()();
  RealColumn get currentAmount => real().withDefault(const Constant(0))();
  TextColumn get colorHex => text().withDefault(const Constant('#FFC857'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
