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

  test('a payment is reminded at 9 am the day before; ones already past are skipped', () {
    final plan = reminders(now, [_r('Rent', 'month', DateTime(2026, 12, 17), times: 2)], []);
    // 17 Dec's 9 am reminder (16 Dec) is already gone; 17 Jan's is on 16 Jan.
    expect(plan.map((r) => r.at), [DateTime(2027, 1, 16, 9)]);
    expect(plan.single.title, 'Rent is due tomorrow');
    expect(plan.single.body, contains('every month · 0 of 2 done'));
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
