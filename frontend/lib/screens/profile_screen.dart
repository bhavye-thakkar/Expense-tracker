import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/regular_payments.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import 'app_shell.dart';
import 'login_screen.dart';
import 'sms_import_screen.dart';

/// "Your profile", laid out as WristCraft's: identity block, stat blocks, setting blocks.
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
        title: const Text('Your name'),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _api.updateMe(name);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Name updated')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _stopRegular(RegularPayment r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Stop "${r.name}"?'),
        content: const Text('It won\'t be added any more. The ones already added stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Stop')),
        ],
      ),
    );
    if (ok == true) await RegularPayments.remove(r.id);
  }

  /// "482915" -> "482 915", easier to read out.
  static String _spaced(String code) => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('Your expenses stay on the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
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
    const gap = SizedBox(height: 12);
    Widget pair(Widget a, Widget b) => IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Expanded(child: b),
          ]),
        );
    Widget title(String t) => Text(t, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -.3));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: cs.onSurface,
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: EdgeInsets.fromLTRB(20, 24, 20, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              const PageTitle('Your profile', under: 'Synced to your Spendscape account'),
              const SizedBox(height: 20),
              // identity, like WristCraft's "On your watch" block with its white inner tile
              Block(
                color: blockIndigo,
                onTap: _editName,
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const IconRing(Icons.person_outline_rounded),
                        const SizedBox(width: 12),
                        title('Signed in'),
                      ]),
                      const SizedBox(height: 28),
                      Text(name.isEmpty ? 'Add your name' : name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -.8, height: 1.1)),
                      const SizedBox(height: 4),
                      Text(email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: Colors.white.withOpacity(.75))),
                      const SizedBox(height: 2),
                      Text('Tap to edit name', style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(.75))),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 96,
                    height: 112,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      FittedBox(
                        child: Text('${_expenses.length}',
                            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: blockBlack)),
                      ),
                      const Text('Expenses', style: TextStyle(fontSize: 13, color: Color(0xFF6E6E6E))),
                    ]),
                  ),
                ]),
              ),
              gap,
              if (_api.me?['code'] != null) ...[
                Block(
                  color: blockAmber,
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: _api.me!['code']));
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Copied. Share it so friends can add you to a group')));
                  },
                  child: Row(children: [
                    const IconRing(Icons.tag_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        title('Your Spendscape number'),
                        const SizedBox(height: 2),
                        const Text('Friends add you to groups with it. Tap to copy', style: TextStyle(fontSize: 13)),
                      ]),
                    ),
                    Text(_spaced(_api.me!['code']),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 1,
                            fontFeatures: [FontFeature.tabularFigures()])),
                  ]),
                ),
                gap,
              ],
              pair(
                Block(
                  color: blockLime,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    title('This month'),
                    const SizedBox(height: 16),
                    LabelValue('Spent', money(month, decimals: 0), icon: Icons.payments_outlined),
                  ]),
                ),
                Block(
                  color: blockForest,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    title('Groups'),
                    const SizedBox(height: 16),
                    LabelValue('Joined', '$_groups', icon: Icons.groups_outlined),
                  ]),
                ),
              ),
              gap,
              ValueListenableBuilder<List<RegularPayment>>(
                valueListenable: RegularPayments.list,
                builder: (_, regular, __) => Block(
                  color: blockLavender,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const IconRing(Icons.event_repeat_rounded),
                      const SizedBox(width: 12),
                      title('Regular payments'),
                    ]),
                    const SizedBox(height: 12),
                    if (regular.isEmpty)
                      const Text('Rent, milk, Netflix… add one with + and pick how often it repeats. '
                          'It adds itself after that.', style: TextStyle(fontSize: 13))
                    else
                      for (final r in regular)
                        Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(r.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                              Text('${money(r.amount)} · ${r.paymentMethod} · every ${r.every} · '
                                  'next ${DateFormat('d MMM').format(r.next)}',
                                  style: const TextStyle(fontSize: 13)),
                            ]),
                          ),
                          IconButton(
                            tooltip: 'Stop ${r.name}',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => _stopRegular(r),
                          ),
                        ]),
                  ]),
                ),
              ),
              gap,
              Block(
                color: blockPeriwinkle,
                child: ValueListenableBuilder<ThemeMode>(
                  valueListenable: Prefs.themeMode,
                  builder: (_, mode, __) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [const IconRing(Icons.contrast_rounded), const SizedBox(width: 12), title('Appearance')]),
                    const SizedBox(height: 16),
                    Pills(
                      items: const ['Auto', 'Light', 'Dark'],
                      value: mode.index,
                      onChanged: (i) {
                        HapticFeedback.selectionClick();
                        Prefs.setThemeMode(ThemeMode.values[i]);
                      },
                    ),
                  ]),
                ),
              ),
              gap,
              Block(
                color: blockSalmon,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [const IconRing(Icons.currency_exchange_rounded), const SizedBox(width: 12), title('Currency')]),
                  const SizedBox(height: 16),
                  Pills(
                    items: Prefs.currencies,
                    value: Prefs.currencies.indexOf(Prefs.currency.value),
                    onChanged: (i) {
                      HapticFeedback.selectionClick();
                      Prefs.setCurrency(Prefs.currencies[i]);
                    },
                  ),
                ]),
              ),
              gap,
              Block(
                color: blockAmber,
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsImportScreen())),
                child: Row(children: [
                  const IconRing(Icons.sms_outlined),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      title('Import from SMS'),
                      const SizedBox(height: 2),
                      const Text('Bank and UPI payments, sorted by category', style: TextStyle(fontSize: 13)),
                    ]),
                  ),
                  const Icon(Icons.north_east_rounded),
                ]),
              ),
              gap,
              Block(
                color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF262626) : blockBlack,
                onTap: _logout,
                child: Row(children: [
                  const IconRing(Icons.logout_rounded),
                  const SizedBox(width: 12),
                  Expanded(child: title('Log out')),
                ]),
              ),
              const SizedBox(height: 20),
              Center(child: Text('Spendscape', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
            ],
          ),
        ),
      ),
    );
  }
}
