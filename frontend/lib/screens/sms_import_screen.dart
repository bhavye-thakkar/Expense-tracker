import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/sms_parser.dart';
import '../services/sms_service.dart';
import '../utils/constants.dart';
import '../theme.dart';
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
  _Row(this.t, this.category, this.byGemini, this.item);
  final ParsedTransaction t;
  String category;
  bool byGemini;
  final String? item; // what was probably bought ("Padika"), guessed from merchant + amount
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
    Map<String, ({String category, double confidence, bool fromGemini, String? item})> cats = {};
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
          _Row(t, _normalize(cats[t.smsId]?.category), cats[t.smsId]?.fromGemini ?? false, cats[t.smsId]?.item),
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
          description: r.item == null ? r.t.merchant : '${r.item} · ${r.t.merchant}',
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
          ? 'Imported ${picked.length} ${picked.length == 1 ? 'expense' : 'expenses'}'
          : 'Imported ${picked.length - failed}, $failed failed. Try those again later.'),
    ));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final selected = _rows.where((r) => r.selected).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Import from SMS')),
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
        return _busy(blockPeriwinkle, Icons.search_rounded, 'Scanning your inbox', 'Bank and UPI payments from the last 60 days');
      case _Stage.sorting:
        return _busy(blockLime, Icons.category_outlined, 'Sorting with Gemini', 'Picking a category for each payment');
      case _Stage.importing:
        return _busy(blockSalmon, Icons.download_rounded, 'Adding $_done of ${_rows.where((r) => r.selected).length}', 'Almost done');
      case _Stage.review:
        return _rows.isEmpty ? _allCaughtUp(cs) : _review(cs);
    }
  }

  Widget _permission(ColorScheme cs) => ListView(key: const ValueKey('p'), padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        const PageTitle('Read your bank SMS?',
            under: 'Spendscape turns debit, card and UPI messages into expenses. You review each one first.'),
        const SizedBox(height: 20),
        _point(blockForest, Icons.lock_outline_rounded, 'Messages are read on this phone only.'),
        const SizedBox(height: 12),
        _point(blockLime, Icons.receipt_long_outlined, 'Only amount, merchant and method are sent to sort categories.'),
        const SizedBox(height: 12),
        _point(blockPeriwinkle, Icons.block_rounded, 'OTPs, promos and personal chats are skipped.'),
        const SizedBox(height: 24),
        ElevatedButton(onPressed: _askPermission, child: const Text('Allow SMS access')),
      ]);

  Widget _point(Color color, IconData icon, String text) => Block(
        color: color,
        child: Row(children: [
          IconRing(icon),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.3))),
        ]),
      );

  Widget _busy(Color color, IconData icon, String title, String sub) => Padding(
        key: ValueKey(title),
        padding: const EdgeInsets.all(20),
        child: Align(
          alignment: Alignment.topCenter,
          child: Block(
            color: color,
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              IconRing(icon),
              const SizedBox(height: 40),
              Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.6)),
              const SizedBox(height: 4),
              Text(sub, style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 20),
              LinearProgressIndicator(
                color: inkOn(color),
                backgroundColor: inkOn(color).withOpacity(.15),
                borderRadius: BorderRadius.circular(4),
              ),
            ]),
          ),
        ),
      );

  Widget _allCaughtUp(ColorScheme cs) => Padding(
        key: const ValueKey('none'),
        padding: const EdgeInsets.all(20),
        child: Align(
          alignment: Alignment.topCenter,
          child: Block(
            color: blockLime,
            padding: const EdgeInsets.all(24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: const [
              IconRing(Icons.done_all_rounded),
              SizedBox(height: 40),
              Text('All caught up', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.6)),
              SizedBox(height: 4),
              Text('No new bank or UPI payments in your SMS from the last 60 days.', style: TextStyle(fontSize: 14)),
            ]),
          ),
        ),
      );

  Widget _review(ColorScheme cs) {
    final total = _rows.where((r) => r.selected).fold(0.0, (s, r) => s + r.t.amount);
    return ListView(key: const ValueKey('r'), padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), children: [
      PageTitle('${_rows.length} ${_rows.length == 1 ? 'payment' : 'payments'}', under: '${money(total)} selected'),
      if (_note != null) ...[
        const SizedBox(height: 6),
        Text(_note!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
      ],
      const SizedBox(height: 16),
      for (final r in _rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => r.selected = !r.selected),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 16, 12),
                child: Row(children: [
                  Checkbox(
                    value: r.selected,
                    shape: const CircleBorder(),
                    activeColor: cs.onSurface,
                    checkColor: cs.surface,
                    onChanged: (v) => setState(() => r.selected = v ?? false),
                  ),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.t.merchant,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text('${friendlyDate(r.t.date)} · ${r.t.paymentMethod}',
                          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                      if (r.item != null) ...[
                        const SizedBox(height: 4),
                        Text('Probably: ${r.item}',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      ],
                      const SizedBox(height: 8),
                      PopupMenuButton<String>(
                        tooltip: 'Change category',
                        onSelected: (c) => setState(() {
                          r.category = c;
                          r.byGemini = false;
                        }),
                        itemBuilder: (_) => [
                          for (final c in _categories)
                            PopupMenuItem(
                              value: c,
                              child: Row(children: [Icon(iconFor(c), size: 20), const SizedBox(width: 12), Text(c)]),
                            ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                          decoration: ShapeDecoration(color: colorFor(r.category), shape: const StadiumBorder()),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(iconFor(r.category), size: 16, color: inkOn(colorFor(r.category))),
                            const SizedBox(width: 6),
                            Text(
                              r.byGemini ? '${r.category} · by Gemini' : r.category,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13, color: inkOn(colorFor(r.category))),
                            ),
                            Icon(Icons.arrow_drop_down_rounded, size: 20, color: inkOn(colorFor(r.category))),
                          ]),
                        ),
                      ),
                    ]),
                  ),
                  Text('-${money(r.t.amount)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}
