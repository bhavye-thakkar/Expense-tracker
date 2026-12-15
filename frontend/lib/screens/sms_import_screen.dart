import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/sms_parser.dart';
import '../services/sms_service.dart';
import '../utils/constants.dart';
import '../utils/prefs.dart';

const _lookback = Duration(days: 60);

/// Debit transactions found in SMS that haven't been reviewed yet.
Future<List<ParsedTransaction>> _pendingTransactions() async {
  if (!await SmsService.hasPermission()) return [];
  final sms = await SmsService.readInbox(since: DateTime.now().subtract(_lookback));
  final seen = <String>{};
  final out = <ParsedTransaction>[];
  for (final m in sms) {
    final t = parseSms(m.id, m.address, m.body, m.date);
    if (t == null || !t.isDebit || Prefs.isImported(t.smsId)) continue;
    // the same payment often arrives as two SMS (bank + UPI app)
    final key = '${t.amount}|${t.merchant}|${t.date.millisecondsSinceEpoch ~/ 60000}';
    if (seen.add(key)) out.add(t);
  }
  return out;
}

/// For Home's "N new payments spotted" banner. 0 when SMS access isn't granted.
Future<int> pendingSmsCount() async {
  try {
    return (await _pendingTransactions()).length;
  } catch (_) {
    return 0;
  }
}

class SmsImportScreen extends StatefulWidget {
  const SmsImportScreen({Key? key}) : super(key: key);

  @override
  State<SmsImportScreen> createState() => _SmsImportScreenState();
}

enum _Stage { checking, needPermission, scanning, sorting, review, importing }

class _Row {
  _Row(this.t, this.category, this.byGemini);
  final ParsedTransaction t;
  String category;
  bool byGemini;
  bool selected = true;
}

class _SmsImportScreenState extends State<SmsImportScreen> {
  final _api = ApiService();
  _Stage _stage = _Stage.checking;
  List<_Row> _rows = [];
  String? _note; // e.g. "sorted by rules" when Gemini is unavailable
  int _done = 0;

