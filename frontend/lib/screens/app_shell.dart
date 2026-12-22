
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/lends.dart';
import '../services/notify.dart';
import '../theme.dart';
import '../widgets/ai_chat_widget.dart';
import '../widgets/motion.dart';
import 'add_expense_screen.dart';
import 'cards_screen.dart';
import 'group_list_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'sms_import_screen.dart';

/// Logged-in app: five tabs behind a floating pill of round buttons, with add among them.
class AppShell extends StatefulWidget {
  const AppShell({Key? key}) : super(key: key);

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;
  final _visited = <int>{0}; // build a tab the first time it's opened, then keep its state

  @override
  void initState() {
    super.initState();
    Notify.tapped.addListener(_onNotification);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onNotification()); // the app was opened by one
  }

  @override
  void dispose() {
    Notify.tapped.removeListener(_onNotification);
    super.dispose();
  }

  /// A tapped "Sent ₹500 to Rahul. Lent it?" opens the lend form, filled in; "Spent any cash today?" opens Add
  /// expense with Cash picked. Reminders just open the app.
  Future<void> _onNotification() async {
    final payload = Notify.tapped.value;
    if (payload == null || !mounted) return;
    Notify.tapped.value = null;
    if (payload == cashPayload) {
      Navigator.push(
          context, MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {}, paidBy: 'Cash')));
      return;
    }
    await openLentPayload(context, payload);
  }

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
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => _AddSheet(onPick: (action) {
        Navigator.pop(ctx);
        switch (action) {
          case 'add':
            Navigator.push(context, MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {})));
          case 'schedule':
            Navigator.push(
                context, MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {}, schedule: true)));
          case 'sms':
            Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsImportScreen()));
          case 'split':
            _go(2);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onOpenTab: _go),
      const AiChatPage(),
      const GroupListScreen(),
      const ProfileScreen(),
      const CardsScreen(), // 4: added last so the tab numbers other screens use stay the same
    ];
    return Scaffold(
      extendBody: true, // content scrolls under the floating pill; pages pad by MediaQuery.padding.bottom
      body: Stack(children: [
        for (var i = 0; i < pages.length; i++)
          if (_visited.contains(i))
            IgnorePointer(
              ignoring: i != _tab,
              child: AnimatedOpacity(
                opacity: i == _tab ? 1 : 0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                child: AnimatedSlide(
                  offset: i == _tab ? Offset.zero : const Offset(0, .02),
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  child: TickerMode(enabled: i == _tab, child: pages[i]),
                ),
              ),
            ),
      ]),
      bottomNavigationBar: _NavBar(index: _tab, onTap: _go, onAdd: _openAddSheet),
    );
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.index, required this.onTap, required this.onAdd});
  final int index;
  final ValueChanged<int> onTap;
  final VoidCallback onAdd;

  static const _tabs = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.auto_awesome_outlined, Icons.auto_awesome, 'Ask AI'),
    (Icons.groups_outlined, Icons.groups_rounded, 'Groups'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
    (Icons.credit_card_outlined, Icons.credit_card_rounded, 'Cards'),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // six circles: shrink them on narrow phones so they still fit the pill
    final size = ((MediaQuery.sizeOf(context).width - 48) / 6 - 4).clamp(44.0, 56.0);
    Widget tab(int i) {
      final (icon, active, label) = _tabs[i];
      final on = i == index;
      return _Round(
        size: size,
        label: label,
        selected: on,
        fill: on ? cs.onSurface : null,
        border: on ? null : cs.outline,
        onTap: () => onTap(i),
        child: Icon(on ? active : icon, size: 24, color: on ? cs.surface : cs.onSurface),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        // ponytail: solid bar, no live blur. A 20-sigma BackdropFilter re-blurred the page under the bar on
        // every scroll frame and dropped frames on mid-range phones; near-opaque looks the same for ~free.
        child: RepaintBoundary(
          child: Container(
              height: 72,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: cs.surface.withOpacity(.97),
                borderRadius: BorderRadius.circular(40),
                border: Border.all(color: cs.outline),
                boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 6))],
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                tab(0),
                tab(4),
                tab(1),
                _Round(
                  size: size,
                  label: 'Add',
                  fill: blockLime,
                  onTap: onAdd,
                  child: const Icon(Icons.add_rounded, size: 28, color: blockBlack),
                ),
                tab(2),
                tab(3),
              ]),
            ),
          ),
      ),
    );
  }
}

/// 56dp circle: filled when active, outlined otherwise.
class _Round extends StatelessWidget {
  const _Round(
      {required this.label, required this.onTap, required this.child, this.fill, this.border, this.selected = false, this.size = 56});
  final String label;
  final double size;
  final VoidCallback onTap;
  final Widget child;
  final Color? fill, border;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Tooltip(
          message: label,
          child: Pressable(
            scale: .88,
            child: AnimatedScale(
              scale: selected ? 1.06 : 1,
              duration: const Duration(milliseconds: 340),
              curve: Curves.easeOutBack,
              // fill and ring glide between tabs instead of snapping
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                width: size,
                height: size,
                decoration: ShapeDecoration(
                  color: fill ?? Colors.transparent,
                  shape: CircleBorder(side: BorderSide(color: border ?? Colors.transparent)),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onTap,
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
                        child: KeyedSubtree(key: ValueKey(selected), child: child),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Plain menu sheet, like WristCraft's: outline icon + label per row.
class _AddSheet extends StatelessWidget {
  const _AddSheet({required this.onPick});
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget row(IconData icon, String title, String sub, String action) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          leading: Icon(icon, size: 26),
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          subtitle: Text(sub, style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          onTap: () => onPick(action),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          row(Icons.edit_note_rounded, 'Add an expense', 'Amount, category, done', 'add'),
          row(Icons.event_repeat_rounded, 'Schedule a payment', 'Rent, EMIs, Netflix: adds itself on the day', 'schedule'),
          row(Icons.sms_outlined, 'Import from SMS', 'Bank and UPI payments from your inbox', 'sms'),
          row(Icons.groups_outlined, 'Split with friends', 'Open your groups', 'split'),
        ]),
      ),
    );
  }
}
