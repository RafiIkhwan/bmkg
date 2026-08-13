import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/export_service.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../categories/providers/category_providers.dart';
import '../../transactions/providers/transaction_providers.dart';
import '../widgets/cashflow_chart.dart';

/// Laporan keuangan (cashflow): ringkasan pemasukan/pengeluaran per bulan,
/// grafik 6 bulan terakhir, breakdown per kategori, dan export ke Excel.
class ReportsPage extends ConsumerWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transactionsAsync = ref.watch(transactionListProvider);
    final categoriesAsync = ref.watch(categoryListProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Laporan Keuangan'),
        actions: [
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: 'Export ke Excel',
            onPressed: () => _exportToExcel(context, ref),
          ),
        ],
      ),
      body: transactionsAsync.when(
        data: (transactions) {
          if (transactions.isEmpty) {
            return const EmptyState(
              icon: Icons.pie_chart_outline,
              title: 'Belum ada data untuk dilaporkan',
              subtitle: 'Catat transaksi terlebih dahulu.',
            );
          }

          final now = DateTime.now();
          final months = List.generate(6, (i) => DateTime(now.year, now.month - (5 - i)));
          final monthly = [
            for (final month in months)
              MonthlyCashflow(
                month: month,
                income: _sumForMonth(transactions, month, TransactionType.income),
                expense: _sumForMonth(transactions, month, TransactionType.expense),
              ),
          ];

          final currentMonth = monthly.last;
          final categoryNames = {
            for (final c in categoriesAsync.value ?? <Category>[]) c.id: c.name,
          };
          final expenseByCategory = _groupExpenseByCategory(
            transactions,
            DateTime(now.year, now.month),
            categoryNames,
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Row(
                children: [
                  Expanded(
                    child: _SummaryCard(
                      label: 'Pemasukan Bulan Ini',
                      amount: currentMonth.income,
                      color: Colors.green,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SummaryCard(
                      label: 'Pengeluaran Bulan Ini',
                      amount: currentMonth.expense,
                      color: Colors.red,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SummaryCard(
                label: 'Cashflow Bersih',
                amount: currentMonth.income - currentMonth.expense,
                color: Colors.blueGrey,
              ),
              const SizedBox(height: 24),
              Text('6 Bulan Terakhir', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              SizedBox(height: 220, child: CashflowChart(data: monthly)),
              const SizedBox(height: 24),
              Text('Pengeluaran per Kategori (${DateFormatter.monthYear(now)})',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              if (expenseByCategory.isEmpty)
                const Text('Belum ada pengeluaran bulan ini.')
              else
                ...expenseByCategory.entries.map(
                  (entry) => Card(
                    child: ListTile(
                      title: Text(entry.key),
                      trailing: Text(CurrencyFormatter.format(entry.value)),
                    ),
                  ),
                ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => Center(child: Text('Gagal memuat laporan: $error')),
      ),
    );
  }

  double _sumForMonth(List<Transaction> transactions, DateTime month, TransactionType type) {
    return transactions
        .where((t) =>
            t.type == type && t.date.year == month.year && t.date.month == month.month)
        .fold<double>(0, (sum, t) => sum + t.amount);
  }

  Map<String, double> _groupExpenseByCategory(
    List<Transaction> transactions,
    DateTime month,
    Map<String, String> categoryNames,
  ) {
    final result = <String, double>{};
    for (final t in transactions) {
      if (t.type != TransactionType.expense) continue;
      if (t.date.year != month.year || t.date.month != month.month) continue;
      final label = categoryNames[t.categoryId] ?? 'Tanpa Kategori';
      result[label] = (result[label] ?? 0) + t.amount;
    }
    final sortedEntries = result.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {for (final e in sortedEntries) e.key: e.value};
  }

  Future<void> _exportToExcel(BuildContext context, WidgetRef ref) async {
    final transactions = await ref.read(transactionRepositoryProvider).watchAll().first;
    if (transactions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Belum ada transaksi untuk diexport.')),
      );
      return;
    }
    final file = await ExportService().exportTransactionsToExcel(transactions);
    await Share.shareXFiles([XFile(file.path)], text: 'Laporan Keuangan BMKG');
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.amount, required this.color});

  final String label;
  final double amount;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 6),
            Text(
              CurrencyFormatter.format(amount),
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
