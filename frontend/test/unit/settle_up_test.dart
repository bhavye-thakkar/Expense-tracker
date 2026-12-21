import 'package:expense_tracker/models/group_expense.dart';
import 'package:flutter_test/flutter_test.dart';

GroupExpense _e(int id, int paidBy, Map<int, (double, bool)> splits) => GroupExpense(
    id: id, groupId: 1, paidBy: paidBy, date: DateTime(2026, 12, 1), category: 'Food', amount: 0,
    description: '', splitType: 'equal',
    splits: [for (final MapEntry(key: u, value: (a, paid)) in splits.entries)
      ExpenseSplit(id: id * 10 + u, expenseId: id, userId: u, amount: a, paid: paid)]);

void main() {
  // 1 = me, 2 = Ravi, 3 = Meera
  final dinner = _e(1, 1, {1: (400, false), 2: (400, false), 3: (400, false)}); // I paid 1200
  final cab = _e(2, 2, {1: (133.33, false), 2: (133.33, false), 3: (133.34, false)}); // Ravi paid 400

  test('nets what each owes the other, ignoring third people', () {
    expect(owedBetween([dinner, cab], 1, 2), closeTo(266.67, .001)); // Ravi owes me 400, I owe him 133.33
    expect(owedBetween([dinner, cab], 2, 1), closeTo(-266.67, .001));
    expect(owedBetween([dinner, cab], 1, 3), 400); // Meera's cab share is Ravi's, not mine
  });

  test('shares paid back no longer count', () {
    final settled = _e(1, 1, {1: (400, false), 2: (400, true), 3: (400, false)});
    expect(owedBetween([settled, cab], 1, 2), closeTo(-133.33, .001)); // now I owe Ravi for the cab
    expect(owedBetween([], 1, 2), 0);
  });
}
