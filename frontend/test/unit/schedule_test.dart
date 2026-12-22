import 'dart:convert';

import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/screens/add_expense_screen.dart';
import 'package:expense_tracker/services/api_service.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.now(), _today = DateTime(_now.year, _now.month, _now.day);

RegularPayment _r(String id, String name, double amount, String method, {List<String> tags = const []}) =>
    RegularPayment(
        id: id, name: name, category: 'Bills', paymentMethod: method, every: 'month', amount: amount,
        start: _today, tags: tags);

/// Runs [body] against a pretend server holding [saved]; what the app adds or deletes changes [saved].
Future<T> _withServer<T>(List<Map<String, dynamic>> saved, Future<T> Function() body) {
  var id = 100;
  return http.runWithClient(body, () => MockClient((req) async {
        if (req.url.path == '/token/refresh') return http.Response('{}', 500);
        if (req.method == 'POST') {
          saved.add({...jsonDecode(req.body) as Map<String, dynamic>, 'id': ++id, 'user_id': 1});
          return http.Response.bytes(utf8.encode(jsonEncode(saved.last)), 200);
        }
        return http.Response.bytes(utf8.encode(jsonEncode(saved)), 200);
      }));
}

void main() {
  Future<void> start(List<RegularPayment> schedules) async {
    SharedPreferences.setMockInitialValues({
      'auth_token': 't',
      'token_type': 'bearer',
      'regular_payments': [for (final r in schedules) jsonEncode(r.toJson())],
    });
    await RegularPayments.load();
    await ApiService().init();
  }

  test('two payments of the same amount on one day are both added, with their tags, and only once', () async {
    final saved = <Map<String, dynamic>>[];
    await _withServer(saved, () async {
      await start([_r('a', 'Rent', 500, 'Cash', tags: ['Flat']), _r('b', 'Rent', 500, 'UPI', tags: ['Flat'])]);
      expect(await addDueRegularPayments(), (added: 2, skipped: 0));
      expect([for (final e in saved) '${e['payment_method']} ${e['tags']}'], ['Cash [Flat]', 'UPI [Flat]']);
      expect([for (final r in RegularPayments.list.value) '${r.done} ${r.added}'], ['1 [101]', '1 [102]']);
      expect(await addDueRegularPayments(), (added: 0, skipped: 0));
    });
  });

  test('one bank text stands in for one payment, not for every one of that amount', () async {
    final sms = <String, dynamic>{
      'id': 1, 'user_id': 1, 'date': _today.toIso8601String(), 'category': 'Bills', 'amount': 500,
      'description': 'Landlord', 'payment_method': 'UPI', 'tags': [],
    };
    final saved = [sms];
    await _withServer(saved, () async {
      await start([_r('a', 'Rent', 500, 'UPI'), _r('b', 'Maid', 500, 'Cash')]);
      expect(await addDueRegularPayments(), (added: 1, skipped: 1));
      expect(saved.last['description'], '🔁 Maid');
    });
  });

  test('a payment another schedule added on an earlier run is not mistaken for this one', () async {
    final saved = [
      <String, dynamic>{
        'id': 7, 'user_id': 1, 'date': _today.toIso8601String(), 'category': 'Bills', 'amount': 500,
        'description': '🔁 Rent', 'payment_method': 'Cash', 'tags': [],
      }
    ];
    await _withServer(saved, () async {
      await start([_r('a', 'Rent', 500, 'Cash').copyWith(done: 1, added: [7]), _r('b', 'Rent', 500, 'UPI')]);
      expect(await addDueRegularPayments(), (added: 1, skipped: 0));
      expect(saved.last['payment_method'], 'UPI');
    });
  });

  test('a deleted expense leaves every list at once and comes back with Undo', () async {
    final saved = [
      for (final id in [1, 2])
        {...Expense(category: 'Food', amount: 10, description: '', paymentMethod: 'UPI').toJson(), 'id': id}
    ];
    await _withServer(saved, () async {
      await start([]);
      Future<List<int?>> ids() async => [for (final e in await ApiService().getExpenses()) e.id];
      ApiService.hide(1, true);
      expect(await ids(), [2]);
      ApiService.hide(1, false);
      expect(await ids(), [1, 2]);
    });
  });

  test('tags are kept on a schedule through save, load and an edit', () {
    final r = RegularPayment.fromJson(_r('a', 'Rent', 500, 'UPI', tags: ['Flat']).toJson());
    expect(r.tags, ['Flat']);
    expect(r.copyWith(done: 1).tags, ['Flat']);
    final edited = rescheduled(r,
        name: 'Rent', category: 'Bills', paymentMethod: 'UPI', amount: 500, from: _today, every: 'month',
        interval: 1, tags: ['Flat', 'Office']);
    expect(edited.tags, ['Flat', 'Office']);
    expect(RegularPayment.fromJson(r.toJson()..remove('tags')).tags, isEmpty); // saved before tags were kept
  });

  testWidgets('Schedule a payment starts at every month from tomorrow; editing one can delete it', (tester) async {
    await tester.pumpWidget(MaterialApp(home: AddExpenseScreen(onExpenseAdded: () {}, schedule: true)));
    await tester.pump();
    expect(find.text('Schedule a payment'), findsOneWidget);
    expect(find.text('First payment on'), findsOneWidget);
    expect(find.text('On day of the month'), findsOneWidget); // "Every month" is picked
    expect(find.text('Schedule payment'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsNothing);

    await tester.pumpWidget(MaterialApp(
        home: AddExpenseScreen(key: UniqueKey(), onExpenseAdded: () {}, regular: _r('a', 'Rent', 500, 'UPI'))));
    await tester.pump();
    expect(find.text('Next payment on'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
  });
}
