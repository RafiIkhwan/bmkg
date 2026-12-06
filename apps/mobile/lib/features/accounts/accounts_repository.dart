import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../auth/auth_controller.dart';

enum AccountType {
  bank('Bank'),
  ewallet('E-Wallet'),
  cash('Tunai');

  const AccountType(this.label);
  final String label;
}

class Account {
  Account.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      name = j['name'] as String,
      type = AccountType.values.byName(j['type'] as String),
      balance = j['balance'] as String,
      isArchived = j['isArchived'] as bool;
  final int id;
  final String name;
  final AccountType type;

  /// Decimal string, e.g. "150000.00".
  final String balance;
  final bool isArchived;
}

class AccountsData {
  const AccountsData(this.accounts, this.totalBalance);
  final List<Account> accounts;

  /// Total Saldo Nyata (active accounts), computed by the API.
  final String totalBalance;
}

enum CategoryType {
  expense('Pengeluaran'),
  income('Pemasukan');

  const CategoryType(this.label);
  final String label;
}

class Category {
  Category.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      name = j['name'] as String,
      type = CategoryType.values.byName(j['type'] as String),
      icon = j['icon'] as String,
      isDefault = j['isDefault'] as bool,
      isArchived = j['isArchived'] as bool;
  final int id;
  final String name;
  final CategoryType type;
  final String icon;
  final bool isDefault;
  final bool isArchived;
}

class AccountsRepository {
  AccountsRepository(this._dio);
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<AccountsData> fetchAccounts() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/accounts')).data!;
    final list = (data['accounts'] as List).map((j) => Account.fromJson(j as Map<String, dynamic>)).toList();
    return AccountsData(list, data['totalBalance'] as String);
  });

  Future<void> createAccount({required String name, required AccountType type, required String initialBalance}) =>
      _call(() => _dio.post<void>('/accounts', data: {'name': name, 'type': type.name, 'initialBalance': initialBalance}));

  Future<void> updateAccount(int id, {String? name, bool? isArchived}) => _call(() => _dio.patch<void>('/accounts/$id', data: {'name': ?name, 'isArchived': ?isArchived}));

  Future<void> deleteAccount(int id) => _call(() => _dio.delete<void>('/accounts/$id'));

  /// Kategori sistem bersifat read-only (REVAMP-PLAN §7): API menolak POST/PATCH/DELETE dengan CATEGORY_MANAGED_BY_SYSTEM.
  Future<List<Category>> fetchCategories() => _call(() async {
    final data = (await _dio.get<Map<String, dynamic>>('/categories')).data!;
    return (data['categories'] as List).map((j) => Category.fromJson(j as Map<String, dynamic>)).toList();
  });
}

final accountsRepositoryProvider = Provider<AccountsRepository>((ref) => AccountsRepository(ref.watch(dioProvider)));

/// Watching the session refetches on account switch (one user never sees another's cached data)
/// and again after an expired session is renewed.
int? watchSession(Ref ref) => ref.watch(authControllerProvider.select((s) => s.value?.expired ?? true ? null : s.value?.user?.id));

final accountsProvider = FutureProvider<AccountsData>((ref) {
  watchSession(ref);
  return ref.watch(accountsRepositoryProvider).fetchAccounts();
});
final categoriesProvider = FutureProvider<List<Category>>((ref) {
  watchSession(ref);
  return ref.watch(accountsRepositoryProvider).fetchCategories();
});
