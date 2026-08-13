import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/router/app_routes.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../accounts/providers/account_providers.dart';
import '../../transactions/providers/transaction_providers.dart';
import '../../transactions/widgets/transaction_tile.dart';
import '../widgets/cashflow_summary_card.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totalBalanceAsync = ref.watch(totalBalanceProvider);
    final thisMonthAsync =
        ref.watch(transactionsByMonthProvider(DateTime(DateTime.now().year, DateTime.now().month)));
    final recentAsync = ref.watch(recentTransactionsProvider);

    final income = thisMonthAsync.value
            ?.where((t) => t.type == TransactionType.income)
            .fold<double>(0, (sum, t) => sum + t.amount) ??
        0;
    final expense = thisMonthAsync.value
            ?.where((t) => t.type == TransactionType.expense)
            .fold<double>(0, (sum, t) => sum + t.amount) ??
        0;

    return Scaffold(
      appBar: AppBar(title: const Text('BMKG'), automaticallyImplyLeading: false),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(totalBalanceProvider);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            CashflowSummaryCard(
              totalBalance: totalBalanceAsync.value ?? 0,
              monthlyIncome: income,
              monthlyExpense: expense,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: _QuickAction(
                    icon: Icons.document_scanner_outlined,
                    label: 'Scan Nota',
                    onTap: () => context.push(AppRoutes.scanReceipt),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _QuickAction(
                    icon: Icons.edit_note,
                    label: 'Input Manual',
                    onTap: () => context.push(AppRoutes.addTransaction),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _QuickAction(
                    icon: Icons.auto_awesome,
                    label: 'AI Rekomendasi',
                    onTap: () => context.push(AppRoutes.aiRecommendation),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Transaksi Terbaru', style: Theme.of(context).textTheme.titleMedium),
                TextButton(
                  onPressed: () => context.go(AppRoutes.transactions),
                  child: const Text('Lihat Semua'),
                ),
              ],
            ),
            recentAsync.when(
              data: (transactions) {
                if (transactions.isEmpty) {
                  return const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'Belum ada transaksi',
                  );
                }
                return Column(
                  children: [
                    for (final t in transactions) ...[
                      TransactionTile(transaction: t),
                      const SizedBox(height: 8),
                    ],
                  ],
                );
              },
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, stackTrace) => Text('Gagal memuat transaksi: $error'),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