  static final _categories = Constants.expenseCategories;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (!await SmsService.hasPermission()) {
      setState(() => _stage = _Stage.needPermission);
      return;
    }
    await _scan();
  }

  Future<void> _askPermission() async {
    HapticFeedback.selectionClick();
    if (await SmsService.requestPermission()) {
      await _scan();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No worries, you can allow SMS access anytime from here.')),
      );
    }
  }

  Future<void> _scan() async {
    setState(() => _stage = _Stage.scanning);
    final List<ParsedTransaction> found;
    try {
      found = await _pendingTransactions();
    } catch (e) {
      if (!mounted) return;
      setState(() => _stage = _Stage.needPermission);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("Couldn't read your SMS ($e). Try allowing access again.")));
      return;
    }
    if (!mounted) return;
    if (found.isEmpty) {
      setState(() {
        _rows = [];
        _stage = _Stage.review;
      });
      return;
    }
    setState(() => _stage = _Stage.sorting);
    Map<String, ({String category, double confidence, bool fromGemini})> cats = {};
    try {
      cats = await _api.categorize({for (final t in found) t.smsId: describe(t)});
      if (cats.values.every((c) => !c.fromGemini)) {
        _note = 'Sorted with built-in rules (Gemini key not set on the server). Tap a category to fix it.';
      }
    } catch (_) {
      _note = "Couldn't reach the AI sorter, so everything starts as Others. Tap a category to fix it.";
    }
    if (!mounted) return;
    setState(() {
      _rows = [
        for (final t in found)
          _Row(t, _normalize(cats[t.smsId]?.category), cats[t.smsId]?.fromGemini ?? false),
      ];
      _stage = _Stage.review;
    });
  }

  String _normalize(String? c) => c != null && _categories.contains(c) ? c : 'Others';

  Future<void> _import() async {
    final picked = _rows.where((r) => r.selected).toList();
    HapticFeedback.mediumImpact();
    setState(() {
      _stage = _Stage.importing;
      _done = 0;
    });
    var failed = 0;
    for (final r in picked) {
      try {
        await _api.createExpense(Expense(
          date: r.t.date,
          category: r.category,
          amount: r.t.amount,
          description: r.t.merchant,
          paymentMethod: r.t.paymentMethod,
        ));
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => _done++);
    }
    // Everything on screen counts as reviewed, imported or not, so it won't be suggested again.
    await Prefs.markImported(_rows.map((r) => r.t.smsId));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed == 0
          ? 'Imported ${picked.length} ${picked.length == 1 ? 'expense' : 'expenses'} 🎉'
          : 'Imported ${picked.length - failed}, $failed failed. Try those again later.'),
    ));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = _rows.where((r) => r.selected).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Import from SMS 📩')),
      body: AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: _body(cs)),
      bottomNavigationBar: _stage == _Stage.review && _rows.isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: ElevatedButton(
                  onPressed: selected == 0 ? null : _import,
                  child: Text('Import $selected ${selected == 1 ? 'expense' : 'expenses'}'),
                ),
              ),
            )
          : null,
    );
  }

  Widget _body(ColorScheme cs) {
    switch (_stage) {
      case _Stage.checking:
        return const Center(key: ValueKey('c'), child: CircularProgressIndicator());
      case _Stage.needPermission:
        return _permission(cs);
      case _Stage.scanning:
        return _busy('🔍', 'Scanning your inbox…', 'Looking for bank & UPI payments from the last 60 days');
      case _Stage.sorting:
        return _busy('✨', 'Sorting with Gemini…', 'Picking a category for each payment');
      case _Stage.importing:
        return _busy('📥', 'Adding $_done of ${_rows.where((r) => r.selected).length}…', 'Almost there');
      case _Stage.review:
        return _rows.isEmpty ? _allCaughtUp(cs) : _review(cs);
    }
  }

  Widget _permission(ColorScheme cs) => ListView(key: const ValueKey('p'), padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 20),
        const Center(child: Text('📩', style: TextStyle(fontSize: 64))),
        const SizedBox(height: 16),
        Text('Let us read your bank SMS?',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Text(
          'Spendscape finds debit, card and UPI payment messages and turns them into expenses for you. '
          'You review everything before it\'s added.',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _bullet('🔒', 'Your messages are read on this phone only.'),
              _bullet('🧾', 'Only "amount · merchant · method" is sent to sort categories.'),
              _bullet('🙅', 'OTPs, promos and personal chats are skipped.'),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        ElevatedButton(onPressed: _askPermission, child: const Text('Allow SMS access')),
      ]);

  Widget _bullet(String e, String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(e, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(child: Text(t, style: const TextStyle(height: 1.35))),
        ]),
      );

  Widget _busy(String emoji, String title, String sub) => Center(
        key: ValueKey(title),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(emoji, style: const TextStyle(fontSize: 52)),
          const SizedBox(height: 14),
          Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(sub, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 20),
          const SizedBox(width: 140, child: LinearProgressIndicator()),
        ]),
      );

  Widget _allCaughtUp(ColorScheme cs) => Center(
        key: const ValueKey('none'),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('🎉', style: TextStyle(fontSize: 56)),
            const SizedBox(height: 12),
            Text("You're all caught up",
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('No new bank or UPI payments in your SMS from the last 60 days.',
                textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
        ),
      );

  Widget _review(ColorScheme cs) {
    final total = _rows.where((r) => r.selected).fold(0.0, (s, r) => s + r.t.amount);
    return ListView(key: const ValueKey('r'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
      Text('Found ${_rows.length} ${_rows.length == 1 ? 'payment' : 'payments'} · ${money(total)} selected',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      if (_note != null) ...[
        const SizedBox(height: 6),
        Text(_note!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
      ],
      const SizedBox(height: 12),
      for (final r in _rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: () => setState(() => r.selected = !r.selected),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 10, 12, 10),
                child: Row(children: [
                  Checkbox(value: r.selected, onChanged: (v) => setState(() => r.selected = v ?? false)),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.t.merchant,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text('${friendlyDate(r.t.date)} · ${r.t.paymentMethod}',
                          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
                      const SizedBox(height: 6),
                      PopupMenuButton<String>(
                        tooltip: 'Change category',
                        onSelected: (c) => setState(() {
                          r.category = c;
                          r.byGemini = false;
                        }),
                        itemBuilder: (_) => [
                          for (final c in _categories) PopupMenuItem(value: c, child: Text('${emojiFor(c)}  $c')),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${emojiFor(r.category)} ${r.category}${r.byGemini ? '  ✨' : ''}  ▾',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: cs.onPrimaryContainer),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  Text('-${money(r.t.amount)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}
