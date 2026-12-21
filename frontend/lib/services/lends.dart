import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/prefs.dart';

/// Money lent to someone, to take back: "Rahul, ₹500, lent 3 Dec, remind after 10 days".
class Lend {
  final String id, person;
  final String note; // "movie tickets"; '' when none
  final double amount;
  final DateTime date;
  final int remindAfter; // days after [date]

  const Lend(
      {required this.id,
      required this.person,
      required this.amount,
      required this.date,
      this.remindAfter = 10,
      this.note = ''});

  /// 10 am, [remindAfter] days after it was lent.
  DateTime get remindOn => DateTime(date.year, date.month, date.day + remindAfter, 10);

  Map<String, dynamic> toJson() => {
        'id': id, 'person': person, 'amount': amount, 'date': date.toIso8601String(), 'remind_after': remindAfter,
        'note': note,
      };

  factory Lend.fromJson(Map<String, dynamic> j) => Lend(
      id: j['id'],
      person: j['person'],
      amount: (j['amount'] as num).toDouble(),
      date: DateTime.parse(j['date']),
      remindAfter: j['remind_after'] ?? 10,
      note: j['note'] ?? '');
}

/// Money the user lent and hasn't got back yet.
// ponytail: kept on this phone (SharedPreferences) like regular payments and tags; got-back ones are just removed.
class Lends {
  static const _key = 'lends';
  static final list = ValueNotifier<List<Lend>>([]);

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    list.value = [for (final s in p.getStringList(_key) ?? <String>[]) Lend.fromJson(jsonDecode(s))];
  }

  static Future<void> _save(List<Lend> v) async {
    list.value = v;
    await (await SharedPreferences.getInstance()).setStringList(_key, [for (final l in v) jsonEncode(l.toJson())]);
  }

  static Future<void> add(Lend l) => _save([...list.value, l]);

  /// Saves an edited [l] in its place (by id), or adds it if it's new.
  static Future<void> put(Lend l) =>
      list.value.any((x) => x.id == l.id) ? _save([for (final x in list.value) x.id == l.id ? l : x]) : add(l);
  static Future<void> remove(String id) => _save([
        for (final l in list.value)
          if (l.id != id) l
      ]);
}

const _lentPrefix = 'lent?';

/// Notification payload for "Sent ₹500 to Rahul. Lent it?"; tapping it opens [addLend] filled in.
String lentPayload(String person, double amount, DateTime date) =>
    _lentPrefix + jsonEncode({'person': person, 'amount': amount, 'date': date.toIso8601String()});

/// Opens the lend form for a tapped "Lent it?" notification. False if [payload] is something else.
Future<bool> openLentPayload(BuildContext context, String payload) async {
  if (!payload.startsWith(_lentPrefix)) return false;
  final j = jsonDecode(payload.substring(_lentPrefix.length)) as Map<String, dynamic>;
  final l = await addLend(context,
      person: j['person'] as String, amount: (j['amount'] as num).toDouble(), date: DateTime.parse(j['date']));
  if (l != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('🔔 We\'ll remind you on ${DateFormat('d MMM').format(l.remindOn)} to take it back')));
  }
  return true;
}

/// "Money you lent" form, filled in ahead when it came from an SMS, or editing [lend]. Saves it and returns it,
/// or null if cancelled.
Future<Lend?> addLend(BuildContext context, {String person = '', double? amount, DateTime? date, Lend? lend}) async {
  person = lend?.person ?? person;
  amount = lend?.amount ?? amount;
  date = lend?.date ?? date;
  final who = TextEditingController(text: person);
  final much = TextEditingController(text: amount?.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '') ?? '');
  final days = TextEditingController(text: '${lend?.remindAfter ?? 10}');
  final note = TextEditingController(text: lend?.note ?? '');
  final form = GlobalKey<FormState>();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(lend == null ? 'Money you lent' : 'Edit money lent'),
      content: Form(
        key: form,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: who,
              autofocus: person.isEmpty,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Lent to'),
              validator: (v) => v!.trim().isEmpty ? 'Who did you lend it to?' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: much,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'Amount', prefixText: '${Prefs.currency.value} '),
              validator: (v) => (double.tryParse(v!.trim()) ?? 0) > 0 ? null : 'How much?',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: note,
              maxLength: 100,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'What for? (optional)', hintText: 'Movie tickets'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: days,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Remind me to take it back after', suffixText: 'days'),
              validator: (v) => (int.tryParse(v!.trim()) ?? 0) >= 1 ? null : '1 day or more',
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(ctx, true);
          },
          child: Text(lend == null ? 'Remind me' : 'Save'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  final l = Lend(
    id: lend?.id ?? '${DateTime.now().millisecondsSinceEpoch}',
    person: who.text.trim(),
    amount: double.parse(much.text.trim()),
    date: date ?? DateTime.now(),
    remindAfter: int.parse(days.text.trim()),
    note: note.text.trim(),
  );
  await Lends.put(l);
  return l;
}
