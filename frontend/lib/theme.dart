import 'package:flutter/material.dart';

import 'widgets/motion.dart';

/// Brand green, sampled from the piggy-bank logo.
const brandGreen = Color(0xFF268468);

/// Flat color blocks, modeled on the WristCraft (Fire-Boltt) app. Ink on each comes from [inkOn].
const blockIndigo = Color(0xFF4B4FDB);
const blockForest = Color(0xFF124E4A);
const blockLime = Color(0xFFDFF35A);
const blockSalmon = Color(0xFFF6AE9F);
const blockPeriwinkle = Color(0xFFAFC0FA);
const blockAmber = Color(0xFFFFC542);
const blockLavender = Color(0xFFD9C8F5);
const blockPeach = Color(0xFFF7D9CF);
const blockBlack = Color(0xFF111111);

/// Black or white text, whichever reads on [bg].
Color inkOn(Color bg) => bg.computeLuminance() > .35 ? blockBlack : Colors.white;

/// White page, near-black type, big bold titles, pill controls, 24dp blocks, no shadows or gradients.
/// All sizes are logical pixels (dp).
ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final fg = dark ? const Color(0xFFF5F5F5) : blockBlack;
  final bg = dark ? const Color(0xFF0E0E0E) : Colors.white;
  final muted = dark ? const Color(0xFF1C1C1C) : const Color(0xFFF2F2F2);
  final mutedFg = dark ? const Color(0xFF9A9A9A) : const Color(0xFF6E6E6E);
  final border = dark ? const Color(0xFF2E2E2E) : const Color(0xFFE3E3E3);
  final scheme = ColorScheme.fromSeed(seedColor: brandGreen, brightness: brightness).copyWith(
    primary: fg,
    onPrimary: bg,
    primaryContainer: muted,
    onPrimaryContainer: fg,
    secondary: blockLime,
    onSecondary: blockBlack,
    secondaryContainer: muted,
    onSecondaryContainer: fg,
    surface: bg,
    onSurface: fg,
    onSurfaceVariant: mutedFg,
    surfaceContainerLowest: bg,
    surfaceContainerLow: muted,
    surfaceContainer: muted,
    surfaceContainerHigh: muted,
    surfaceContainerHighest: muted,
    outline: border,
    outlineVariant: border,
    inverseSurface: fg,
    onInverseSurface: bg,
    surfaceTint: Colors.transparent,
  );
  const pill = StadiumBorder();
  OutlineInputBorder field([BorderSide side = BorderSide.none]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: side);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 24, vertical: 16);
  const buttonText = TextStyle(fontWeight: FontWeight.w700, fontSize: 15);
  final base = ThemeData(useMaterial3: true, brightness: brightness);

  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    dividerColor: border,
    dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
    splashFactory: InkRipple.splashFactory,
    textTheme: base.textTheme
        .copyWith(
          headlineLarge: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -1.2, height: 1.1),
          headlineMedium: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -.9, height: 1.1),
          headlineSmall: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.6),
          titleLarge: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -.4),
          titleMedium: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -.2),
        )
        .apply(bodyColor: fg, displayColor: fg),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.6, color: fg),
    ),
    cardTheme: CardTheme(
      color: muted,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    listTileTheme: ListTileThemeData(iconColor: fg, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: field(),
      enabledBorder: field(),
      focusedBorder: field(BorderSide(color: fg, width: 1.5)),
      errorBorder: field(BorderSide(color: scheme.error)),
      focusedErrorBorder: field(BorderSide(color: scheme.error, width: 1.5)),
      labelStyle: TextStyle(color: mutedFg),
      floatingLabelStyle: TextStyle(color: fg, fontWeight: FontWeight.w600),
      prefixIconColor: mutedFg,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: fg,
        foregroundColor: bg,
        iconColor: bg, // M3 default icon color is primary, which vanishes on this button
        elevation: 0,
        shape: pill,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: blockLime,
        foregroundColor: blockBlack,
        shape: pill,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          foregroundColor: fg, shape: pill, side: BorderSide(color: border), padding: buttonPadding, textStyle: buttonText),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: fg, shape: pill, textStyle: buttonText),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: blockLime,
      foregroundColor: blockBlack,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: StadiumBorder(),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: bg,
      selectedColor: fg,
      side: BorderSide(color: border),
      shape: pill,
      labelStyle: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600),
      secondaryLabelStyle: TextStyle(color: bg, fontSize: 14, fontWeight: FontWeight.w600),
      checkmarkColor: bg,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    ),
    tabBarTheme: TabBarTheme(
      labelColor: bg,
      unselectedLabelColor: fg,
      indicator: ShapeDecoration(color: fg, shape: pill),
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: fg,
      contentTextStyle: TextStyle(color: bg, fontSize: 14, fontWeight: FontWeight.w500),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dialogTheme: DialogTheme(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      showDragHandle: true,
      dragHandleColor: border,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(
        color: bg, elevation: 2, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: fg, linearTrackColor: muted),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStatePropertyAll(bg),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? fg : border),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
  );
}

