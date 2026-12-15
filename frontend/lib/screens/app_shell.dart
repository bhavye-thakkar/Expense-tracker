import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'add_expense_screen.dart';
import 'group_list_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'sms_import_screen.dart';
import 'statistics_screen.dart';

/// Logged-in app: four tabs behind a floating bottom bar with a raised + in the middle.
class AppShell extends StatefulWidget {
  const AppShell({Key? key}) : super(key: key);

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;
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
      bottomNavigationBar: _NavBar(index: _tab, onTap: _go, onAdd: _openAddSheet),
    );
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.index, required this.onTap, required this.onAdd});
  final int index;
  final ValueChanged<int> onTap;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
        child: Container(
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: cs.outlineVariant),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(.08), blurRadius: 24, offset: const Offset(0, 8))],
          ),
          child: Row(children: [
            _item(context, 0, Icons.home_outlined, Icons.home_rounded, 'Home'),
            _item(context, 1, Icons.insights_outlined, Icons.insights_rounded, 'Insights'),
            Semantics(
              button: true,
              label: 'Add',
              child: GestureDetector(
                onTap: onAdd,
                child: Container(
                  width: 54,
                  height: 54,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [cs.primary, Color.lerp(cs.primary, Colors.black, .25)!]),
                    boxShadow: [BoxShadow(color: cs.primary.withOpacity(.45), blurRadius: 16, offset: const Offset(0, 6))],
                  ),
                  child: Icon(Icons.add_rounded, color: cs.onPrimary, size: 30),
                ),
              ),
            ),
            _item(context, 2, Icons.groups_outlined, Icons.groups_rounded, 'Groups'),
            _item(context, 3, Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
          ]),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int i, IconData icon, IconData active, String label) {
    final cs = Theme.of(context).colorScheme, on = i == index;
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => onTap(i),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.symmetric(horizontal: on ? 16 : 8, vertical: 4),
              decoration: BoxDecoration(
                color: on ? cs.primaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Icon(on ? active : icon, size: 24, color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: TextStyle(
                fontSize: 11,
                fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                color: on ? cs.onSurface : cs.onSurfaceVariant,
              ),
              child: Text(label, maxLines: 1),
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
