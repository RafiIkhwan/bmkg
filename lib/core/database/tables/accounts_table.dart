import 'package:drift/drift.dart';

/// Jenis rekening/sumber dana.
enum AccountType { cash, bank, eWallet, other }

/// Rekening/sumber dana: dompet tunai, rekening bank, atau e-wallet.
/// Dipakai sebagai sumber pengeluaran/tujuan pemasukan pada setiap transaksi.
class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  IntColumn get type => intEnum<AccountType>()();
  RealColumn get balance => real().withDefault(const Constant(0))();
  TextColumn get iconName =>
      text().withDefault(const Constant('account_balance_wallet'))();
  TextColumn get colorHex => text().withDefault(const Constant('#2E7D5B'))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}
