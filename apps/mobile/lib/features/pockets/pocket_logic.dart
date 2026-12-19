import '../../core/money.dart';
import 'pockets_repository.dart';

/// Pure pocket helpers: no widget/Riverpod, all money in integer cents.

/// Sequential auto-split: fill each cap in order until [totalCents] runs out.
List<int> splitAllocation(int totalCents, List<int> capsCents) {
  var remaining = totalCents < 0 ? 0 : totalCents;
  return [
    for (final cap in capsCents)
      () {
        final take = remaining <= 0 || cap <= 0 ? 0 : (remaining < cap ? remaining : cap);
        remaining -= take;
        return take;
      }(),
  ];
}

/// Add [months] calendar months, clamping the day to the target month (31 Jan + 1 = 28/29 Feb).
DateTime addMonthsClamped(DateTime date, int months) {
  final index = date.year * 12 + (date.month - 1) + months;
  final year = index ~/ 12;
  final month = index % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, date.day < lastDay ? date.day : lastDay);
}

/// Auto target date from monthly target. [tooSmall] when it needs > 1200 months.
({DateTime? date, int months, bool tooSmall}) autoTargetDate({
  required int targetCents,
  required int allocatedCents,
  required int monthlyCents,
  required DateTime today,
}) {
  final remaining = targetCents - allocatedCents;
  final months = remaining <= 0 ? 0 : (remaining + monthlyCents - 1) ~/ monthlyCents;
  if (months > 1200) return (date: null, months: months, tooSmall: true);
  return (date: addMonthsClamped(today, months), months: months, tooSmall: false);
}

/// Live monthly need for the surplus alert, in cents; null when there is no need.
int? requiredMonthlyCents({required int remainingCents, int monthlyTargetCents = 0, DateTime? targetDate, required DateTime today}) {
  if (monthlyTargetCents > 0) return monthlyTargetCents;
  if (targetDate == null || remainingCents <= 0) return null;
  final diff = (targetDate.year - today.year) * 12 + targetDate.month - today.month;
  final months = diff < 1 ? 1 : diff;
  // ceil(remaining / months), then rounded up to whole Rupiah (backend requiredMonthly).
  final perMonth = (remainingCents + months - 1) ~/ months;
  return ((perMonth + 99) ~/ 100) * 100;
}

/// Estimate copy, 3 conditions. Null = show nothing.
String? estimateText(GoalEstimate? estimate) {
  final e = estimate;
  if (e == null) return null;
  return switch (e.status) {
    EstimateStatus.reached => null,
    EstimateStatus.noData => null,
    EstimateStatus.insufficient => 'Target per Bulan terlalu kecil untuk memperkirakan tanggal tercapai. Naikkan Target per Bulan.',
    EstimateStatus.estimated => switch (e.basis) {
      'monthlyTarget' => e.reachMonth == null ? null : 'Estimasi tercapai ${formatMonth(e.reachMonth!)}',
      'targetDate' => (e.months ?? 0) <= 0 ? 'Target tercapai bulan ini' : 'Target tercapai ${e.months} bulan lagi',
      _ => e.reachMonth == null ? null : 'Estimasi tercapai ${formatMonth(e.reachMonth!)}',
    },
  };
}

enum PocketTab { pocket, goal }

enum PocketSubTab { active, completed, archived }

/// Which sub-tab a pocket belongs to; legacy completed pockets stay under active pockets.
PocketSubTab subTabOf(Pocket p) => switch (p.status) {
  PocketStatus.active => PocketSubTab.active,
  PocketStatus.archived => PocketSubTab.archived,
  PocketStatus.completed => p.kind == PocketKind.pocket ? PocketSubTab.active : PocketSubTab.completed,
};

List<Pocket> pocketsFor(List<Pocket> all, PocketTab tab, PocketSubTab sub) =>
    all.where((p) => (tab == PocketTab.pocket ? p.kind == PocketKind.pocket : p.kind == PocketKind.goal) && subTabOf(p) == sub).toList();

int badgeCountFor(List<Pocket> all, PocketTab tab, PocketSubTab sub) => pocketsFor(all, tab, sub).length;
