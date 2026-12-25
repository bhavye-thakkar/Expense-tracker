import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/budgets.dart';
import '../services/lends.dart';
import '../services/notify.dart';
import '../services/regular_payments.dart';
import '../services/tags.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/expense_sheet.dart';
import '../widgets/regular_sheet.dart';
import 'add_expense_screen.dart';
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
  bool _blocked = false; // this phone needs a switch before a closed app can notify

  @override
  void initState() {
    super.initState();
    ApiService.changes.addListener(_load);
    Prefs.currency.addListener(_rebuild);
    Notify.phoneBlocksClosedApps().then((b) {
      if (b && mounted) setState(() => _blocked = true);
    });
    _load();
  }

  @override
  void dispose() {
    ApiService.changes.removeListener(_load);
    Prefs.currency.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  /// A new time for daily notification [i]; picking one turns it on.
  Future<void> _pickTime(int i, Daily d) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: d.at ~/ 60, minute: d.at % 60));
    if (t != null) await Prefs.setDaily(i, (on: true, at: t.hour * 60 + t.minute));
  }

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

  /// One tag: its total and expenses, with Edit (its words) and Delete (with Undo).
  void _showTag(TagRule tag) {
    final items = _expenses.where((e) => hasTag(e, tag)).toList()..sort((a, b) => b.date.compareTo(a.date));
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .6,
        maxChildSize: .9,
        builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
          Text('#${tag.name}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.4)),
          const SizedBox(height: 4),
          Text('${items.length} ${items.length == 1 ? 'expense' : 'expenses'} · ${money(items.fold(0.0, (s, e) => s + e.amount))}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          Text(tag.words.isEmpty ? 'Tagged by hand only' : 'Added on its own for: ${tag.words.join(', ')}',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          const SizedBox(height: 8),
          Row(children: [
            TextButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await editTag(context, tag: tag);
              },
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit words'),
            ),
            TextButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Tags.remove(tag.name);
                showUndo(context, '#${tag.name} deleted', undo: () => Tags.put(tag), commit: () async {});
              },
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Delete'),
            ),
          ]),
          const Divider(),
          for (final e in items)
            InkWell(
              onTap: () {
                Navigator.pop(ctx);
                showExpenseSheet(context, e); // its Edit and Delete
              },
              child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Icon(iconFor(e.category), size: 20, color: cs.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.description.isNotEmpty ? e.description : e.category,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(friendlyDate(e.date), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                  ]),
                ),
                Text(money(e.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
            ),
        ]),
      ),
    );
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
    goToLogin(context);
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
                          style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
                      const SizedBox(height: 2),
                      Text('Tap to edit name', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 96,
                    height: 112,
                    decoration: BoxDecoration(color: blockLime, borderRadius: BorderRadius.circular(20)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      FittedBox(
                        child: Text('${_expenses.length}',
                            style: mono(30, color: Bento.ink)),
                      ),
                      Text('Expenses', style: TextStyle(fontSize: 13, color: Bento.ink.withOpacity(.7))),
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
              ValueListenableBuilder<List<TagRule>>(
                valueListenable: Tags.list,
                builder: (_, tags, __) => Block(
                  color: blockPeach,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const IconRing(Icons.sell_outlined),
                      const SizedBox(width: 12),
                      Expanded(child: title('Tags')),
                      IconButton(tooltip: 'New tag', icon: const Icon(Icons.add_rounded), onPressed: () => editTag(context)),
                    ]),
                    const SizedBox(height: 4),
                    if (tags.isEmpty)
                      const Text('Make your own, like Goa trip or Chai. Expenses with its words join it on their own.',
                          style: TextStyle(fontSize: 13))
                    else
                      for (final t in tags)
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _showTag(t),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(children: [
                              Expanded(
                                child: Text('#${t.name}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                              ),
                              Text(() {
                                final mine = _expenses.where((e) => hasTag(e, t));
                                return '${mine.length} · ${money(mine.fold(0.0, (s, e) => s + e.amount), decimals: 0)}';
                              }(), style: const TextStyle(fontSize: 14)),
                              const Icon(Icons.chevron_right_rounded),
                            ]),
                          ),
                        ),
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
                      Expanded(child: title('Scheduled payments')),
                      IconButton(
                        tooltip: 'Schedule a payment',
                        icon: const Icon(Icons.add_rounded),
                        onPressed: () => Navigator.push(context,
                            MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {}, schedule: true))),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    if (regular.isEmpty)
                      const Text('Rent, milk, Netflix… add one with + and pick how often it repeats. '
                          'It adds itself after that.', style: TextStyle(fontSize: 13))
                    else ...[
                      const Text('Tap one to edit or delete it.', style: TextStyle(fontSize: 13)),
                      for (final r in regular)
                        InkWell(
                          onTap: () => openRegular(context, r, _expenses),
                          child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(r.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                              Text('${money(r.amount)} · ${r.paymentMethod} · ${r.label} · '
                                  '${r.done == 0 ? 'on' : 'next'} ${DateFormat('d MMM').format(r.next)}',
                                  style: const TextStyle(fontSize: 13)),
                            ]),
                          ),
                          IconButton(
                            tooltip: 'Delete ${r.name}',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () => deleteRegular(context, r, _expenses),
                          ),
                        ]),
                        ),
                    ],
                  ]),
                ),
              ),
              gap,
              ValueListenableBuilder<List<Lend>>(
                valueListenable: Lends.list,
                builder: (_, lends, __) => Block(
                  color: blockForest,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const IconRing(Icons.handshake_outlined),
                      const SizedBox(width: 12),
                      Expanded(child: title('Money you lent')),
                      IconButton(
                        tooltip: 'Lent someone money',
                        icon: const Icon(Icons.add_rounded),
                        onPressed: () => addLend(context),
                      ),
                    ]),
                    const SizedBox(height: 4),
                    if (lends.isEmpty)
                      const Text('Lent someone money? Add it and get a reminder to take it back, 10 days later '
                          'or whenever you pick.', style: TextStyle(fontSize: 13))
                    else ...[
                      Text('${money(lends.fold(0.0, (s, l) => s + l.amount), decimals: 0)} to take back',
                          style: const TextStyle(fontSize: 13)),
                      for (final l in lends)
                        InkWell(
                          onTap: () => showEditDelete(context,
                              title: '${l.person} · ${money(l.amount)}',
                              subtitle: '${l.note.isEmpty ? '' : '${l.note} · '}lent ${friendlyDate(l.date).toLowerCase()}',
                              onEdit: () => addLend(context, lend: l),
                              onDelete: () {
                                Lends.remove(l.id);
                                showUndo(context, 'Deleted ${l.person} · ${money(l.amount)}',
                                    undo: () => Lends.add(l), commit: () async {});
                              }),
                          child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${l.person} · ${money(l.amount)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                              Text(
                                  '${l.note.isEmpty ? '' : '${l.note} · '}Lent ${friendlyDate(l.date)} · '
                                  '${l.remindOn.isAfter(DateTime.now()) ? 'reminder ${DateFormat('d MMM').format(l.remindOn)}' : 'due back'}',
                                  style: const TextStyle(fontSize: 13)),
                            ]),
                          ),
                          TextButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              Lends.remove(l.id);
                              showUndo(context, 'Got ${money(l.amount)} back from ${l.person}',
                                  undo: () => Lends.add(l), commit: () async {});
                            },
                            child: const Text('Got it back'),
                          ),
                        ]),
                        ),
                    ],
                  ]),
                ),
              ),
              gap,
              ValueListenableBuilder<Map<String, double>>(
                valueListenable: Budgets.map,
                builder: (_, budgets, __) => Block(
                  color: blockLavender,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const IconRing(Icons.savings_outlined),
                      const SizedBox(width: 12),
                      title('Budgets'),
                    ]),
                    const SizedBox(height: 4),
                    const Text('A monthly limit per category. You get an alert at 80% and when it runs out.',
                        style: TextStyle(fontSize: 13)),
                    for (final c in expenseCategories)
                      InkWell(
                        onTap: () => openBudget(context, c),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(children: [
                            Expanded(child: Text(c, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
                            Text(budgets[c] == null ? 'Set' : '${money(budgets[c]!, decimals: 0)} a month',
                                style: const TextStyle(fontSize: 14)),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
              gap,
              ValueListenableBuilder<List<(String, String)>>(
                valueListenable: Board.layout,
                builder: (_, layout, __) => Block(
                  color: blockAmber,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const IconRing(Icons.dashboard_customize_outlined),
                      const SizedBox(width: 12),
                      title('Tiles'),
                    ]),
                    const SizedBox(height: 4),
                    const Text('Where each tile shows. Long-press a tile to move it too.', style: TextStyle(fontSize: 13)),
                    for (final (id, page) in layout)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(Board.names[id]!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          Pills(
                            items: const ['Home', 'Cards', 'Off'],
                            value: Board.pages.indexOf(page),
                            onChanged: (i) {
                              HapticFeedback.selectionClick();
                              Board.move(id, Board.pages[i]);
                            },
                          ),
                        ]),
                      ),
                  ]),
                ),
              ),
              gap,
              Block(
                color: blockAmber,
                child: ValueListenableBuilder<List<Daily>>(
                  valueListenable: Prefs.daily,
                  builder: (_, daily, __) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const IconRing(Icons.notifications_none_rounded),
                      const SizedBox(width: 12),
                      Expanded(child: title('Daily notifications')),
                    ]),
                    const SizedBox(height: 4),
                    const Text('Tap a time to change it. Payments added from your SMS are told to you right away.',
                        style: TextStyle(fontSize: 13)),
                    const SizedBox(height: 8),
                    for (final (i, d) in daily.indexed)
                      Row(children: [
                        Expanded(
                          child: Text(const ['Paid in cash?', 'Paid in cash? (2nd)', 'End of the day'][i],
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        ),
                        TextButton(
                          onPressed: () => _pickTime(i, d),
                          child: Text(TimeOfDay(hour: d.at ~/ 60, minute: d.at % 60).format(context),
                              style: TextStyle(
                                  color: DefaultTextStyle.of(context).style.color,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700)),
                        ),
                        Switch(
                          value: d.on,
                          onChanged: (on) {
                            HapticFeedback.selectionClick();
                            Prefs.setDaily(i, (on: on, at: d.at));
                          },
                        ),
                      ]),
                    if (_blocked) ...[
                      const SizedBox(height: 8),
                      const Text(
                          'Not getting them? This phone stops closed apps from notifying. Switch Spendscape on in its '
                          'App Launch list.',
                          style: TextStyle(fontSize: 13)),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: Notify.openAutoStart,
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text('Open App Launch'),
                      ),
                    ],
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
                color: blockPeriwinkle,
                onTap: () => exportCsv(context, '/expenses/export', 'Spendscape expenses.csv'),
                child: Row(children: [
                  const IconRing(Icons.download_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      title('Export expenses'),
                      const SizedBox(height: 2),
                      const Text('Every expense as a CSV file, for Excel or Sheets', style: TextStyle(fontSize: 13)),
                    ]),
                  ),
                  const Icon(Icons.north_east_rounded),
                ]),
              ),
              gap,
              Block(
                color: blockSalmon,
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
