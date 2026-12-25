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

Map<String, dynamic> _saved(int id, double amount, String way) =>
    {...Expense(category: 'Others', amount: amount, description: 'Shop $id', paymentMethod: way).toJson(), 'id': id};

/// Opens [screen] against a pretend server holding [saved], then runs [then].
/// [failOn]: the payment method whose first save fails.
Future<void> _open(WidgetTester tester, List<Map<String, dynamic>> saved, AddExpenseScreen screen,
    Future<void> Function() then, {String? failOn}) async {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'auth_token': 't', 'token_type': 'bearer'});
  var id = 100;
  await http.runWithClient(() async {
    await RegularPayments.load();
    await ApiService().init();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
                    child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await then();
  }, () => MockClient((req) async {
        if (req.url.path == '/token/refresh') return http.Response('{}', 500);
        if (req.method == 'POST') {
          final e = jsonDecode(req.body) as Map<String, dynamic>;
          if (e['payment_method'] == failOn) {
            failOn = null;
            return http.Response('{}', 500);
          }
          saved.add({...e, 'id': ++id, 'user_id': 1});
          return http.Response.bytes(utf8.encode(jsonEncode(saved.last)), 200);
        }
        return http.Response.bytes(utf8.encode(jsonEncode(saved)), 200);
      }));
}

/// Fills in a split on an empty Add expense and taps Save.
Future<void> _saveSplit(WidgetTester tester, List<Map<String, dynamic>> saved, Map<String, String> parts,
        Future<void> Function() then, {String? failOn, String? repeat, void Function()? whileOpen}) =>
    _open(tester, saved, AddExpenseScreen(onExpenseAdded: () {}), failOn: failOn, () async {
      await tester.tap(find.text('Paid more than one way? Split it'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField); // the amount, then one per way: Cash, UPI, Debit Card...
      await tester.enterText(fields.at(0), '${parts.values.fold(0.0, (s, a) => s + double.parse(a))}');
      for (final MapEntry(key: way, value: a) in parts.entries) {
        await tester.enterText(fields.at(1 + ['Cash', 'UPI', 'Debit Card'].indexOf(way)), a);
      }
      await tester.tap(find.text('Shopping'));
      if (repeat != null) await tester.tap(find.text(repeat));
      await tester.pumpAndSettle();
      whileOpen?.call();
      await _save(tester);
      await then();
    });

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Save expense'));
  await _settle(tester);
}

/// A bill the AI read today, for [amount], paid as [parts] say.
AddExpenseScreen _bill(double amount, {String way = '', Map<String, double> parts = const {}}) => AddExpenseScreen(
    onExpenseAdded: () {},
    draft: Expense(category: 'Food', amount: amount, description: 'DMart', paymentMethod: way),
    parts: parts);

/// pumpAndSettle never ends while the question is open: the Save button spins behind it.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<String> _list(List<Map<String, dynamic>> saved) => [for (final e in saved) '${e['payment_method']} ${e['amount']}'];

