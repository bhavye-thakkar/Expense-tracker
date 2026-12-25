import 'dart:io';

import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/lends.dart';
import 'package:expense_tracker/services/notify.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:expense_tracker/utils/prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  const times = [(on: true, at: 14 * 60), (on: true, at: 19 * 60), (on: true, at: 21 * 60 + 30)];
  Expense paid(double amount, String method, DateTime date) =>
      Expense(category: 'Food', amount: amount, description: '', paymentMethod: method, date: date);

  test('every day at the picked times: cash twice, then the end of the day; today only what is still to come', () {
    final plan = dailyChecks(DateTime(2026, 12, 16, 15), times, []); // 3 pm: today's 2 pm one is gone
    expect(plan, hasLength(14 * 3 - 1));
    expect(plan.take(5).map((p) => (p.$1.at, p.$2)), [
      (DateTime(2026, 12, 16, 19), cashPayload),
      (DateTime(2026, 12, 16, 21, 30), null),
      (DateTime(2026, 12, 17, 14), cashPayload),
      (DateTime(2026, 12, 17, 19), cashPayload),
      (DateTime(2026, 12, 17, 21, 30), null),
    ]);
  });

  test('a changed time moves it, and one switched off is left out', () {
    final plan = dailyChecks(now, [(on: false, at: 14 * 60), (on: true, at: 20 * 60 + 5), (on: false, at: 0)], []);
    expect(plan.map((p) => p.$1.at), [for (var d = 16; d < 30; d++) DateTime(2026, 12, d, 20, 5)]);
  });

  test('they say what today already has', () {
    final plan = dailyChecks(now, times, [
      paid(40, 'Cash', DateTime(2026, 12, 16, 9)),
      paid(60, 'Cash', DateTime(2026, 12, 16)),
      paid(500, 'UPI', DateTime(2026, 12, 16, 10)),
      paid(900, 'Cash', DateTime(2026, 12, 15)),
    ]);
    expect(plan[0].$1.body, contains('100.00 in cash so far'));
    expect(plan[2].$1.body, contains('600.00 today in 3 payments'));
    expect(plan[3].$1.body, startsWith('Tap to add it.')); // tomorrow
    expect(plan[5].$1.body, startsWith('Tap to check'));
  });

  test('times are kept; the old "Daily cash check: Off" stays off', () async {
    SharedPreferences.setMockInitialValues({'cash_check': false});
    await Prefs.load();
    expect(Prefs.daily.value.map((d) => d.on), [false, false, true]);
    await Prefs.setDaily(1, (on: true, at: 20 * 60 + 5));
    Prefs.daily.value = times;
    await Prefs.load();
    expect(Prefs.daily.value, [(on: false, at: 14 * 60), (on: true, at: 20 * 60 + 5), (on: true, at: 21 * 60 + 30)]);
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

  test('a new plan never reuses the id of a reminder already shown, and ids fit 32 bits', () {
    List<int> plan(DateTime now) => reminderIds(dailyChecks(now, times, const []).map((r) => r.$1.at));
    final before = plan(DateTime(2026, 12, 13, 13));
    final shown = before.first; // the 2 pm one
    expect(plan(DateTime(2026, 12, 13, 14, 1)), isNot(contains(shown)));
    expect(before.toSet().length, before.length);
    expect(before.every((id) => id > 100000 && id < 1 << 31), isTrue);
    expect(reminderIds([now, now, now]).toSet().length, 3); // three bills due the same morning
  });

  test('every icon a notification names is kept in release builds, or Android drops the notification', () {
    final icons = RegExp(r"(?:icon: |AndroidInitializationSettings\()'(\w+)'")
        .allMatches(File('lib/services/notify.dart').readAsStringSync())
        .map((m) => m[1]!)
        .toSet();
    expect(icons, isNotEmpty);
    final kept = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    for (final i in icons) {
      expect(kept, contains('@drawable/$i"'));
    }
  });
}
