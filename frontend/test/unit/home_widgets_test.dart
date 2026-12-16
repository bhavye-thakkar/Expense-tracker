import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/home_widgets.dart';
import 'package:expense_tracker/utils/prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Expense _e(double amount, DateTime d) =>
    Expense(date: d, category: 'Food', amount: amount, description: '', paymentMethod: 'UPI');

void main() {
  test('spending widget: this month, today, and the same days of last month', () async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load(); // ₹
    final now = DateTime(2026, 12, 16, 15);
    final v = HomeWidgets.spendValues([
      _e(100, DateTime(2026, 12, 16, 9)), // today
      _e(400, DateTime(2026, 12, 2)),
      _e(300, DateTime(2026, 11, 10)), // last month, by the 16th
      _e(999, DateTime(2026, 11, 20)), // last month, after the 16th: not counted
    ], now);
    expect(v, {'month': '₹500', 'today': '₹100', 'vs': '+₹200 vs last month'});
    expect(HomeWidgets.spendValues([], now), {'month': '₹0', 'today': '₹0', 'vs': 'Same as last month'});
  });
}
