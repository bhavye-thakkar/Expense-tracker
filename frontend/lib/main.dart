import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/material.dart';
import 'screens/app_shell.dart';
import 'screens/login_screen.dart';
import 'screens/sms_import_screen.dart' show autoImportSms;
import 'services/api_service.dart';
import 'services/budgets.dart';
import 'services/home_widgets.dart';
import 'services/lends.dart';
import 'services/notify.dart';
import 'services/regular_payments.dart';
import 'services/sms_service.dart';
import 'services/tags.dart';
import 'theme.dart';
import 'utils/prefs.dart';

export 'theme.dart' show buildTheme;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Off unless built with --dart-define=FRAME_LOG=true: logs every frame as "build/raster" in 0.1 ms,
  // read with `adb logcat -s flutter` while a script drives the phone.
  if (const bool.fromEnvironment('FRAME_LOG')) {
    WidgetsBinding.instance.addTimingsCallback((timings) => debugPrint('frames: ${timings.map((t) => ''
        '${t.buildDuration.inMicroseconds ~/ 100}/${t.rasterDuration.inMicroseconds ~/ 100}').join(' ')}'));
  }
  await _load();
  SmsService.listen();
  HomeWidgets.watchPayments();
  runApp(const MyApp());
}

Future<void> _load() async {
  await Prefs.load();
  await RegularPayments.load();
  await Tags.load();
  await Lends.load();
  await Budgets.load();
  await ApiService().init();
  await Notify.init(); // after the lists load: it plans their reminders
}

/// A bank SMS came with the app closed: SmsJob.kt runs this without a screen. Adds its payment as the open app would,
/// with the notification about it, and brings today's totals up to date.
@pragma('vm:entry-point')
Future<void> smsBackground() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await _load();
    if (ApiService().isAuthenticated && (await autoImportSms()).isNotEmpty) {
      final now = DateTime.now(), expenses = await ApiService().getExpenses();
      await HomeWidgets.spend(expenses, now);
      await Budgets.check(expenses, now);
      Notify.expenses.value = expenses;
      await Notify.plan();
    }
  } catch (e) {
    debugPrint('background import: $e'); // the SMS stays pending for the next open
  } finally {
    await SmsService.importDone();
  }
}

class MyApp extends StatefulWidget {
  const MyApp({Key? key}) : super(key: key);

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final ApiService _apiService = ApiService();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: Prefs.themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Spendscape',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: mode,
        home: _apiService.isAuthenticated
            ? const AppShell()
            : LoginScreen(onLoginSuccess: () {
                setState(() {});
              }),
      ),
    );
  }
}
