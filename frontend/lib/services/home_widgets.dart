import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';
import '../utils/prefs.dart';
import 'regular_payments.dart';

/// Feeds the Android home-screen widgets (Widgets.kt): each reads its JSON from this app's SharedPreferences, so
/// they keep the last values with the app closed. Only what a widget shows is written: no card or account numbers.
// ponytail: values are written when the app has them (home loads, fuel tile loads, payments change); a widget
// doesn't fetch on its own, so with the app unopened for days it shows those days-old values (the fuel one dates them).
class HomeWidgets {
  static const _channel = MethodChannel('spendscape/native');

  static Future<void> _put(String key, Map<String, Object?>? value) async {
    if (kIsWeb || !Platform.isAndroid) return;
    final p = await SharedPreferences.getInstance();
    value == null ? await p.remove(key) : await p.setString(key, jsonEncode(value));
    try {
      await _channel.invokeMethod('updateWidgets');
    } catch (_) {/* no widget code here: nothing to redraw */}
  }

  /// What the spending widget shows: this month, today, and against the same days of last month.
  static Map<String, String> spendValues(Iterable<Expense> es, DateTime now) {
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    bool sameMonth(DateTime a, DateTime b) => a.year == b.year && a.month == b.month;
    double sum(Iterable<Expense> xs) => xs.fold(0.0, (s, e) => s + e.amount);
    final last = DateTime(now.year, now.month - 1);
    final month = sum(es.where((e) => sameMonth(e.date, now)));
    final change = month - sum(es.where((e) => sameMonth(e.date, last) && e.date.day <= now.day));
    return {
      'month': money(month, decimals: 0),
      'today': money(sum(es.where((e) => sameDay(e.date, now))), decimals: 0),
      'vs': change == 0
          ? 'Same as last month'
          : '${change < 0 ? '−' : '+'}${money(change.abs(), decimals: 0)} vs last month',
    };
  }

  static Future<void> spend(Iterable<Expense> es, DateTime now) => _put('widget_spend', spendValues(es, now));

  /// Keeps the next-payment widget on the soonest scheduled payment as payments are added, paid or stopped.
  static void watchPayments() {
    void push() {
      final next = nextPayment(RegularPayments.list.value);
      _put('widget_next', next == null ? null : {
        'name': next.r.name,
        'amount': money(next.r.amount, decimals: 0),
        'due': next.due.millisecondsSinceEpoch,
      });
    }

    RegularPayments.list.addListener(push);
    push();
  }

  /// Today's fuel prices, as the Cards tab's fuel tile loaded them.
  static Future<void> fuel(Map<String, dynamic> p) => _put('widget_fuel', {
        'city': p['city'],
        'date': p['date'],
        for (final kind in const ['petrol', 'diesel', 'cng'])
          kind: p[kind] == null ? '—' : money((p[kind] as num).toDouble()),
      });
}
