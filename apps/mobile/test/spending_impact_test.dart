import 'package:bmkg/core/money.dart';
import 'package:bmkg/features/pockets/pockets_repository.dart';
import 'package:bmkg/features/pockets/spending_impact.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  final laptop = Pocket.fromJson(laptopJson); // Rp 6.800.000 to go, Agu 2027
  SpendingImpact impact(int rupiah, {Pocket? goal, String? surplus = '860000.00', String free = '2350000.00'}) =>
      spendingImpact(spendCents: rupiah * 100, freeBalance: free, priorityGoal: goal ?? laptop, monthlySurplus: surplus);

  test('formatMonth labels and shifts Asia/Jakarta months', () {
    expect(formatMonth('2027-08'), 'Agu 2027');
    expect(formatMonth('2027-08', plusMonths: 3), 'Nov 2027');
    expect(formatMonth('2026-12', plusMonths: 1), 'Jan 2027');
    expect(formatMonth('2027-01', plusMonths: -1), 'Des 2026');
  });

  test('small spend: safe, goal month holds', () {
    final i = impact(45000);
    expect(i.tone, ImpactTone.safe);
    expect(i.freeAfterCents, toCents('2305000'));
    expect((i.goalName, i.goalMonth, i.goalShift), ('Laptop Baru', 'Agu 2027', 0));
  });

  test('spend past Saldo Bebas: over-free, the spend has to be saved again', () {
    final i = impact(2500000);
    expect(i.tone, ImpactTone.overFree);
    expect(i.freeAfterCents, -toCents('150000'));
    expect((i.goalMonth, i.goalShift), ('Nov 2027', 3)); // ceil(9,3 jt / 860 rb) = 11 vs 8
  });

  test('exactly Saldo Bebas is still safe; a lowered expense on edit moves the goal earlier', () {
    expect(impact(2350000).tone, ImpactTone.safe);
    final lowered = impact(-900000);
    expect(lowered.freeAfterCents, toCents('3250000'));
    expect(lowered.goalShift, -1);
    expect(lowered.goalMonth, 'Jul 2027');
  });

  test('no goal shift without a usable estimate or surplus (never divides by zero)', () {
    expect(impact(45000, surplus: null).goalName, isNull);
    expect(impact(45000, surplus: '0.00').goalName, isNull);
    expect(impact(45000, surplus: '-100000.00').goalName, isNull);
    final bali = Pocket.fromJson(pocketJson(3, 'Bali', allocated: '0', target: '5000000', est: estimate('insufficient')));
    expect(impact(45000, goal: bali).goalName, isNull);
    final none = spendingImpact(spendCents: 100, freeBalance: '0.00', priorityGoal: null, monthlySurplus: '1.00');
    expect((none.tone, none.goalName), (ImpactTone.overFree, null));
  });
}
