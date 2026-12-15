import 'package:flutter/material.dart';

/// Brand green, sampled from the piggy-bank logo.
const brandGreen = Color(0xFF268468);
const brandGreenDeep = Color(0xFF1B6B54);
const brandMint = Color(0xFF3BD49B);

/// Green on soft mint (light) or near-black (dark); big radii, hairline borders, no M3 tint.
ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final fg = dark ? const Color(0xFFF2F7F5) : const Color(0xFF0E1A16);
  final bg = dark ? const Color(0xFF0A110F) : const Color(0xFFF3F7F5);
  final card = dark ? const Color(0xFF121B18) : Colors.white;
  final border = dark ? const Color(0xFF22302B) : const Color(0xFFE1EAE6);
  final muted = dark ? const Color(0xFF1A2622) : const Color(0xFFEAF2EE);
  final mutedFg = dark ? const Color(0xFF93A8A0) : const Color(0xFF5F726B);
  final primary = dark ? brandMint : brandGreen;
  final scheme = ColorScheme.fromSeed(seedColor: brandGreen, brightness: brightness).copyWith(
    primary: primary,
    onPrimary: dark ? const Color(0xFF04140E) : Colors.white,
    primaryContainer: dark ? const Color(0xFF173A2F) : const Color(0xFFD6F2E6),
    onPrimaryContainer: dark ? const Color(0xFFBDF3DC) : brandGreenDeep,
    secondary: dark ? const Color(0xFFB8F35A) : const Color(0xFF7BC236),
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
  final r16 = BorderRadius.circular(16);
  OutlineInputBorder field(Color c, [double w = 1]) =>
      OutlineInputBorder(borderRadius: r16, borderSide: BorderSide(color: c, width: w));
  final buttonShape = RoundedRectangleBorder(borderRadius: r16);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    dividerColor: border,
    splashFactory: InkSparkle.splashFactory,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: fg),
    ),
    cardTheme: CardTheme(
      color: card,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: border)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: field(border),
      enabledBorder: field(border),
      focusedBorder: field(primary, 1.6),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: scheme.onPrimary,
        iconColor: scheme.onPrimary, // M3 default icon color is primary, which vanishes on this button
        elevation: 0,
        shape: buttonShape,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: buttonShape, padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: buttonShape, side: BorderSide(color: border)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: primary,
      foregroundColor: scheme.onPrimary,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: muted,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      labelStyle: TextStyle(color: fg, fontWeight: FontWeight.w600),
    ),
    tabBarTheme: TabBarTheme(
      labelColor: primary,
      unselectedLabelColor: mutedFg,
      indicatorColor: primary,
      dividerColor: border,
      labelStyle: const TextStyle(fontWeight: FontWeight.w700),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogTheme(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
  );
}
