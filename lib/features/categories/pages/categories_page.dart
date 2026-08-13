import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../shared/widgets/empty_state.dart';
import '../providers/category_providers.dart';

class CategoriesPage extends ConsumerWidget {
  const CategoriesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoriesAsync = ref.watch(categoryListProvider);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kategori'),
          bottom: const TabBar(
            tabs: [Tab(text: 'Pengeluaran'), Tab(text: 'Pemasukan')],
          ),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () => _showAddCategorySheet(context, ref),
          child: const Icon(Icons.add),
        ),
        body: categoriesAsync.when(
          data: (categories) {
            final expense =
                categories.where((c) => c.type == CategoryType.expense).toList();
            final income =
                categories.where((c) => c.type == CategoryType.income).toList();
            return TabBarView(
              children: [
                _CategoryList(categories: expense, ref: ref),
                _CategoryList(categories: income, ref: ref),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) =>
              Center(child: Text('Gagal memuat kategori: $error')),
        ),
      ),
    );
  }

  Future<void> _showAddCategorySheet(BuildContext context, WidgetRef ref) async {
    final nameController = TextEditingController();
    var selectedType = CategoryType.expense;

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
                  Text('Tambah Kategori', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Nama Kategori'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<CategoryType>(
                    value: selectedType,
                    decoration: const InputDecoration(labelText: 'Jenis'),
                    items: const [
                      DropdownMenuItem(value: CategoryType.expense, child: Text('Pengeluaran')),
                      DropdownMenuItem(value: CategoryType.income, child: Text('Pemasukan')),
                    ],
                    onChanged: (value) => setState(() => selectedType = value ?? selectedType),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () async {
                      final name = nameController.text.trim();
                      if (name.isEmpty) return;

                      await ref.read(categoryRepositoryProvider).addCategory(
                            CategoriesCompanion.insert(
                              id: const Uuid().v4(),
                              name: name,
                              type: selectedType,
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

class _CategoryList extends StatelessWidget {
  const _CategoryList({required this.categories, required this.ref});

  final List<Category> categories;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    if (categories.isEmpty) {
      return const EmptyState(
        icon: Icons.category_outlined,
        title: 'Belum ada kategori',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: categories.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final category = categories[index];
        return Card(
          child: ListTile(
            leading: const Icon(Icons.label_outline),
            title: Text(category.name),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () =>
                  ref.read(categoryRepositoryProvider).deleteCategory(category.id),
            ),
          ),
        );
      },
    );
  }
}
