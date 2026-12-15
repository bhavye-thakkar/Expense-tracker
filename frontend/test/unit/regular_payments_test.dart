import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:flutter_test/flutter_test.dart';

RegularPayment _r(String every, DateTime start, {int done = 0}) => RegularPayment(
    id: '1', name: 'Rent', category: 'Bills', paymentMethod: 'UPI', every: every, amount: 8000, start: start, done: done);

void main() {
  test('monthly on the 31st lands on the last day of short months', () {
    final r = _r('month', DateTime(2026, 1, 31));
    expect([for (var n = 0; n < 4; n++) r.occurrence(n)],
        [DateTime(2026, 1, 31), DateTime(2026, 2, 28), DateTime(2026, 3, 31), DateTime(2026, 4, 30)]);
    expect(r.occurrence(11), DateTime(2026, 12, 31));
    expect(r.occurrence(12), DateTime(2027, 1, 31)); // across the year
  });

  test('weekly and daily step from the start date', () {
    expect(_r('week', DateTime(2026, 12, 28)).occurrence(1), DateTime(2027, 1, 4));
    expect(_r('day', DateTime(2026, 12, 31)).occurrence(1), DateTime(2027, 1, 1));
  });

  test('dueBy catches up missed days, skips ones already added, includes today', () {
    final r = _r('day', DateTime(2026, 12, 10), done: 1); // the 10th was added when it was made
    expect(r.dueBy(DateTime(2026, 12, 13, 9, 30)),
        [DateTime(2026, 12, 11), DateTime(2026, 12, 12), DateTime(2026, 12, 13)]);
    expect(r.copyWith(done: 4).dueBy(DateTime(2026, 12, 13, 23)), isEmpty);
    expect(_r('month', DateTime(2026, 12, 1), done: 1).dueBy(DateTime(2026, 12, 31)), isEmpty);
  });

  test('saved and loaded back unchanged', () {
    final r = _r('month', DateTime(2026, 12, 1), done: 3);
    final back = RegularPayment.fromJson(r.toJson());
    expect([back.name, back.every, back.amount, back.start, back.done, back.paymentMethod],
        [r.name, r.every, r.amount, r.start, r.done, r.paymentMethod]);
  });

  test('findDuplicate: same amount on the same day only', () {
    Expense e(double amount, DateTime d) =>
        Expense(date: d, category: 'Food', amount: amount, description: 'Chai', paymentMethod: 'UPI');
    final existing = [e(20, DateTime(2026, 12, 10, 8)), e(135, DateTime(2026, 12, 6, 19))];
    expect(findDuplicate(existing, 20, DateTime(2026, 12, 10, 21))?.description, 'Chai'); // different time, same day
    expect(findDuplicate(existing, 20, DateTime(2026, 12, 11)), isNull); // next day
    expect(findDuplicate(existing, 21, DateTime(2026, 12, 10)), isNull); // other amount
    expect(findDuplicate(existing, 135.0001, DateTime(2026, 12, 6)), isNotNull); // float noise
  });

  test('message says what was added and what was already there', () {
    expect(regularAddedMessage((added: 1, skipped: 0)), '🔁 Added 1 regular payment');
    expect(regularAddedMessage((added: 2, skipped: 1)), '🔁 Added 2 regular payments · 1 was already there');
  });
}
