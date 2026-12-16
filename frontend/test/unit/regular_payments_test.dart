import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:flutter_test/flutter_test.dart';

RegularPayment _r(String every, DateTime start, {int done = 0, int interval = 1, int? times}) => RegularPayment(
    id: '1', name: 'Rent', category: 'Bills', paymentMethod: 'UPI', every: every, amount: 8000, start: start,
    done: done, interval: interval, times: times);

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

  test('custom interval: every 2 weeks, every 3 months', () {
    expect(_r('week', DateTime(2026, 12, 16), interval: 2).occurrence(1), DateTime(2026, 12, 30));
    final q = _r('month', DateTime(2026, 11, 30), interval: 3);
    expect([q.occurrence(1), q.occurrence(2)], [DateTime(2027, 2, 28), DateTime(2027, 5, 30)]);
    expect(_r('day', DateTime(2026, 12, 1), interval: 10, done: 1).dueBy(DateTime(2026, 12, 25)),
        [DateTime(2026, 12, 11), DateTime(2026, 12, 21)]);
  });

  test('times: stops after the last one, a one-off waits for its day', () {
    final emi = _r('month', DateTime(2026, 1, 5), times: 3);
    expect(emi.dueBy(DateTime(2026, 12, 31)), [DateTime(2026, 1, 5), DateTime(2026, 2, 5), DateTime(2026, 3, 5)]);
    expect(emi.copyWith(done: 2).finished, isFalse);
    expect(emi.copyWith(done: 3).finished, isTrue);
    expect(emi.copyWith(done: 3).dueBy(DateTime(2027, 6, 1)), isEmpty);

    final once = _r('day', DateTime(2026, 12, 25), times: 1);
    expect(once.dueBy(DateTime(2026, 12, 24, 23)), isEmpty); // not yet
    expect(once.dueBy(DateTime(2026, 12, 26)), [DateTime(2026, 12, 25)]); // once, not twice
  });

  test('label and save/load keep interval and times', () {
    expect(_r('month', DateTime(2026, 1, 1)).label, 'every month');
    expect(_r('week', DateTime(2026, 1, 1), interval: 2, times: 12, done: 3).label, 'every 2 weeks · 3 of 12 done');
    expect(_r('day', DateTime(2026, 1, 1), times: 1).label, 'once');
    final back = RegularPayment.fromJson(_r('week', DateTime(2026, 1, 1), interval: 2, times: 6).toJson());
    expect([back.interval, back.times], [2, 6]);
    final old = Map<String, dynamic>.from(_r('week', DateTime(2026, 1, 1)).toJson())..remove('interval')..remove('times');
    expect([RegularPayment.fromJson(old).interval, RegularPayment.fromJson(old).times], [1, null]); // saved before this
  });

  test('pick a weekday or a date of the month', () {
    final wed = DateTime(2026, 12, 16, 15); // a Wednesday
    expect(nextWeekday(wed, DateTime.wednesday), DateTime(2026, 12, 16)); // today counts
    expect(nextWeekday(wed, DateTime.monday), DateTime(2026, 12, 21));
    expect(nextWeekday(wed, DateTime.sunday), DateTime(2026, 12, 20));
    expect(nextMonthDay(wed, 20), DateTime(2026, 12, 20));
    expect(nextMonthDay(wed, 5), DateTime(2027, 1, 5)); // gone this month
    expect(nextMonthDay(DateTime(2027, 2, 10), 31), DateTime(2027, 2, 28));
  });

  test('a monthly payment on the 31st stays on month ends, also after a short month', () {
    final r = RegularPayment(
        id: '1', name: 'Rent', category: 'Bills', paymentMethod: 'UPI', every: 'month', amount: 8000,
        start: DateTime(2027, 2, 28), onDay: 31);
    expect([for (var n = 0; n < 3; n++) r.occurrence(n)],
        [DateTime(2027, 2, 28), DateTime(2027, 3, 31), DateTime(2027, 4, 30)]);
    expect(RegularPayment.fromJson(r.toJson()).onDay, 31);
  });
}
