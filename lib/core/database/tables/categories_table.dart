import 'package:drift/drift.dart';

/// Jenis kategori: untuk transaksi pemasukan atau pengeluaran.
enum CategoryType { income, expense }

/// Kategori transaksi (mis. Makanan, Transportasi, Gaji, dst).
///
/// Nama data class di-override ke `Category` (bukan `Categorie` hasil
/// singularisasi otomatis Drift yang salah untuk kata "Categories").
@DataClassName('Category')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 40)();
  IntColumn get type => intEnum<CategoryType>()();
  TextColumn get iconName => text().withDefault(const Constant('category'))();
  TextColumn get colorHex => text().withDefault(const Constant('#6B7280'))();

  @override
  Set<Column> get primaryKey => {id};
}
