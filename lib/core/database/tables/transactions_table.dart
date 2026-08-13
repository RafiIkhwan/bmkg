import 'package:drift/drift.dart';

import 'accounts_table.dart';
import 'categories_table.dart';
import 'pockets_table.dart';

/// Jenis transaksi.
enum TransactionType { income, expense, transfer }

/// Sumber pencatatan transaksi — dipakai untuk membedakan transaksi yang
/// diinput manual, hasil scan nota, atau hasil pembacaan notifikasi
/// otomatis dari aplikasi rekening digital.
enum TransactionSource { manual, receiptScan, notificationAuto }

class Transactions extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text().references(Accounts, #id)();
  TextColumn get categoryId => text().nullable().references(Categories, #id)();
  TextColumn get pocketId => text().nullable().references(Pockets, #id)();
  RealColumn get amount => real()();
  IntColumn get type => intEnum<TransactionType>()();
  IntColumn get source =>
      intEnum<TransactionSource>().withDefault(const Constant(0))();
  TextColumn get merchantName => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get receiptImagePath => text().nullable()();
  DateTimeColumn get date => dateTime()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
