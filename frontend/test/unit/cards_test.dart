import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/screens/cards_screen.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:flutter_test/flutter_test.dart';

Expense _e(double amount, DateTime d) =>
    Expense(date: d, category: 'Food', amount: amount, description: '', paymentMethod: 'UPI');

RegularPayment _r(String name, String every, DateTime start, {int done = 0, int? times, double amount = 100}) =>
    RegularPayment(
        id: name,
        name: name,
        category: 'Bills',
        paymentMethod: 'UPI',
        every: every,
        amount: amount,
        start: start,
        done: done,
        times: times);

void main() {
  final now = DateTime(2026, 12, 16, 15);

  test('dailySpend buckets by day, oldest first, and ignores days outside the window', () {
    final d = dailySpend([
      _e(50, DateTime(2026, 12, 16, 9)),
      _e(25, DateTime(2026, 12, 16, 22)),
      _e(10, DateTime(2026, 12, 14)),
      _e(999, DateTime(2026, 12, 10)), // too old for 3 days
      _e(999, DateTime(2026, 12, 17)), // tomorrow
    ], now, 3);
    expect(d, [10, 0, 75]);
    expect(runningTotal(d), [10, 10, 85]);
  });

  test('usualDay is the middle half of the days anything was spent', () {
    expect(usualDay([0, 10, 0, 20]), isNull); // too few days to say
    expect(usualDay([0, 10, 20, 30, 40, 0, 50, 60, 70]), (30.0, 60.0)); // nearest rank: 3rd and 6th of 7
  });

  test('nextPayment picks the soonest unfinished one, with the date before it', () {
    final rent = _r('Rent', 'month', DateTime(2026, 11, 5), done: 2); // next 5 Jan, before that 5 Dec
    final gym = _r('Gym', 'week', DateTime(2026, 12, 1), done: 3); // next 22 Dec
    final over = _r('Old EMI', 'month', DateTime(2026, 1, 1), done: 3, times: 3); // finished
    final n = nextPayment([rent, gym, over])!;
    expect([n.r.name, n.due, n.prev], ['Gym', DateTime(2026, 12, 22), DateTime(2026, 12, 15)]);
    expect(nextPayment([over]), isNull);
    expect(nextPayment([_r('Insurance', 'day', DateTime(2026, 12, 25), times: 1)])!.prev, isNull);
  });

  test('dueThisMonth adds what still comes due this month, from today', () {
    final list = [
      _r('Gym', 'week', DateTime(2026, 12, 1), done: 2, amount: 300), // 15th (not added yet, before today), 22nd, 29th
      _r('Rent', 'month', DateTime(2026, 12, 20), amount: 8000), // 20 Dec
      _r('Netflix', 'month', DateTime(2027, 1, 3), amount: 199), // January
      _r('EMI', 'week', DateTime(2026, 12, 23), times: 1, amount: 50), // once, 23 Dec
    ];
    expect(dueThisMonth(list, now), 300 + 300 + 8000 + 50);
  });
}