/// Outline icon in a thin ring, the way WristCraft marks every card and row.
class IconRing extends StatelessWidget {
  const IconRing(this.icon, {super.key, this.color, this.size = 40});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.withOpacity(.35))),
      child: Icon(icon, size: size * .5, color: c),
    );
  }
}

/// Round 48dp button for the top of a page (notifications, profile, back).
class RoundButton extends StatelessWidget {
  const RoundButton({super.key, required this.icon, required this.label, required this.onTap, this.fill, this.badge = 0});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? fill;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = fill ?? cs.surfaceContainerHighest;
    return Semantics(
      button: true,
      label: label,
      child: Pressable(child: Badge(
        isLabelVisible: badge > 0,
        label: Text('$badge'),
        backgroundColor: blockIndigo,
        child: Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 24, color: inkOn(bg))),
          ),
        ),
      )),
    );
  }
}

/// Big bold page title with a muted line above (greeting) or below (subtitle).
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.over, this.under});
  final String title;
  final String? over, under;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = TextStyle(fontSize: 16, color: t.colorScheme.onSurfaceVariant);
    return Entrance(
      offset: 12,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (over != null) Text(over!, style: muted.copyWith(fontSize: 18)),
        Text(title, style: t.textTheme.headlineLarge),
        if (under != null) ...[const SizedBox(height: 4), Text(under!, style: muted)],
      ]),
    );
  }
}

/// Flat colored block with 24dp corners; text and icons inside take the readable ink.
class Block extends StatelessWidget {
  const Block({super.key, required this.color, required this.child, this.onTap, this.padding = const EdgeInsets.all(20)});
  final Color color;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final ink = inkOn(color);
    final block = Material(
      color: color,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: IconTheme.merge(
            data: IconThemeData(color: ink),
            child: DefaultTextStyle.merge(style: TextStyle(color: ink), child: child),
          ),
        ),
      ),
    );
    // Every card floats in when its screen opens; tappable ones also give under the finger.
    return Entrance(child: onTap == null ? block : Pressable(scale: .97, child: block));
  }
}

/// Small label over a bold value, inside blocks ("Ready / 4").
class LabelValue extends StatelessWidget {
  const LabelValue(this.label, this.value, {super.key, this.icon});
  final String label, value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ink = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: TextStyle(fontSize: 13, color: ink.withOpacity(.75))),
      const SizedBox(height: 2),
      Text(value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ink, letterSpacing: -.2)),
    ]);
    if (icon == null) return text;
    return Row(children: [IconRing(icon!, size: 36), const SizedBox(width: 12), Flexible(child: text)]);
  }
}

/// Row of pills; the selected one is filled with the surrounding ink, the rest are outlined.
class Pills extends StatelessWidget {
  const Pills({super.key, required this.items, required this.value, required this.onChanged});
  final List<String> items;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final ink = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (var i = 0; i < items.length; i++)
        Semantics(
          button: true,
          selected: i == value,
          child: Pressable(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              decoration: ShapeDecoration(
                color: i == value ? ink : ink.withOpacity(0),
                shape: StadiumBorder(side: BorderSide(color: i == value ? ink : ink.withOpacity(.25))),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => onChanged(i),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 40, minWidth: 56),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Center(
                        widthFactor: 1,
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 240),
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600, color: i == value ? inkOn(ink) : ink),
                          child: Text(items[i]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// Shows "[message] · Undo" for 5 s. [commit] (the real delete) runs once it's gone without Undo being tapped;
/// [undo] puts the item back on screen, also when [commit] fails.
// ponytail: the delete waits for the snackbar, so closing the app within those 5 s keeps the item (the safe side).
void showUndo(BuildContext context, String message,
    {required VoidCallback undo, required Future<void> Function() commit}) {
  final messenger = ScaffoldMessenger.of(context);
  var undone = false;
  messenger.hideCurrentSnackBar(); // an earlier Undo window ends here, so its delete goes through
  messenger
      .showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            undone = true;
            undo();
          },
        ),
      ))
      .closed
      .then((_) async {
    if (undone) return;
    try {
      await commit();
    } catch (e) {
      undo();
      messenger.showSnackBar(SnackBar(content: Text('Could not delete: ${'$e'.replaceFirst('Exception: ', '')}')));
    }
  });
}
