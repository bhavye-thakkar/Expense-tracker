import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme.dart';
import 'add_expense_screen.dart';
import 'group_list_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'sms_import_screen.dart';
import 'statistics_screen.dart';

/// Logged-in app: four tabs behind a floating frosted-glass bar with a raised + in the middle.
class AppShell extends StatefulWidget {
  const AppShell({Key? key}) : super(key: key);

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;
  bool _sheetOpen = false;
  final _visited = <int>{0}; // build a tab the first time it's opened, then keep its state

  void _go(int i) {
    if (i == _tab) return;
    HapticFeedback.selectionClick();
    setState(() {
      _tab = i;
      _visited.add(i);
    });
  }

  Future<void> _openAddSheet() async {
    HapticFeedback.mediumImpact();
    setState(() => _sheetOpen = true);
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => _AddSheet(onPick: (action) {
        Navigator.pop(ctx);
        switch (action) {
          case 'add':
            Navigator.push(context, MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {})));
          case 'sms':
            Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsImportScreen()));
          case 'split':
            _go(2);
        }
      }),
    );
    if (mounted) setState(() => _sheetOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onOpenTab: _go),
      const StatisticsScreen(),
      const GroupListScreen(),
      const ProfileScreen(),
    ];
    return Scaffold(
      extendBody: true, // content scrolls under the glass bar; pages pad by MediaQuery.padding.bottom
      body: Stack(children: [
        for (var i = 0; i < pages.length; i++)
          if (_visited.contains(i))
            IgnorePointer(
              ignoring: i != _tab,
              child: AnimatedOpacity(
                opacity: i == _tab ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                child: TickerMode(enabled: i == _tab, child: pages[i]),
              ),
            ),
      ]),
      bottomNavigationBar: _NavBar(index: _tab, onTap: _go, onAdd: _openAddSheet, addOpen: _sheetOpen),
    );
  }
}

class _Tab {
  const _Tab(this.icon, this.active, this.label);
  final IconData icon, active;
  final String label;
}

const _tabs = [
  _Tab(Icons.home_outlined, Icons.home_rounded, 'Home'),
  _Tab(Icons.insights_outlined, Icons.insights_rounded, 'Insights'),
  _Tab(Icons.groups_outlined, Icons.groups_rounded, 'Groups'),
  _Tab(Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
];

/// Tab index -> slot in the 5-slot row (slot 2 is the + button).
int _slot(int tab) => tab < 2 ? tab : tab + 1;

class _NavBar extends StatefulWidget {
  const _NavBar({required this.index, required this.onTap, required this.onAdd, required this.addOpen});
  final int index;
  final ValueChanged<int> onTap;
  final VoidCallback onAdd;
  final bool addOpen;

  @override
  State<_NavBar> createState() => _NavBarState();
}

class _NavBarState extends State<_NavBar> with SingleTickerProviderStateMixin {
  // slow breathing glow on the + button
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _pulse.stop();
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const barH = 70.0, lift = 18.0, plus = 62.0;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: SizedBox(
          height: barH + lift,
          child: LayoutBuilder(builder: (context, box) {
            final slotW = (box.maxWidth - 2) / 5; // inside the bar's 1px border
            return Stack(clipBehavior: Clip.none, children: [
              // frosted glass bar
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: barH,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withOpacity(dark ? .45 : .12), blurRadius: 28, offset: const Offset(0, 10)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                      child: Container(
                        decoration: BoxDecoration(
                          color: cs.surface.withOpacity(dark ? .72 : .82),
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(color: cs.primary.withOpacity(dark ? .28 : .18)),
                        ),
                        child: Stack(children: [
                          // sliding glow pill under the active tab
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 450),
                            curve: Curves.easeOutBack,
                            left: _slot(widget.index) * slotW + 7,
                            top: 9,
                            width: slotW - 14,
                            height: barH - 18 - 2,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [brandMint, cs.primary],
                                ),
                                boxShadow: [
                                  BoxShadow(color: cs.primary.withOpacity(.55), blurRadius: 18, spreadRadius: -2),
                                ],
                              ),
                            ),
                          ),
                          Row(children: [
                            for (var s = 0; s < 5; s++)
                              s == 2 ? SizedBox(width: slotW) : _item(context, s < 2 ? s : s - 1, slotW),
                          ]),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
              // raised + button
              Positioned(
                top: 0,
                left: (box.maxWidth - plus) / 2,
                child: Semantics(
                  button: true,
                  label: 'Add',
                  child: GestureDetector(
                    onTap: widget.onAdd,
                    child: AnimatedBuilder(
                      animation: _pulse,
                      builder: (context, child) => Container(
                        width: plus,
                        height: plus,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [brandMint, brandGreen],
                          ),
                          border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 4),
                          boxShadow: [
                            BoxShadow(
                              color: brandMint.withOpacity(.35 + .25 * _pulse.value),
                              blurRadius: 14 + 12 * _pulse.value,
                              spreadRadius: 1 + 2 * _pulse.value,
                            ),
                          ],
                        ),
                        child: child,
                      ),
                      child: AnimatedRotation(
                        turns: widget.addOpen ? .125 : 0,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutBack,
                        child: const Icon(Icons.add_rounded, color: Colors.white, size: 32),
                      ),
                    ),
                  ),
                ),
              ),
            ]);
          }),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int i, double width) {
    final cs = Theme.of(context).colorScheme, on = i == widget.index, t = _tabs[i];
    final color = on ? cs.onPrimary : cs.onSurfaceVariant;
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        selected: on,
        label: t.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onTap(i),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedScale(
              scale: on ? 1.12 : 1,
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutBack,
              child: Icon(on ? t.active : t.icon, size: 24, color: color),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: on
                  ? Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(t.label,
                          maxLines: 1,
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: color, letterSpacing: .2)),
                    )
                  : const SizedBox.shrink(),
            ),
          ]),
        ),
      ),
    );
  }
}

class _AddSheet extends StatelessWidget {
  const _AddSheet({required this.onPick});
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    Widget tile(String emoji, String title, String sub, String action) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: Text(emoji, style: const TextStyle(fontSize: 28)),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(sub),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => onPick(action),
            ),
          ),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text("What's the move? 👀", style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          tile('✍️', 'Add an expense', 'Log it in 5 seconds', 'add'),
          tile('📩', 'Import from SMS', 'Auto-detect bank & UPI payments', 'sms'),
          tile('👥', 'Split with friends', 'Open your groups', 'split'),
        ]),
      ),
    );
  }
}
