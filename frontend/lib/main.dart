import 'package:flutter/material.dart';
import 'screens/app_shell.dart';
import 'screens/login_screen.dart';
import 'services/api_service.dart';
import 'services/regular_payments.dart';
import 'theme.dart';
import 'utils/prefs.dart';

export 'theme.dart' show buildTheme;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Prefs.load();
  await RegularPayments.load();
  await ApiService().init();
  runApp(const MyApp());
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
