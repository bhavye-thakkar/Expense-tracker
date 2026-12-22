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

  /// Ids of the expenses it has added, so stopping it can delete them too. Empty for ones from before this was kept.
  final List<int> added;

  /// Tags picked by hand, put on every payment it adds.
  final List<String> tags;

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
    this.added = const [],
    this.tags = const [],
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

  RegularPayment copyWith({int? done, List<int>? added}) => RegularPayment(
      id: id, name: name, category: category, paymentMethod: paymentMethod, every: every, amount: amount,
      start: start, done: done ?? this.done, interval: interval, times: times, onDay: onDay, added: added ?? this.added,
      tags: tags);

  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'category': category, 'payment_method': paymentMethod, 'every': every,
        'amount': amount, 'start': start.toIso8601String(), 'done': done, 'interval': interval, 'times': times,
        'on_day': onDay, 'added': added, 'tags': tags,
      };

  factory RegularPayment.fromJson(Map<String, dynamic> j) => RegularPayment(
        id: j['id'], name: j['name'], category: j['category'], paymentMethod: j['payment_method'],
        every: j['every'], amount: (j['amount'] as num).toDouble(), start: DateTime.parse(j['start']),
        done: j['done'] ?? 0, interval: j['interval'] ?? 1, times: j['times'], onDay: j['on_day'],
        added: List<int>.from(j['added'] ?? const []), tags: List<String>.from(j['tags'] ?? const []),
      );
}

/// The expenses [r] added, among [expenses]: by the ids it kept. One from before ids were kept is matched by
/// what it wrote on them ("🔁 Netflix", its category); renamed since, its older ones aren't found.
List<Expense> addedBy(RegularPayment r, Iterable<Expense> expenses) {
  if (r.added.isNotEmpty) return [for (final e in expenses) if (r.added.contains(e.id)) e];
  return [
    for (final e in expenses)
      if (e.description == '$regularMark${r.name}' && e.category == r.category) e
  ];
}

/// [old] after the user edited it on the Add screen. [from] is the date they picked for its next payment and
/// [timesLeft] how many more payments there are to be (null: no end; 1 for a one-off). The other named values
/// are the form's as they are. Returns what to save in its place.
RegularPayment rescheduled(RegularPayment old,
    {required String name,
    required String category,
    required String paymentMethod,
    required double amount,
    required DateTime from,
    required String every,
    required int interval,
    int? onDay,
    int? timesLeft,
    List<String> tags = const []}) {
  // ponytail: counts again from the picked date. occurrence(0) is the next payment and nothing before it comes
  // due again, so an edit can't re-add old payments; "how many more" becomes the new total, so "3 of 12 done"
  // reads "0 of 9" after an edit. A date in the past catches up from there on the next open (same-day,
  // same-amount payments already there are skipped, as always).
  return RegularPayment(
      id: old.id, // replaced in place
      name: name,
      category: category,
      paymentMethod: paymentMethod,
      every: every,
      amount: amount,
      start: from,
      interval: interval,
      onDay: onDay,
      times: timesLeft,
      added: old.added, // its past payments stay its own, for Delete to find
      tags: tags);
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
  static Future<void> replace(RegularPayment r) => _update(r);
  static Future<void> remove(String id) => _save([for (final r in list.value) if (r.id != id) r]);
  static Future<void> _update(RegularPayment r) => _save([for (final x in list.value) x.id == r.id ? r : x]);
}

bool _running = false;

/// Adds every regular payment that has come due, catching up on days the app wasn't opened. A date that
/// already has an expense of the same amount (say the SMS import added it) is skipped, not added twice. Each
/// expense stands in for one payment only, and never one another schedule added: ₹500 cash and ₹500 UPI due
/// on the same day are both added.
Future<({int added, int skipped})> addDueRegularPayments() async {
  if (_running || RegularPayments.list.value.isEmpty) return (added: 0, skipped: 0);
  _running = true;
  var added = 0, skipped = 0;
  try {
    final api = ApiService();
    final all = await api.getExpenses();
    final scheduled = {for (final r in RegularPayments.list.value) ...r.added};
    final existing = [for (final e in all) if (!scheduled.contains(e.id)) e];
    for (var r in RegularPayments.list.value) {
      for (final day in r.dueBy(DateTime.now())) {
        if (!RegularPayments.list.value.contains(r)) break; // edited or deleted while this was adding
        int? id; // a day already there (say from SMS) isn't this payment's to delete later
        final there = findDuplicate(existing, r.amount, day);
        if (there != null) {
          existing.remove(there);
          skipped++;
        } else {
          final e = await api.createExpense(Expense(
              date: day, category: r.category, amount: r.amount, description: '$regularMark${r.name}',
              paymentMethod: r.paymentMethod, tags: r.tags));
          id = e.id;
          added++;
        }
        r = r.copyWith(done: r.done + 1, added: id == null ? null : [...r.added, id]);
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
