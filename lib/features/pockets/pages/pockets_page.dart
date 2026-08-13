import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../accounts/providers/account_providers.dart';
import '../providers/pocket_providers.dart';

class PocketsPage extends ConsumerWidget {
  const PocketsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pocketsAsync = ref.watch(pocketListProvider);
    final accountsAsync = ref.watch(accountListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Money Pocket')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddPocketSheet(context, ref, accountsAsync.value ?? []),
        child: const Icon(Icons.add),
      ),
      body: pocketsAsync.when(
        data: (pockets) {
          if (pockets.isEmpty) {
            return EmptyState(
              icon: Icons.savings_outlined,
              title: 'Belum ada Money Pocket',
              subtitle: 'Pisahkan alokasi dana untuk tujuan tertentu, mis. Dana Darurat.',
              action: FilledButton.icon(
                onPressed: () => _showAddPocketSheet(context, ref, accountsAsync.value ?? []),
                icon: const Icon(Icons.add),
                label: const Text('Tambah Pocket'),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: pockets.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final pocket = pockets[index];
              final target = pocket.targetAmount;
              final progress = (target != null && target > 0)
                  ? (pocket.currentAmount / target).clamp(0, 1).toDouble()
                  : null;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(pocket.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text(
                        target != null
                            ? '${CurrencyFormatter.format(pocket.currentAmount)} / ${CurrencyFormatter.format(target)}'
                            : CurrencyFormatter.format(pocket.currentAmount),
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(value: progress),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) =>
            Center(child: Text('Gagal memuat pocket: $error')),
      ),
    );
  }

  Future<void> _showAddPocketSheet(
    BuildContext context,
    WidgetRef ref,
    List<Account> accounts,
  ) async {
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tambahkan rekening terlebih dahulu.')),
      );
      return;
    }

    final nameController = TextEditingController();
    final targetController = TextEditingController();
    var selectedAccount = accounts.first;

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
                  Text('Tambah Money Pocket', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Nama Pocket'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<Account>(
                    value: selectedAccount,
                    decoration: const InputDecoration(labelText: 'Rekening'),
                    items: accounts
                        .map((a) => DropdownMenuItem(value: a, child: Text(a.name)))
                        .toList(),
                    onChanged: (value) => setState(() => selectedAccount = value ?? selectedAccount),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: targetController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Target (opsional)'),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () async {
                      final name = nameController.text.trim();
                      if (name.isEmpty) return;
                      final target = double.tryParse(targetController.text);

                      await ref.read(pocketRepositoryProvider).addPocket(
                            PocketsCompanion.insert(
                              id: const Uuid().v4(),
                              name: name,
                              accountId: selectedAccount.id,
                              targetAmount: Value(target),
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
