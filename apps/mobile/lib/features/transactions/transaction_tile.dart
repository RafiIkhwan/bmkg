import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/calendar.dart';
import '../../core/money.dart';
import '../../core/privacy.dart';
import '../../design_system/domain_cards.dart';
import '../../design_system/tokens.dart';
import '../accounts/accounts_repository.dart';
import 'transactions_repository.dart';

/// Title, category icon, kind, and amount sign for one transaction; used by list rows and the detail screen.
typedef TxnLook = ({String title, String categoryName, String? categoryIcon, BmkgTxKind kind, String prefix});

String accountName(List<Account> accounts, int? id) => accounts.where((a) => a.id == id).firstOrNull?.name ?? 'Dompet';

TxnLook txnLook(Txn t, List<Account> accounts, List<Category> categories) {
  final category = categories.where((k) => k.id == t.categoryId).firstOrNull;
  String label(String fallback) => [t.note?.trim(), t.merchant?.trim()].firstWhere((s) => s != null && s.isNotEmpty, orElse: () => null) ?? category?.name ?? fallback;
  return switch (t.type) {
    TxType.transfer => (
      title: '${accountName(accounts, t.accountId)} → ${accountName(accounts, t.destinationAccountId)}',
      categoryName: 'Transfer Internal',
      categoryIcon: null,
      kind: BmkgTxKind.transfer,
      prefix: '',
    ),
    TxType.income => (title: label('Pemasukan'), categoryName: category?.name ?? 'Pemasukan', categoryIcon: category?.icon ?? 'lainnya', kind: BmkgTxKind.income, prefix: '+'),
    TxType.expense => (title: label('Pengeluaran'), categoryName: category?.name ?? 'Pengeluaran', categoryIcon: category?.icon ?? 'lainnya', kind: BmkgTxKind.expense, prefix: '-'),
  };
}

/// Amount color by kind (`*-text` tokens, AA contrast).
Color txnColor(BmkgColors c, BmkgTxKind kind) => switch (kind) {
  BmkgTxKind.expense => c.expenseText,
  BmkgTxKind.income => c.incomeText,
  BmkgTxKind.transfer => c.transferText,
};

String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

/// History label: "Hari ini 12.30", "Kemarin", "28 Nov", or "28 Nov 2025" for another year.
String historyWhen(DateTime t, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final days = today.difference(DateUtils.dateOnly(t)).inDays;
  if (days == 0) return 'Hari ini ${hm(t)}';
  if (days == 1) return 'Kemarin';
  return t.year == today.year ? '${t.day} ${monthsShort[t.month - 1]}' : formatDate(t);
}

/// Single transaction row: category badge, 1-line ellipsized title, "Category · Wallet · time", colored amount.
/// Amount respects Hide Balance.
class TransactionTile extends ConsumerWidget {
  const TransactionTile({super.key, required this.txn, required this.accounts, required this.categories, required this.when, this.onTap, this.timeBelowAmount = false});
  final Txn txn;
  final List<Account> accounts;
  final List<Category> categories;

  /// Time label for the subtitle, e.g. from [historyWhen].
  final String when;
  final VoidCallback? onTap;

  /// Home "Transaksi Terakhir" card style (Figma): subtitle without time, time right-aligned below the amount, minus sign "−" (U+2212).
  final bool timeBelowAmount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = txn;
    final look = txnLook(t, accounts, categories);
    final hidden = ref.watch(hideBalanceProvider);
    final suffix = timeBelowAmount ? '' : ' · $when';
    final subtitle = t.type == TxType.transfer ? 'Transfer Internal$suffix' : '${look.categoryName} · ${accountName(accounts, t.accountId)}$suffix';
    final prefix = timeBelowAmount && look.prefix == '-' ? '−' : look.prefix;
    return BmkgTransactionTile(
      categoryIcon: look.categoryIcon,
      title: look.title,
      subtitle: subtitle,
      amountText: hidden ? maskedAmount : '$prefix${formatRupiah(t.amount)}',
      kind: look.kind,
      onTap: onTap,
      trailingCaption: timeBelowAmount ? when : null,
    );
  }
}
