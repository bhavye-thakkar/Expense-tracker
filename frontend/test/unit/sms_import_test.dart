import 'dart:convert';

import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/screens/sms_import_screen.dart';
import 'package:expense_tracker/services/api_service.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:expense_tracker/utils/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime.now(), _today = DateTime(_now.year, _now.month, _now.day);

Map<String, dynamic> _typed(int id, double amount, String way, {String note = 'Chai'}) => {
      ...Expense(date: _today, category: 'Food', amount: amount, description: note, paymentMethod: way).toJson(),
      'id': id,
    };

/// A UPI debit text that came in at [hour] today.
Map<String, Object> _sms(int id, int amount, int hour, {String to = 'teastall'}) => {
      'id': id,
      'address': 'VM-HDFCBK',
      'body': 'Rs.$amount.00 debited from A/c XX1234 to VPA $to@okaxis. UPI Ref 1234',
      'date': _today.add(Duration(hours: hour)).millisecondsSinceEpoch,
    };

/// Runs [body] on a phone with [inbox], against a pretend server holding [saved].
Future<void> _phone(List<Map<String, Object>> inbox, List<Map<String, dynamic>> saved, Future<void> Function() body,
    {List<RegularPayment> schedules = const []}) async {
  SharedPreferences.setMockInitialValues({
    'auth_token': 't',
    'token_type': 'bearer',
    'sms_since': _today.toIso8601String(),
    'regular_payments': [for (final r in schedules) jsonEncode(r.toJson())],
  });
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('spendscape/native'), (call) async => call.method == 'readInbox' ? inbox : true);
  var id = 100;
  await http.runWithClient(() async {
    await Prefs.load();
    await RegularPayments.load();
    await ApiService().init();
    await body();
  }, () => MockClient((req) async {
        if (req.method == 'POST' && !req.url.path.startsWith('/expenses')) return http.Response('{}', 500); // AI down
        if (req.method == 'POST') {
          saved.add({...jsonDecode(req.body) as Map<String, dynamic>, 'id': ++id, 'user_id': 1});
          return http.Response.bytes(utf8.encode(jsonEncode(saved.last)), 200);
        }
        return http.Response.bytes(utf8.encode(jsonEncode(saved)), 200);
      }));
}

/// "Review" on the home screen: opens Import from SMS, which asks about what the background import held back.
Future<void> _review(WidgetTester tester) async {
  await tester.pumpWidget(MaterialApp(home: SmsImportScreen(key: UniqueKey())));
  await _settle(tester);
}

/// pumpAndSettle never ends while the question is open: the progress bar runs behind it.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<String> _list(List<Map<String, dynamic>> saved) => [for (final e in saved) '${e['payment_method']} ${e['amount']}'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('typed by hand, then its bank SMS: held in the background, and "same one" adds nothing', (tester) async {
    final saved = [_typed(1, 300, 'UPI')];
    await _phone([_sms(1, 300, 12)], saved, () async {
      expect(await autoImportSms(), isEmpty);
      expect(_list(saved), ['UPI 300.0']);
      expect(await pendingSmsCount(), 1); // not lost: Home shows "1 new payment found in your SMS · Review"

      await _review(tester);
      expect(find.textContaining('Chai'), findsOneWidget); // which one it found
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(find.text('All caught up'), findsOneWidget);
      expect(await autoImportSms(), isEmpty);
      expect(_list(saved), ['UPI 300.0']);
      expect(await pendingSmsCount(), 0);
    });
  });

  testWidgets('two ₹20 teas, one typed by hand: "add it too" keeps both', (tester) async {
    final saved = [_typed(1, 20, 'UPI')];
    await _phone([_sms(1, 20, 12)], saved, () async {
      await _review(tester);
      await tester.tap(find.text('No, add it too'));
      await _settle(tester);
      expect(_list(saved), ['UPI 20.0', 'UPI 20.0']);
      expect(await pendingSmsCount(), 0);
    });
  });

  testWidgets('one typed payment stands in for one SMS only, on later runs too', (tester) async {
    final saved = [_typed(1, 20, 'UPI')], inbox = [_sms(1, 20, 12)];
    await _phone(inbox, saved, () async {
      await _review(tester);
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      inbox.insert(0, _sms(2, 20, 16));
      expect(await autoImportSms(), hasLength(1));
      expect(_list(saved), ['UPI 20.0', 'UPI 20.0']);
    });
  });

  testWidgets('closing the question adds nothing and leaves the SMS for later', (tester) async {
    final saved = [_typed(1, 20, 'UPI')];
    await _phone([_sms(2, 20, 16), _sms(1, 20, 12)], saved, () async {
      await _review(tester);
      await tester.tapAt(const Offset(5, 5));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsNothing); // the second one isn't asked about either
      expect(find.text('2 payments left to check'), findsOneWidget);
      expect(_list(saved), ['UPI 20.0']);
    });
  });

  test('typed as cash: not the online payment, so the SMS is added without asking', () async {
    final saved = [_typed(1, 20, 'Cash')];
    await _phone([_sms(1, 20, 12)], saved, () async {
      expect(await autoImportSms(), hasLength(1));
      expect(_list(saved), ['Cash 20.0', 'UPI 20.0']);
    });
  });

  test('an expense from an earlier SMS does not hold back the next one of that amount', () async {
    final saved = <Map<String, dynamic>>[], inbox = [_sms(1, 20, 12)];
    await _phone(inbox, saved, () async {
      expect(await autoImportSms(), hasLength(1));
      inbox.insert(0, _sms(2, 20, 16));
      expect(await autoImportSms(), hasLength(1));
      expect(_list(saved), ['UPI 20.0', 'UPI 20.0']);
    });
  });

  test('two texts about one payment (bank and UPI app) add it once, on later runs and in any order', () async {
    final saved = <Map<String, dynamic>>[], inbox = [_sms(2, 300, 12), _sms(1, 300, 12)];
    await _phone(inbox, saved, () async {
      expect(await autoImportSms(), hasLength(1));
      expect(await autoImportSms(), isEmpty);
      inbox.insert(0, _sms(3, 300, 12)); // one that came in late
      expect(await autoImportSms(), isEmpty);
      expect(await pendingSmsCount(), 0);
      inbox.insert(0, _sms(4, 300, 16)); // hours later: another payment
      expect(await autoImportSms(), hasLength(1));
      expect(_list(saved), ['UPI 300.0', 'UPI 300.0']);
    });
  });

  testWidgets('typed by hand and two texts about it: asked once, nothing added', (tester) async {
    final saved = [_typed(1, 300, 'UPI')];
    await _phone([_sms(2, 300, 12), _sms(1, 300, 12)], saved, () async {
      await _review(tester);
      await tester.tap(find.text('Yes, same one'));
      await _settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(await autoImportSms(), isEmpty);
      expect(_list(saved), ['UPI 300.0']);
    });
  });

  test('a regular payment already there still takes its SMS without asking', () async {
    final saved = [_typed(1, 500, 'UPI', note: '${regularMark}Rent')];
    await _phone([_sms(1, 500, 12)], saved, schedules: [
      RegularPayment(
          id: 'a', name: 'Rent', category: 'Bills', paymentMethod: 'UPI', every: 'month', amount: 500, start: _today),
    ], () async {
      expect(await autoImportSms(), isEmpty);
      expect(await pendingSmsCount(), 0);
      expect(_list(saved), ['UPI 500.0']);
    });
  });
}
