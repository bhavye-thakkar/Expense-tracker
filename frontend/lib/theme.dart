import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// The app's look (from the Cards tab's bento): neutral tiles with a hairline border on a near-black page (or
/// near-white in Light), lime and lilac accents, mono figures. Read it with [Bento.of].
@immutable
class Bento extends ThemeExtension<Bento> {
  const Bento({
    required this.bg,
    required this.tile,
    required this.line,
    required this.fg,
    required this.muted,
    required this.accent,
    required this.accent2,
  });

  final Color bg, tile, line, fg, muted;

  /// Lines, bars and highlighted text: lime on dark, a readable olive on light. Solid tiles use [blockLime].
  final Color accent;
  final Color accent2; // lilac

  /// Text on a solid lime tile.
  static const ink = Color(0xFF233210);

  static const dark = Bento(
    bg: Color(0xFF0B0B0E),
    tile: Color(0xFF15151A),
    line: Color(0xFF27272E),
    fg: Color(0xFFF4F4F5),
    muted: Color(0xFF8E8E99),
    accent: blockLime,
    accent2: Color(0xFFB9A2F0),
  );
  static const light = Bento(
    bg: Color(0xFFF3F3F5),
    tile: Colors.white,
    line: Color(0xFFE3E3E8),
    fg: Color(0xFF111114),
    muted: Color(0xFF6B6B76),
    accent: Color(0xFF5F7D00),
    accent2: Color(0xFF7B5CD6),
  );

  static Bento of(BuildContext context) => Theme.of(context).extension<Bento>() ?? dark;

  /// A block color as an accent that reads on a tile (the dark ones are lifted).
  Color tint(Color block) => switch (block) {
        blockIndigo => const Color(0xFF9DA2FF),
        blockForest => const Color(0xFF41D19C),
        blockBlack => fg,
        _ => block,
      };

  @override
  Bento copyWith({Color? bg, Color? tile, Color? line, Color? fg, Color? muted, Color? accent, Color? accent2}) =>
      Bento(
        bg: bg ?? this.bg,
        tile: tile ?? this.tile,
        line: line ?? this.line,
        fg: fg ?? this.fg,
        muted: muted ?? this.muted,
        accent: accent ?? this.accent,
        accent2: accent2 ?? this.accent2,
      );

  @override
  Bento lerp(Bento? other, double t) => other == null
      ? this
      : Bento(
          bg: Color.lerp(bg, other.bg, t)!,
          tile: Color.lerp(tile, other.tile, t)!,
          line: Color.lerp(line, other.line, t)!,
          fg: Color.lerp(fg, other.fg, t)!,
          muted: Color.lerp(muted, other.muted, t)!,
          accent: Color.lerp(accent, other.accent, t)!,
          accent2: Color.lerp(accent2, other.accent2, t)!,
        );
}

/// Figures in the bento's mono face (tabular, so columns of money line up).
TextStyle mono(double size, {Color? color, FontWeight weight = FontWeight.w600}) => TextStyle(
      fontFamily: 'monospace',
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: 1.1,
      letterSpacing: size >= 22 ? -0.04 * size : 0,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// Bento pages: neutral tiles on a near-black (or near-white) page, pill controls, 26dp corners, no shadows.
/// All sizes are logical pixels (dp).
ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final b = dark ? Bento.dark : Bento.light;
  final fg = b.fg, bg = b.bg, muted = b.tile, mutedFg = b.muted, border = b.line;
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
    extensions: [b],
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: border)),
    ),
    listTileTheme: ListTileThemeData(iconColor: fg, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: field(BorderSide(color: border)),
      enabledBorder: field(BorderSide(color: border)),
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
      backgroundColor: muted,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: muted,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      showDragHandle: true,
      dragHandleColor: border,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(
        color: muted, elevation: 2, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: b.accent, linearTrackColor: border),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStatePropertyAll(bg),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? fg : border),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
  );
}

/// Icon on a soft disc in its block's tint (a thin ring on a solid lime block).
class IconRing extends StatelessWidget {
  const IconRing(this.icon, {super.key, this.color, this.size = 40});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? _Tint.of(context);
    final ink = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: tint == null
          ? BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink.withOpacity(.35)))
          : BoxDecoration(shape: BoxShape.circle, color: tint.withOpacity(dark ? .16 : .4)),
      child: Icon(icon, size: size * .5, color: tint != null && dark ? tint : ink),
    );
  }
}

/// The accent of the [Block] around, for its [IconRing].
class _Tint extends InheritedWidget {
  const _Tint({required this.color, required super.child});
  final Color color;

  static Color? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Tint>()?.color;

  @override
  bool updateShouldNotify(_Tint old) => old.color != color;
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
        backgroundColor: Bento.of(context).accent2,
        child: Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
                width: 48, height: 48, child: Icon(icon, size: 24, color: fill == null ? cs.onSurface : inkOn(bg))),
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

/// A bento tile with 26dp corners and a hairline border; [color] becomes its icons' tint. A [blockLime] block
/// is a solid lime tile with dark ink, the page's highlight.
class Block extends StatelessWidget {
  const Block({super.key, required this.color, required this.child, this.onTap, this.padding = const EdgeInsets.all(20)});
  final Color color;
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final b = Bento.of(context), solid = color == blockLime;
    final ink = solid ? Bento.ink : b.fg;
    final block = Material(
      color: solid ? blockLime : b.tile,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26), side: solid ? BorderSide.none : BorderSide(color: b.line)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: IconTheme.merge(
            data: IconThemeData(color: ink),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: ink),
              child: solid ? child : _Tint(color: b.tint(color), child: child),
            ),
          ),
        ),
      ),
    );
    // Every card floats in when its screen opens and gives under the finger (more if it opens something).
    return Entrance(child: Pressable(scale: onTap == null ? .985 : .97, child: block));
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
          style: mono(16, color: ink)),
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

/// What a saved thing (a schedule, money lent, a budget…) opens with when tapped: what it is, then Edit and
/// Delete. Both run after the sheet closes, so they can open their own screen or dialog.
void showEditDelete(BuildContext context,
    {required String title, String? subtitle, required VoidCallback onEdit, required VoidCallback onDelete}) {
  HapticFeedback.selectionClick();
  showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -.4)),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(fontSize: 14, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  onEdit();
                },
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  onDelete();
                },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Delete'),
              ),
            ),
          ]),
        ]),
      ),
    ),
  );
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
