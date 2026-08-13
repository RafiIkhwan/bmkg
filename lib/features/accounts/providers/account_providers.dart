import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/database_provider.dart';
import '../data/account_repository.dart';

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  return AccountRepository(ref.watch(databaseProvider));
});

final accountListProvider = StreamProvider<List<Account>>((ref) {
  return ref.watch(accountRepositoryProvider).watchAll();
});

final totalBalanceProvider = FutureProvider<double>((ref) async {
  // Re-fetch tiap kali daftar rekening berubah (saldo ikut berubah).
  ref.watch(accountListProvider);
  return ref.watch(accountRepositoryProvider).totalBalance();
});