void main() {
  test('a split saves one payment per way used', () {
    expect(splitPayments({'Cash': '300', 'UPI': ' 200.5 ', 'Debit Card': '', 'Other': '0'}),
        [('Cash', 300.0), ('UPI', 200.5)]);
  });

  test('the ways must add up to the amount', () {
    expect(splitProblem(500, {'Cash': '300', 'UPI': '200'}), isNull);
    expect(splitProblem(500, {'Cash': '300', 'UPI': '199.999'}), isNull); // rounding
    expect(splitProblem(500, {'Cash': '300', 'UPI': ''}), contains('200.00 still to put on a way'));
    expect(splitProblem(500, {'Cash': '450', 'UPI': '100'}), contains('50.00 more than the amount'));
    expect(splitProblem(500, {'Cash': '', 'UPI': '0'}), 'Put the amount on at least one way');
    expect(splitProblem(500, {'Cash': 'abc', 'UPI': '500'}), 'Each amount must be a number');
    expect(splitProblem(500, {'Cash': '-100', 'UPI': '600'}), 'Each amount must be a number');
  });

  testWidgets('the online part is already there: "same one" keeps it and adds only the cash', (tester) async {
    final saved = [_saved(1, 300, 'UPI')];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '300'}, () async {
      expect(find.textContaining('Shop 1'), findsOneWidget); // which one it found
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0', 'Cash 200.0']);
      expect(find.text('open'), findsOneWidget); // done, back out of the form
      expect(find.textContaining('200.00. The rest was already there'), findsOneWidget);
    });
  });

  testWidgets('a different payment of the same amount is added too', (tester) async {
    final saved = [_saved(1, 300, 'UPI')];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '300'}, () async {
      await tester.tap(find.text('No, add it too'));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0', 'Cash 200.0', 'UPI 300.0']);
    });
  });

  testWidgets('half cash, half online: the cash half is never taken for the online payment', (tester) async {
    final saved = [_saved(1, 200, 'UPI')];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '200'}, () async {
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsNothing); // asked once, about the UPI half
      expect(_list(saved), ['UPI 200.0', 'Cash 200.0']);
    });
  });

  testWidgets('one saved payment stands in for one part only', (tester) async {
    final saved = [_saved(1, 200, 'UPI')];
    await _saveSplit(tester, saved, {'UPI': '200', 'Debit Card': '200'}, () async {
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(_list(saved), ['UPI 200.0', 'Debit Card 200.0']);
    });
  });

  testWidgets('closing the question saves nothing and keeps the form', (tester) async {
    final saved = [_saved(1, 300, 'UPI')];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '300'}, () async {
      await tester.tapAt(const Offset(5, 5));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0']);
      expect(find.text('Save expense'), findsOneWidget);
    });
  });

  testWidgets('the second part failed: saving again adds only that one, and schedules each once', (tester) async {
    final saved = <Map<String, dynamic>>[];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '300'}, failOn: 'UPI', repeat: 'Every month', () async {
      expect(_list(saved), ['Cash 200.0']);
      await tester.tap(find.text('Save expense'));
      await _settle(tester);
      expect(_list(saved), ['Cash 200.0', 'UPI 300.0']);
      expect([for (final r in RegularPayments.list.value) r.paymentMethod], ['Cash', 'UPI']);
    });
  });

  testWidgets('the bank SMS came in while the form was open: it is still found', (tester) async {
    final saved = <Map<String, dynamic>>[];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '300'}, whileOpen: () {
      saved.add(_saved(1, 300, 'UPI'));
      ApiService.changes.value++; // what an import does after each one
    }, () async {
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0', 'Cash 200.0']);
    });
  });

  testWidgets('repeating: today counts as paid, and the schedule does not own the kept payment', (tester) async {
    final saved = [_saved(1, 300, 'UPI')];
    await _saveSplit(tester, saved, {'Cash': '200', 'UPI': '300'}, repeat: 'Every month', () async {
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0', 'Cash 200.0']);
      expect([for (final r in RegularPayments.list.value) '${r.paymentMethod} ${r.done} ${r.added}'],
          ['Cash 1 [101]', 'UPI 1 []']);
    });
  });

  testWidgets('several alike: asks which one, each with where and how it was paid, and keeps the picked one',
      (tester) async {
    final saved = [_saved(1, 300, 'UPI'), _saved(2, 300, 'Credit Card')];
    await _saveSplit(tester, saved, {'UPI': '300', 'Debit Card': '300'}, () async {
      expect(find.text('You have 2 like this'), findsOneWidget);
      expect(find.textContaining('300.00 by Credit Card'), findsOneWidget);
      await tester.tap(find.text('Shop 2'));
      await _settle(tester);
      expect(find.text('Shop 2'), findsNothing); // taken by the UPI part: only the other is left to ask about
      await tester.tap(find.text('No, add it too'));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0', 'Credit Card 300.0', 'Debit Card 300.0']);
    });
  });

  testWidgets('several alike, but this is a new one', (tester) async {
    final saved = [_saved(1, 300, 'UPI'), _saved(2, 300, 'UPI')];
    await _open(tester, saved, _bill(300, way: 'UPI'), () async {
      await _save(tester);
      await tester.tap(find.text('None, add a new one'));
      await _settle(tester);
      expect(_list(saved), ['UPI 300.0', 'UPI 300.0', 'UPI 300.0']);
    });
  });

  testWidgets('a bill paid part cash, part UPI opens split, and both are added', (tester) async {
    final saved = <Map<String, dynamic>>[];
    await _open(tester, saved, _bill(357, parts: {'Cash': 57, 'UPI': 300}), () async {
      expect(find.textContaining('Adds up to'), findsOneWidget);
      await _save(tester);
      expect(_list(saved), ['Cash 57.0', 'UPI 300.0']);
      expect(saved.map((e) => e['description']), ['DMart', 'DMart']);
    });
  });

  testWidgets('a bill showing only its total: pick its online part, already there from SMS, and the rest goes in as cash',
      (tester) async {
    final saved = [_saved(1, 443, 'UPI'), _saved(2, 90, 'Bank Transfer'), _saved(3, 100, 'Cash'), _saved(4, 900, 'UPI')];
    await _open(tester, saved, _bill(500), () async {
      expect(find.text('Was part of it paid online?'), findsOneWidget);
      expect(find.textContaining('Shop 3'), findsNothing); // cash
      expect(find.textContaining('Shop 4'), findsNothing); // more than the bill
      await tester.tap(find.textContaining('Shop 1'));
      await tester.pumpAndSettle();
      await _save(tester);
      expect(find.byType(AlertDialog), findsNothing); // picked already, so not asked again
      expect(_list(saved).skip(4), ['Cash 57.0']);
    });
  });

  testWidgets('the online part came from an SMS as a bank transfer, a way the split has no row for', (tester) async {
    final saved = [_saved(2, 90, 'Bank Transfer')];
    await _open(tester, saved, _bill(128), () async {
      await tester.tap(find.textContaining('Shop 2'));
      await tester.pumpAndSettle();
      await _save(tester);
      expect(_list(saved), ['Bank Transfer 90.0', 'Cash 38.0']);
    });
  });

  testWidgets('typed by hand, or the whole bill already there: nothing about an online part', (tester) async {
    await _open(tester, [_saved(1, 20, 'UPI')], AddExpenseScreen(onExpenseAdded: () {}), () async {
      await tester.enterText(find.byType(TextField).first, '500');
      await tester.pumpAndSettle();
      expect(find.text('Was part of it paid online?'), findsNothing);
    });
    await tester.pumpWidget(const SizedBox());
    await _open(tester, [_saved(1, 20, 'UPI'), _saved(2, 500, 'UPI')], _bill(500), () async {
      expect(find.text('Was part of it paid online?'), findsNothing);
    });
  });
}
