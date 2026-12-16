import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';
import 'api_service.dart';

/// Expenses added by a regular payment start with this, so the SMS import can tell them apart.
const regularMark = '🔁 ';

/// How often a regular payment repeats, as shown on the Add screen. Custom: every N days/weeks/months.
const repeatChoices = ['Just once', 'Every day', 'Every week', 'Every month', 'Custom'];

/// "Rent, ₹8,000, every month from 1 Dec". [done] counts the times it has been added so far.
class RegularPayment {
  final String id, name, category, paymentMethod, every; // every: 'day' | 'week' | 'month'
  final double amount;
  final DateTime start;
  final int done;

  /// Every [interval] days / weeks / months: 2 with 'week' is every other week.
  final int interval;

  /// Stops after this many: 12 for a year of EMIs, 1 for a one-off payment on a later date. null: no end.
  final int? times;

  /// Monthly: the date it falls on (31 = the last day of shorter months). null: [start]'s date.
  final int? onDay;

  const RegularPayment({
    required this.id,
    required this.name,
    required this.category,
    required this.paymentMethod,
    required this.every,
    required this.amount,
    required this.start,
    this.done = 0,
    this.interval = 1,
    this.times,
    this.onDay,
  });

  /// The n-th date it's due (0 = [start]). Monthly on the 31st falls on the last day of shorter months.
  DateTime occurrence(int n) {
    final k = n * interval;
    return switch (every) {
      'day' => DateTime(start.year, start.month, start.day + k),
      'week' => DateTime(start.year, start.month, start.day + 7 * k),
      _ => DateTime(start.year, start.month + k, min(onDay ?? start.day, DateTime(start.year, start.month + k + 1, 0).day)),
    };
  }

  DateTime get next => occurrence(done);

  /// Added as many times as it should be: take it off the list.
  bool get finished => times != null && done >= times!;

  /// Dates that have come due by [today] and haven't been added yet, oldest first.
  List<DateTime> dueBy(DateTime today) {
    final end = DateTime(today.year, today.month, today.day);
    return [for (var n = done; (times == null || n < times!) && !occurrence(n).isAfter(end); n++) occurrence(n)];
  }

  /// "once", "every month", "every 2 weeks · 3 of 12 done".
  String get label {
    if (times == 1) return 'once';
    final how = 'every ${interval == 1 ? every : '$interval ${every}s'}';
    return times == null ? how : '$how · $done of $times done';
  }

  RegularPayment copyWith({int? done}) => RegularPayment(
      id: id, name: name, category: category, paymentMethod: paymentMethod, every: every,
      amount: amount, start: start, done: done ?? this.done, interval: interval, times: times, onDay: onDay);

  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'category': category, 'payment_method': paymentMethod, 'every': every,
        'amount': amount, 'start': start.toIso8601String(), 'done': done, 'interval': interval, 'times': times,
        'on_day': onDay,
      };

  factory RegularPayment.fromJson(Map<String, dynamic> j) => RegularPayment(
        id: j['id'], name: j['name'], category: j['category'], paymentMethod: j['payment_method'],
        every: j['every'], amount: (j['amount'] as num).toDouble(), start: DateTime.parse(j['start']),
        done: j['done'] ?? 0, interval: j['interval'] ?? 1, times: j['times'], onDay: j['on_day'],
      );
}

/// The scheduled payment that comes next, with its date and the one before it (for the progress bar).
({RegularPayment r, DateTime due, DateTime? prev})? nextPayment(List<RegularPayment> list) {
  ({RegularPayment r, DateTime due, DateTime? prev})? best;
  for (final r in list) {
    if (r.finished) continue;
    if (best == null || r.next.isBefore(best.due)) {
      best = (r: r, due: r.next, prev: r.done > 0 ? r.occurrence(r.done - 1) : null);
    }
  }
  return best;
}

/// The first [weekday] (1 Monday … 7 Sunday) on or after [from]'s day.
DateTime nextWeekday(DateTime from, int weekday) =>
    DateTime(from.year, from.month, from.day + (weekday - from.weekday + 7) % 7);

/// The first date [day] of a month on or after [from]'s day; 31 is the last day of shorter months.
DateTime nextMonthDay(DateTime from, int day) {
  DateTime at(int y, int m) => DateTime(y, m, min(day, DateTime(y, m + 1, 0).day));
  final today = DateTime(from.year, from.month, from.day), here = at(today.year, today.month);
  return here.isBefore(today) ? at(today.year, today.month + 1) : here;
}

/// The user's regular payments.
// ponytail: kept on this phone (SharedPreferences); move to the backend if the app is used on two devices.
class RegularPayments {
  static const _key = 'regular_payments';
  static final list = ValueNotifier<List<RegularPayment>>([]);

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    list.value = [for (final s in p.getStringList(_key) ?? <String>[]) RegularPayment.fromJson(jsonDecode(s))];
  }

  static Future<void> _save(List<RegularPayment> v) async {
    list.value = v;
    await (await SharedPreferences.getInstance()).setStringList(_key, [for (final r in v) jsonEncode(r.toJson())]);
  }

  static Future<void> add(RegularPayment r) => _save([...list.value, r]);
  static Future<void> remove(String id) => _save([for (final r in list.value) if (r.id != id) r]);
  static Future<void> _update(RegularPayment r) => _save([for (final x in list.value) x.id == r.id ? r : x]);
}

bool _running = false;

/// Adds every regular payment that has come due, catching up on days the app wasn't opened. A date that
/// already has an expense of the same amount (say the SMS import added it) is skipped, not added twice.
Future<({int added, int skipped})> addDueRegularPayments() async {
  if (_running || RegularPayments.list.value.isEmpty) return (added: 0, skipped: 0);
  _running = true;
  var added = 0, skipped = 0;
  try {
    final api = ApiService();
    final existing = await api.getExpenses();
    for (var r in RegularPayments.list.value) {
      for (final day in r.dueBy(DateTime.now())) {
        if (findDuplicate(existing, r.amount, day) != null) {
          skipped++;
        } else {
          existing.add(await api.createExpense(Expense(
              date: day, category: r.category, amount: r.amount, description: '$regularMark${r.name}',
              paymentMethod: r.paymentMethod)));
          added++;
        }
        r = r.copyWith(done: r.done + 1);
        await RegularPayments._update(r); // after each one, so a crash midway can't add it twice
      }
      if (r.finished) await RegularPayments.remove(r.id);
    }
  } catch (_) {/* offline or logged out: what's left is added next time */} finally {
    _running = false;
  }
  return (added: added, skipped: skipped);
}

/// "🔁 Added 2 regular payments" (+ "· 1 was already there").
String regularAddedMessage(({int added, int skipped}) r) =>
    '🔁 Added ${r.added} regular ${r.added == 1 ? 'payment' : 'payments'}'
    '${r.skipped > 0 ? ' · ${r.skipped} ${r.skipped == 1 ? 'was' : 'were'} already there' : ''}';
