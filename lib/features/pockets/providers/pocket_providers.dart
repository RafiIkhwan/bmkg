import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/database_provider.dart';
import '../data/pocket_repository.dart';

final pocketRepositoryProvider = Provider<PocketRepository>((ref) {
  return PocketRepository(ref.watch(databaseProvider));
});

final pocketListProvider = StreamProvider<List<Pocket>>((ref) {
  return ref.watch(pocketRepositoryProvider).watchAll();
});
