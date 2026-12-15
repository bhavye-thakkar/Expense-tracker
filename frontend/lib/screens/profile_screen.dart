import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/ai_chat_widget.dart';
import 'app_shell.dart';
import 'login_screen.dart';
import 'sms_import_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({Key? key}) : super(key: key);

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _api = ApiService();
  List<Expense> _expenses = [];
  int _groups = 0;

  @override
  void initState() {
    super.initState();
    ApiService.changes.addListener(_load);
    Prefs.currency.addListener(_rebuild);
    _load();
  }

  @override
  void dispose() {
    ApiService.changes.removeListener(_load);
    Prefs.currency.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        _api.getMe(),
        _api.getExpenses(),
        _api.getUserGroups(),
      ]);
      if (!mounted) return;
      setState(() {
        _expenses = r[1] as List<Expense>;
        _groups = (r[2] as List).length;
      });
    } catch (_) {
      if (mounted) setState(() {});
    }
  }

  Future<void> _editName() async {
    final c = TextEditingController(text: _api.me?['full_name'] ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('What should we call you?'),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _api.updateMe(name);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Nice to meet you, $name 🤝')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text("Your data stays safe on the server. See you soon 👋"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
        ],
      ),
    );
    if (ok != true) return;
    await _api.logout();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (ctx) => LoginScreen(
          onLoginSuccess: () => Navigator.of(ctx).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const AppShell()),
            (_) => false,
          ),
        ),
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = (_api.me?['full_name'] as String?) ?? '';
    final email = (_api.me?['email'] as String?) ?? '';
    final now = DateTime.now();
    final month = _expenses
        .where((e) => e.date.year == now.year && e.date.month == now.month)
        .fold(0.0, (s, e) => s + e.amount);

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: EdgeInsets.fromLTRB(20, 4, 20, 28 + MediaQuery.of(context).padding.bottom),
          children: [
            // identity
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(children: [
                  Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [brandGreen, brandGreenDeep]),
                    ),
                    child: Text(name.isEmpty ? '🙂' : name[0].toUpperCase(),
                        style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name.isEmpty ? 'Loading…' : name,
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(email, style: TextStyle(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                  IconButton(onPressed: _editName, icon: const Icon(Icons.edit_rounded), tooltip: 'Edit name'),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            // stats
            Row(children: [
              _stat('This month', money(month, decimals: 0), '💸'),
              const SizedBox(width: 10),
              _stat('Expenses', '${_expenses.length}', '🧾'),
              const SizedBox(width: 10),
              _stat('Groups', '$_groups', '👥'),
            ]),
            const SizedBox(height: 22),
            _section('Vibes'),
            Card(
              child: Column(children: [
                ValueListenableBuilder<ThemeMode>(
                  valueListenable: Prefs.themeMode,
                  builder: (_, mode, __) => ListTile(
                    leading: const Text('🌓', style: TextStyle(fontSize: 22)),
                    title: const Text('Theme'),
                    subtitle: SegmentedButton<ThemeMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: ThemeMode.system, label: Text('Auto')),
                        ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                        ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                      ],
                      selected: {mode},
                      onSelectionChanged: (s) {
                        HapticFeedback.selectionClick();
                        Prefs.setThemeMode(s.first);
                      },
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Text('💱', style: TextStyle(fontSize: 22)),
                  title: const Text('Currency'),
                  subtitle: Wrap(spacing: 8, children: [
                    for (final c in Prefs.currencies)
                      ChoiceChip(
                        label: Text(c),
                        selected: Prefs.currency.value == c,
                        onSelected: (_) => Prefs.setCurrency(c),
                      ),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 22),
            _section('Smart stuff'),
            Card(
              child: Column(children: [
                ListTile(
                  leading: const Text('📩', style: TextStyle(fontSize: 22)),
                  title: const Text('Import from SMS'),
                  subtitle: const Text('Find bank & UPI payments and auto-categorize them'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsImportScreen())),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Text('✨', style: TextStyle(fontSize: 22)),
                  title: const Text('Ask AI'),
                  subtitle: const Text('Gemini-powered money buddy'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiChatPage())),
                ),
              ]),
            ),
            const SizedBox(height: 22),
            Card(
              child: ListTile(
                leading: Icon(Icons.logout_rounded, color: Colors.red.shade400),
                title: Text('Log out', style: TextStyle(color: Colors.red.shade400, fontWeight: FontWeight.w700)),
                onTap: _logout,
              ),
            ),
            const SizedBox(height: 18),
            Center(
              child: Text('Spendscape · made with 💚', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      );

  Widget _stat(String label, String value, String emoji) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
            child: Column(children: [
              Text(emoji, style: const TextStyle(fontSize: 20)),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
              ),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
            ]),
          ),
        ),
      );
}
