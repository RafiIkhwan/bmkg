import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/router/app_routes.dart';
import '../../../core/utils/date_formatter.dart';
import '../../accounts/providers/account_providers.dart';
import '../../categories/providers/category_providers.dart';
import '../../pockets/providers/pocket_providers.dart';
import '../providers/transaction_providers.dart';

/// Form input manual pengeluaran/pemasukan.
///
/// Ini adalah skema kedua dari dua skema pencatatan pengeluaran di README:
/// input manual dengan pengguna memilih sendiri dari rekening mana dana
/// keluar/masuk. Skema pertama (baca otomatis dari nota) ada di
/// [features/scan_receipt] — tombol "Scan Nota" di AppBar mengarah ke sana.
class AddTransactionPage extends ConsumerStatefulWidget {
  const AddTransactionPage({super.key});

  @override
  ConsumerState<AddTransactionPage> createState() => _AddTransactionPageState();
}

class _AddTransactionPageState extends ConsumerState<AddTransactionPage> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _merchantController = TextEditingController();
  final _noteController = TextEditingController();

  TransactionType _type = TransactionType.expense;
  Account? _selectedAccount;
  Category? _selectedCategory;
  Pocket? _selectedPocket;
  DateTime _date = DateTime.now();
  bool _isSaving = false;

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(accountListProvider);
    final categoriesAsync = ref.watch(categoriesByTypeProvider(
      _type == TransactionType.expense ? CategoryType.expense : CategoryType.income,
    ));
    final pocketsAsync = ref.watch(pocketListProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tambah Transaksi'),
        actions: [
          IconButton(
            icon: const Icon(Icons.document_scanner_outlined),
            tooltip: 'Scan Nota',
            onPressed: () => context.push(AppRoutes.scanReceipt),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<TransactionType>(
              segments: const [
                ButtonSegment(
                  value: TransactionType.expense,
                  label: Text('Pengeluaran'),
                  icon: Icon(Icons.arrow_upward),
                ),
                ButtonSegment(
                  value: TransactionType.income,
                  label: Text('Pemasukan'),
                  icon: Icon(Icons.arrow_downward),
                ),
              ],
              selected: {_type},
              onSelectionChanged: (selection) {
                setState(() {
                  _type = selection.first;
                  _selectedCategory = null;
                });
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Nominal', prefixText: 'Rp '),
              validator: (value) {
                final amount = double.tryParse(value ?? '');
                if (amount == null || amount <= 0) return 'Masukkan nominal yang valid';
                return null;
              },
            ),
            const SizedBox(height: 12),
            accountsAsync.when(
              data: (accounts) {
                _selectedAccount ??= accounts.isNotEmpty ? accounts.first : null;
                return DropdownButtonFormField<Account>(
                  value: _selectedAccount,
                  decoration: const InputDecoration(labelText: 'Rekening / Sumber Dana'),
                  items: accounts
                      .map((a) => DropdownMenuItem(value: a, child: Text(a.name)))
                      .toList(),
                  onChanged: (value) => setState(() => _selectedAccount = value),
                  validator: (value) => value == null ? 'Pilih rekening' : null,
                );
              },
              loading: () => const LinearProgressIndicator(),
              error: (error, stackTrace) => Text('Gagal memuat rekening: $error'),
            ),
            const SizedBox(height: 12),
            categoriesAsync.when(
              data: (categories) {
                if (_selectedCategory != null &&
                    !categories.any((c) => c.id == _selectedCategory!.id)) {
                  _selectedCategory = null;
                }
                return DropdownButtonFormField<Category>(
                  value: _selectedCategory,
                  decoration: const InputDecoration(labelText: 'Kategori'),
                  items: categories
                      .map((c) => DropdownMenuItem(value: c, child: Text(c.name)))
                      .toList(),
                  onChanged: (value) => setState(() => _selectedCategory = value),
                );
              },
              loading: () => const LinearProgressIndicator(),
              error: (error, stackTrace) => Text('Gagal memuat kategori: $error'),
            ),
            const SizedBox(height: 12),
            pocketsAsync.when(
              data: (pockets) {
                if (pockets.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<Pocket?>(
                    value: _selectedPocket,
                    decoration: const InputDecoration(labelText: 'Money Pocket (opsional)'),
                    items: [
                      const DropdownMenuItem<Pocket?>(value: null, child: Text('Tidak ada')),
                      ...pockets.map(
                        (p) => DropdownMenuItem<Pocket?>(value: p, child: Text(p.name)),
                      ),
                    ],
                    onChanged: (value) => setState(() => _selectedPocket = value),
                  ),
                );
              },
              loading: () => const SizedBox.shrink(),
              error: (error, stackTrace) => const SizedBox.shrink(),
            ),
            TextFormField(
              controller: _merchantController,
              decoration: const InputDecoration(labelText: 'Merchant / Ke-Dari (opsional)'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noteController,
              decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tanggal'),
              subtitle: Text(DateFormatter.dayMonthYear(_date)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickDate,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _isSaving ? null : _save,
              child: _isSaving
                  ? const SizedBox(
                      height: 16,
                      width: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAccount == null) return;

    setState(() => _isSaving = true);
    try {
      await ref.read(transactionRecorderProvider).record(
            accountId: _selectedAccount!.id,
            categoryId: _selectedCategory?.id,
            pocketId: _selectedPocket?.id,
            amount: double.parse(_amountController.text),
            type: _type,
            merchantName: _merchantController.text.trim().isEmpty
                ? null
                : _merchantController.text.trim(),
            note: _noteController.text.trim().isEmpty ? null : _noteController.text.trim(),
            date: _date,
          );
      if (mounted) context.pop();
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
}
