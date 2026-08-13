import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../shared/widgets/empty_state.dart';
import '../providers/account_providers.dart';

class AccountsPage extends ConsumerWidget {
  const AccountsPage({super.key});

  IconData _iconFor(AccountType type) {
    switch (type) {
      case AccountType.cash:
        return Icons.payments_outlined;
      case AccountType.bank:
        return Icons.account_balance_outlined;
      case AccountType.eWallet:
        return Icons.account_balance_wallet_outlined;
      case AccountType.other:
        return Icons.savings_outlined;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountsAsync = ref.watch(accountListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Rekening')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddAccountSheet(context, ref),
        child: const Icon(Icons.add),
      ),
      body: accountsAsync.when(
        data: (accounts) {
          if (accounts.isEmpty) {
            return EmptyState(
              icon: Icons.account_balance_wallet_outlined,
              title: 'Belum ada rekening',
              subtitle: 'Tambahkan rekening tunai, bank, atau e-wallet-mu.',
              action: FilledButton.icon(
                onPressed: () => _showAddAccountSheet(context, ref),
                icon: const Icon(Icons.add),
                label: const Text('Tambah Rekening'),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: accounts.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final account = accounts[index];
              return Card(
                child: ListTile(
                  leading: Icon(_iconFor(account.type)),
                  title: Text(account.name),
                  subtitle: Text(_labelFor(account.type)),
                  trailing: Text(
                    CurrencyFormatter.format(account.balance),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) =>
            Center(child: Text('Gagal memuat rekening: $error')),
      ),
    );
  }

  String _labelFor(AccountType type) {
    switch (type) {
      case AccountType.cash:
        return 'Tunai';
      case AccountType.bank:
        return 'Bank';
      case AccountType.eWallet:
        return 'E-Wallet';
      case AccountType.other:
        return 'Lainnya';
    }
  }

  Future<void> _showAddAccountSheet(BuildContext context, WidgetRef ref) async {
    final nameController = TextEditingController();
    final balanceController = TextEditingController(text: '0');
    var selectedType = AccountType.eWallet;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Tambah Rekening', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Nama Rekening'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<AccountType>(
                    value: selectedType,
                    decoration: const InputDecoration(labelText: 'Jenis'),
                    items: AccountType.values
                        .map((t) => DropdownMenuItem(value: t, child: Text(_labelFor(t))))
                        .toList(),
                    onChanged: (value) => setState(() => selectedType = value ?? selectedType),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: balanceController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Saldo Awal'),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () async {
                      final name = nameController.text.trim();
                      if (name.isEmpty) return;
                      final balance = double.tryParse(balanceController.text) ?? 0;

                      await ref.read(accountRepositoryProvider).addAccount(
                            AccountsCompanion.insert(
                              id: const Uuid().v4(),
                              name: name,
                              type: selectedType,
                              balance: Value(balance),
                            ),
                          );

                      if (context.mounted) Navigator.of(context).pop();
                    },
                    child: const Text('Simpan'),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
