import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';

class TransactionTile extends StatelessWidget {
  const TransactionTile({super.key, required this.transaction});

  final Transaction transaction;

  @override
  Widget build(BuildContext context) {
    final isExpense = transaction.type == TransactionType.expense;
    final amountColor = isExpense ? AppColors.expense : AppColors.income;
    final sign = isExpense ? '-' : '+';

    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: amountColor.withOpacity(0.12),
          child: Icon(
            isExpense ? Icons.arrow_upward : Icons.arrow_downward,
            color: amountColor,
          ),
        ),
        title: Text(transaction.merchantName ?? transaction.note ?? 'Transaksi'),
        subtitle: Text(
          '${DateFormatter.dayMonthYear(transaction.date)} · ${_sourceLabel(transaction.source)}',
        ),
        trailing: Text(
          '$sign${CurrencyFormatter.format(transaction.amount)}',
          style: TextStyle(color: amountColor, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  String _sourceLabel(TransactionSource source) {
    switch (source) {
      case TransactionSource.manual:
        return 'Manual';
      case TransactionSource.receiptScan:
        return 'Scan Nota';
      case TransactionSource.notificationAuto:
        return 'Notifikasi Otomatis';
    }
  }
}
