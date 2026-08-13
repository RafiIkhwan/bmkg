import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/utils/date_formatter.dart';

class MonthlyCashflow {
  const MonthlyCashflow({
    required this.month,
    required this.income,
    required this.expense,
  });

  final DateTime month;
  final double income;
  final double expense;
}

/// Bar chart pemasukan vs pengeluaran per bulan (default 6 bulan terakhir).
class CashflowChart extends StatelessWidget {
  const CashflowChart({super.key, required this.data});

  final List<MonthlyCashflow> data;

  @override
  Widget build(BuildContext context) {
    final highest = data.fold<double>(0, (max, d) {
      final localMax = d.income > d.expense ? d.income : d.expense;
      return localMax > max ? localMax : max;
    });

    return BarChart(
      BarChartData(
        maxY: highest == 0 ? 10 : highest * 1.2,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(enabled: true),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final index = value.toInt();
                if (index < 0 || index >= data.length) return const SizedBox.shrink();
                final label = DateFormatter.monthYear(data[index].month);
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(label.split(' ').first.substring(0, 3)),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < data.length; i++)
            BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: data[i].income,
                  color: AppColors.income,
                  width: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
                BarChartRodData(
                  toY: data[i].expense,
                  color: AppColors.expense,
                  width: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
