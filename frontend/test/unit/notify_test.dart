import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/lends.dart';
import 'package:expense_tracker/services/notify.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:flutter_test/flutter_test.dart';

RegularPayment _r(String name, String every, DateTime start, {int done = 0, int interval = 1, int? times}) =>
    RegularPayment(
        id: name,
        name: name,
        category: 'Bills',
        paymentMethod: 'UPI',
        every: every,
        amount: 8000,
        start: start,
        done: done,
        interval: interval,
        times: times);

void main() {
  final now = DateTime(2026, 12, 16, 12); // noon

  test('a payment is reminded at 9 am the day before, or on its day when that is already past', () {
    final plan = reminders(now, [_r('Rent', 'month', DateTime(2026, 12, 17), times: 2)], []);
    // for 17 Dec, 9 am on the 16th is already gone, so it reminds on the 17th; 17 Jan's is on 16 Jan
    expect(plan.map((r) => (r.at, r.title)), [
      (DateTime(2026, 12, 17, 9), 'Rent is due today'),
      (DateTime(2027, 1, 16, 9), 'Rent is due tomorrow'),
    ]);
    expect(plan.last.body, contains('every month · 0 of 2 done'));
    // due today and 9 am is gone: nothing left to remind
    expect(reminders(now, [_r('Rent', 'day', DateTime(2026, 12, 16), times: 1)], []), isEmpty);
  });

  test('a one-off later payment, weekly ones within 60 days, no daily pings', () {
    final plan = reminders(now, [
      _r('Insurance', 'day', DateTime(2026, 12, 25), times: 1),
      _r('Milk', 'day', DateTime(2026, 12, 1), done: 16),
      _r('Maid', 'week', DateTime(2026, 12, 20), interval: 2),
    ], []);
    expect(plan.map((r) => (r.title.split(' ').first, r.at)), [
      ('Maid', DateTime(2026, 12, 19, 9)),
      ('Insurance', DateTime(2026, 12, 24, 9)),
      ('Maid', DateTime(2027, 1, 2, 9)),
      ('Maid', DateTime(2027, 1, 16, 9)),
      ('Maid', DateTime(2027, 1, 30, 9)),
      ('Maid', DateTime(2027, 2, 13, 9)),
    ]);
  });

  test('cash is asked about once a day, at a random evening time that planning again never moves', () {
    final plan = cashChecks(now, []);
    expect([for (final r in plan) DateTime(r.at.year, r.at.month, r.at.day)],
        [for (var d = 16; d < 30; d++) DateTime(2026, 12, d)]); // 14 days, one each
    for (final r in plan) {
      expect(r.at.isBefore(DateTime(r.at.year, r.at.month, r.at.day, 17)), isFalse);
      expect(r.at.isAfter(DateTime(r.at.year, r.at.month, r.at.day, 21, 30)), isFalse);
    }
    expect({for (final r in plan) r.at.hour * 60 + r.at.minute}.length, greaterThan(9)); // really varies
    // planned again five minutes after today's: not a second one today, and tomorrow's stays put
    final later = cashChecks(plan.first.at.add(const Duration(minutes: 5)), []);
    expect(later.first.at, plan[1].at);
  });

  test('the cash question says what today already has in cash', () {
    Expense e(double amount, String method, DateTime date) =>
        Expense(category: 'Food', amount: amount, description: '', paymentMethod: method, date: date);
    final plan = cashChecks(now, [
      e(40, 'Cash', DateTime(2026, 12, 16, 9)),
      e(60, 'Cash', DateTime(2026, 12, 16)),
      e(500, 'UPI', DateTime(2026, 12, 16, 10)),
      e(900, 'Cash', DateTime(2026, 12, 15)),
    ]);
    expect(plan.first.body, contains('100.00 in cash so far'));
    expect(plan[1].body, startsWith('Tap to add it.'));
  });

  test('money lent is reminded on its day at 10 am, once', () {
    final lent = Lend(id: '1', person: 'Rahul', amount: 500, date: DateTime(2026, 12, 10, 18));
    expect(lent.remindOn, DateTime(2026, 12, 20, 10));
    final plan = reminders(now, [], [lent, Lend(id: '2', person: 'Old', amount: 1, date: DateTime(2026, 11, 1))]);
    expect(plan.single.title, contains('from Rahul'));
    expect(plan.single.at, DateTime(2026, 12, 20, 10));
  });

  test('lend save/load and the "Lent it?" payload', () {
    final l = Lend(id: '1', person: 'Asha', amount: 1250.5, date: DateTime(2026, 12, 1), remindAfter: 3);
    final back = Lend.fromJson(l.toJson());
    expect([back.person, back.amount, back.date, back.remindAfter], ['Asha', 1250.5, DateTime(2026, 12, 1), 3]);
    expect(lentPayload('Asha', 1250.5, DateTime(2026, 12, 1)), startsWith('lent?{'));
  });
}
