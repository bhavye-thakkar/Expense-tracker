import 'dart:convert';
import 'dart:typed_data';

import 'package:expense_tracker/screens/app_shell.dart';
import 'package:expense_tracker/services/api_service.dart';
import 'package:expense_tracker/services/regular_payments.dart';
import 'package:expense_tracker/utils/prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('on a phone: a photo of a part cash, part UPI bill goes to the AI and comes back as a split',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800); // the Infinix; an overflow anywhere fails this test
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'auth_token': 't', 'token_type': 'bearer'});
    final asked = <String>[];
    Map<String, dynamic>? sent;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('spendscape/native'),
        (call) async {
      asked.add(call.method);
      if (call.method == 'hasPermission') return false;
      if (call.method != 'takePhoto') return null;
      return {'name': 'Photo', 'mime': 'image/jpeg', 'bytes': Uint8List.fromList([1, 2, 3])};
    });
    await http.runWithClient(() async {
      await Prefs.load();
      await RegularPayments.load();
      await ApiService().init();
      await tester.pumpWidget(const MaterialApp(home: AppShell()));
      await _settle(tester);
      await tester.tap(find.byTooltip('Ask AI'));
      await _settle(tester);
      await tester.tap(find.byTooltip('Take a photo of a bill'));
      await _settle(tester);
      expect(asked, contains('takePhoto'));
      expect(find.text('Photo'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '57 was cash');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await _settle(tester);
      expect(sent!['attachment'], {'mime_type': 'image/jpeg', 'data': 'AQID'});
      await tester.tap(find.textContaining('57.00 Cash + '));
      await _settle(tester);
      expect(find.text('How much each way?'), findsOneWidget);
      expect(find.text('300'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path == '/ai/chat') {
            sent = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
                jsonEncode({
                  'reply': 'DMart, total 357',
                  'expense': {'merchant': 'DMart', 'amount': 357, 'category': 'Food', 'payments': {'Cash': 57, 'UPI': 300}}
                }),
                200);
          }
          return http.Response(req.url.path.startsWith('/users') ? '{}' : '[]', 200);
        }));
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
