import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

import 'tables/accounts_table.dart';
import 'tables/categories_table.dart';
import 'tables/pockets_table.dart';
import 'tables/transactions_table.dart';

part 'app_database.g.dart';

/// Database lokal (SQLite via Drift) untuk seluruh data keuangan pengguna.
///
/// Setelah mengubah struktur tabel di folder `tables/`, jalankan:
/// `dart run build_runner build --delete-conflicting-outputs`
/// untuk meregenerasi `app_database.g.dart`.
@DriftDatabase(tables: [Accounts, Categories, Pockets, Transactions])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await _seedDefaults();
        },
      );

  /// Data awal supaya aplikasi tidak kosong saat pertama kali dibuka:
  /// satu rekening tunai default + kategori-kategori umum.
  Future<void> _seedDefaults() async {
    const uuid = Uuid();

    await into(accounts).insert(
      AccountsCompanion.insert(
        id: uuid.v4(),
        name: 'Dompet Tunai',
        type: AccountType.cash,
      ),
    );

    final defaultCategories = <(String, CategoryType, String, String)>[
      ('Makanan & Minuman', CategoryType.expense, 'restaurant', '#E64A4A'),
      ('Transportasi', CategoryType.expense, 'directions_car', '#3B82F6'),
      ('Belanja', CategoryType.expense, 'shopping_bag', '#F59E0B'),
      ('Tagihan & Utilitas', CategoryType.expense, 'receipt_long', '#8B5CF6'),
      ('Hiburan', CategoryType.expense, 'movie', '#EC4899'),
      ('Kesehatan', CategoryType.expense, 'local_hospital', '#14B8A6'),
      ('Pendidikan', CategoryType.expense, 'school', '#0EA5E9'),
      ('Lainnya (Pengeluaran)', CategoryType.expense, 'more_horiz', '#6B7280'),
      ('Gaji', CategoryType.income, 'payments', '#2E7D5B'),
      ('Bonus & Hadiah', CategoryType.income, 'card_giftcard', '#22C55E'),
      ('Lainnya (Pemasukan)', CategoryType.income, 'more_horiz', '#16A34A'),
    ];

    await batch((batch) {
      batch.insertAll(
        categories,
        [
          for (final (name, type, icon, color) in defaultCategories)
            CategoriesCompanion.insert(
              id: uuid.v4(),
              name: name,
              type: type,
              iconName: Value(icon),
              colorHex: Value(color),
            ),
        ],
      );
    });
  }
}

QueryExecutor _openConnection() {
  return driftDatabase(name: 'bmkg_db');
}
