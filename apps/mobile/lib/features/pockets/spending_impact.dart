import '../../core/money.dart';
import 'pockets_repository.dart';

enum ImpactTone { safe, overFree }

/// SCR-03 Spending Impact preview, computed locally on every keypad tap (NFR: <= 100 ms).
class SpendingImpact {
  const SpendingImpact({required this.tone, required this.freeAfterCents, this.goalName, this.goalMonth, this.goalShift = 0});
  final ImpactTone tone;

  /// Saldo Bebas Belanja after saving, in cents (negative = the spend reaches into Pocket/Goals money).
  final int freeAfterCents;

  /// Priority goal with an estimate; null when there is none to shift.
  final String? goalName;

  /// "Agu 2027": when the priority goal is reached after this spend.
  final String? goalMonth;

  /// Months the estimate moves (positive = later).
  final int goalShift;
}

/// [spendCents] is how much more this save takes out of Total Saldo Nyata (negative on an edit
/// that lowers an expense). A spend has to be saved again at the average monthly surplus, so the
/// priority goal moves by `ceil((remaining + spend) / surplus) - ceil(remaining / surplus)` months.
SpendingImpact spendingImpact({required int spendCents, required String freeBalance, required Pocket? priorityGoal, required String? monthlySurplus}) {
  final freeAfter = toCents(freeBalance) - spendCents;
  final tone = freeAfter < 0 ? ImpactTone.overFree : ImpactTone.safe;
  final g = priorityGoal;
  final est = g?.estimate;
  final surplus = monthlySurplus == null ? 0 : toCents(monthlySurplus);
  if (g == null || g.target == null || est?.status != EstimateStatus.estimated || est!.reachMonth == null || surplus <= 0) {
    return SpendingImpact(tone: tone, freeAfterCents: freeAfter);
  }
  final remaining = toCents(g.target!) - toCents(g.allocated);
  int months(int cents) => cents <= 0 ? 0 : (cents + surplus - 1) ~/ surplus;
  final shift = months(remaining + spendCents) - months(remaining);
  return SpendingImpact(
    tone: tone,
    freeAfterCents: freeAfter,
    goalName: g.name,
    goalMonth: formatMonth(est.reachMonth!, plusMonths: shift),
    goalShift: shift,
  );
}
