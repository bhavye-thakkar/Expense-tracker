import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/budgets.dart';
import 'package:flutter_test/flutter_test.dart';

Expense _e(String category, double amount, DateTime date) =>
    Expense(category: category, amount: amount, description: '', paymentMethod: 'UPI', date: date);

void main() {
  test('counts only this month, per budgeted category', () {
    final now = DateTime(2026, 12, 17);
    final use = budgetUse({'Food': 1000, 'Bills': 500}, [
      _e('Food', 300, DateTime(2026, 12, 1)),
      _e('Food', 200, DateTime(2026, 12, 16, 23)),
      _e('Food', 999, DateTime(2026, 11, 30)), // last month
      _e('Food', 999, DateTime(2025, 12, 5)), // same month, last year
      _e('Shopping', 50, DateTime(2026, 12, 2)), // no budget
    ], now);
    expect(use, [('Food', 500.0, 1000.0), ('Bills', 0.0, 500.0)]);
  });

  test('alerts at 80% and when the limit is reached', () {
    expect(budgetLevel(799, 1000), isNull);
    expect(budgetLevel(800, 1000), 80);
    expect(budgetLevel(999.99, 1000), 80);
    expect(budgetLevel(1000, 1000), 100);
    expect(budgetLevel(5000, 1000), 100);
  });
}
