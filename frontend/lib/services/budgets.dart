import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import 'api_service.dart';
import 'notify.dart';

/// This month's spend per budgeted category: (category, spent, limit), in the budgets' order.
List<(String, double, double)> budgetUse(Map<String, double> budgets, Iterable<Expense> expenses, DateTime now) {
  final spent = <String, double>{};
  for (final e in expenses) {
    if (e.date.year == now.year && e.date.month == now.month) spent[e.category] = (spent[e.category] ?? 0) + e.amount;
  }
  return [for (final MapEntry(key: c, value: limit) in budgets.entries) (c, spent[c] ?? 0, limit)];
}

/// The alert a budget is due: 100 once the limit is reached, 80 at 80% of it, else null.
int? budgetLevel(double spent, double limit) => spent >= limit ? 100 : spent >= limit * .8 ? 80 : null;

/// Monthly spending limits per category, with a phone alert at 80% and at 100%. Kept on the server (so another
/// phone gets them) with a copy here, for offline and for the alerts.
// ponytail: last change wins, whole map at a time; fine for one person's budgets.
class Budgets {
  static const _key = 'budgets', _alertsKey = 'budget_alerts', _unsentKey = 'budgets_unsent';
  static final map = ValueNotifier<Map<String, double>>({});

  static Future<void> load() async {
    final saved = jsonDecode((await SharedPreferences.getInstance()).getString(_key) ?? '{}') as Map<String, dynamic>;
    map.value = {for (final MapEntry(:key, :value) in saved.entries) key: (value as num).toDouble()};
  }

  /// Sets [category]'s monthly limit; null or 0 removes it.
  static Future<void> set(String category, double? limit) async {
    final v = {...map.value}..remove(category);
    if (limit != null && limit > 0) v[category] = limit;
    map.value = v;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(v));
    await _send(p);
  }

  /// Puts this phone's budgets on the server; offline, the next [sync] tries again.
  static Future<void> _send(SharedPreferences p) async {
    try {
      await ApiService().putBudgets(map.value);
      await p.setBool(_unsentKey, false);
    } catch (_) {
      await p.setBool(_unsentKey, true);
    }
  }

  /// Sends changes this phone couldn't send yet (and budgets set before the server kept them); otherwise takes
  /// the server's.
  static Future<void> sync() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_unsentKey) ?? map.value.isNotEmpty) return _send(p);
    try {
      final server = await ApiService().getBudgets();
      map.value = server;
      await p.setString(_key, jsonEncode(server));
      await p.setBool(_unsentKey, false);
    } catch (_) {/* offline: keep this phone's */}
  }

  /// Alerts once per category, level and month, e.g. "Food is at 80% of its budget".
  static Future<void> check(Iterable<Expense> expenses, DateTime now) async {
    if (map.value.isEmpty) return;
    final p = await SharedPreferences.getInstance(), month = DateFormat('yyyy-MM').format(now);
    final sent = {...?p.getStringList(_alertsKey)?.where((k) => k.startsWith(month))}; // last month's drop off
    for (final (c, spent, limit) in budgetUse(map.value, expenses, now)) {
      final level = budgetLevel(spent, limit);
      if (level == null || !sent.add('$month:$c:$level')) continue;
      await Notify.show('budget:$c', level == 100 ? '$c budget used up' : '$c is at 80% of its budget',
          '${money(spent)} of ${money(limit)} spent this month');
    }
    await p.setStringList(_alertsKey, sent.toList());
  }
}

/// A budget row tapped: set one, or Edit / Delete the one it has.
void openBudget(BuildContext context, String category) {
  final limit = Budgets.map.value[category];
  if (limit == null) {
    editBudget(context, category);
    return;
  }
  showEditDelete(context,
      title: '$category budget',
      subtitle: '${money(limit, decimals: 0)} a month',
      onEdit: () => editBudget(context, category),
      onDelete: () {
        Budgets.set(category, null);
        showUndo(context, '$category budget deleted', undo: () => Budgets.set(category, limit), commit: () async {});
      });
}

/// Asks for [category]'s monthly limit; empty removes it.
Future<void> editBudget(BuildContext context, String category) async {
  final c = TextEditingController(text: Budgets.map.value[category]?.toStringAsFixed(0) ?? '');
  final limit = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('$category budget'),
      content: TextField(
        controller: c,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
            prefixText: '${Prefs.currency.value} ',
            labelText: 'Per month',
            helperText: 'You get an alert at 80% and when it runs out. Empty: no budget.',
            helperMaxLines: 2),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ElevatedButton(onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.trim()) ?? 0), child: const Text('Save')),
      ],
    ),
  );
  if (limit != null) await Budgets.set(category, limit);
}
