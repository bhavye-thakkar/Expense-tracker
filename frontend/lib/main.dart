import 'package:flutter/material.dart';
import 'screens/login_screen.dart';
import 'screens/home_screen.dart';
import 'services/api_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Initialize ApiService
  final apiService = ApiService();
  await apiService.init();
  
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({Key? key}) : super(key: key);

  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final ApiService _apiService = ApiService();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Spendscape',
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: _apiService.isAuthenticated
          ? const HomeScreen()
          : LoginScreen(onLoginSuccess: () {
              setState(() {});
            }),
    );
  }
}

// Bento look (shadcn-style neutral surfaces, hairline borders, big radii) for every screen.
ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final fg = dark ? const Color(0xFFFAFAFA) : const Color(0xFF0B0B0C);
  final bg = dark ? const Color(0xFF09090B) : const Color(0xFFF6F6F7);
  final card = dark ? const Color(0xFF111113) : Colors.white;
  final border = dark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7);
  final muted = dark ? const Color(0xFF1C1C1F) : const Color(0xFFF4F4F5);
  final mutedFg = dark ? const Color(0xFFA1A1AA) : const Color(0xFF71717A);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF12B863), brightness: brightness).copyWith(
    primary: fg,
    onPrimary: card,
    primaryContainer: muted,
    onPrimaryContainer: fg,
    secondary: dark ? const Color(0xFF3BF08C) : const Color(0xFF12B863),
    secondaryContainer: muted,
    onSecondaryContainer: fg,
    surface: card,
    onSurface: fg,
    onSurfaceVariant: mutedFg,
    surfaceContainerLowest: card,
    surfaceContainerLow: card,
    surfaceContainer: muted,
    surfaceContainerHigh: muted,
    surfaceContainerHighest: muted,
    outline: border,
    outlineVariant: border,
    surfaceTint: Colors.transparent,
  );
  final r14 = BorderRadius.circular(14);
  OutlineInputBorder field(Color c, [double w = 1]) =>
      OutlineInputBorder(borderRadius: r14, borderSide: BorderSide(color: c, width: w));
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    dividerColor: border,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, letterSpacing: -0.4, color: fg),
    ),
    cardTheme: CardTheme(
      color: card,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: border)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: field(border),
      enabledBorder: field(border),
      focusedBorder: field(fg, 1.4),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: fg,
        foregroundColor: card,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: r14),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: fg,
      foregroundColor: card,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    tabBarTheme: TabBarTheme(labelColor: fg, unselectedLabelColor: mutedFg, indicatorColor: fg, dividerColor: border),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogTheme(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );
}
