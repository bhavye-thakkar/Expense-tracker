import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/lends.dart';
import '../services/notify.dart';
import '../services/regular_payments.dart';
import '../services/sms_parser.dart';
import '../services/sms_service.dart';
import '../utils/constants.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/expense_sheet.dart';

/// "3 Dec 2026": the day SMS payments are imported from (see [Prefs.smsSince]).
String smsSinceLabel() => Prefs.smsSince == null ? '' : DateFormat('d MMM yyyy').format(Prefs.smsSince!);

/// True when SMS access is allowed but no start date was picked yet, so nothing is imported.
Future<bool> smsNeedsDate() async {
  try {
    return Prefs.smsSince == null && await SmsService.hasPermission();
  } catch (_) {
    return false;
  }
}

/// Debit transactions found in SMS since the picked date that haven't been added yet.
Future<List<ParsedTransaction>> _pendingTransactions() async {
  final since = Prefs.smsSince;
  if (since == null || !await SmsService.hasPermission()) return [];
  final sms = await SmsService.readInbox(since: since); // waits for an import that began with the app closed
  await Prefs.reloadImported(); // and that one marked what it added
  final debits = [
    for (final m in sms)
      if (parseSms(m.id, m.address, m.body, m.date) case final t? when t.isDebit) t
  ];
  // the same payment often arrives as two SMS (bank + UPI app); the other one may be imported already
  String key(ParsedTransaction t) => '${t.amount}|${t.merchant}|${t.date.millisecondsSinceEpoch ~/ 60000}';
  final seen = {for (final t in debits) if (Prefs.isImported(t.smsId)) key(t)};
  return [for (final t in debits) if (!Prefs.isImported(t.smsId) && seen.add(key(t))) t];
}

/// Payments still waiting in SMS (e.g. ones that failed to save last time). 0 without SMS access.
Future<int> pendingSmsCount() async {
  try {
    return (await _pendingTransactions()).length;
  } catch (_) {
    return 0;
  }
}

/// One expense that was added from an SMS.
typedef SmsAdded = ({ParsedTransaction t, String category, String? item});

/// A UPI / bank transfer that wasn't to a shop or for something bought: most likely money sent to a person,
/// so maybe a loan. (Gemini puts transfers to people in Others.)
// ponytail: heuristic; with Gemini down, any unknown UPI payee counts. It only asks, so a wrong guess costs a tap.
bool sentToAPerson(SmsAdded a) =>
    a.category == 'Others' &&
    a.t.tags.isEmpty &&
    (a.t.paymentMethod == 'UPI' || a.t.paymentMethod == 'Bank Transfer') &&
    a.t.merchant != 'Unknown';

bool _autoRunning = false;

/// Adds new bank / UPI debits since the picked date as expenses, no review step: category and "what you
/// probably bought" come from Gemini (keyword rules if it's down). Each SMS is added at most once.
/// Returns what was added; [] without SMS access or if a run is already going.
/// [ask]: is this SMS one of these payments, typed in by hand (see [askSameOne])? Without it, or closed without an
/// answer (null), the SMS isn't added but stays pending, so the home screen still offers it for review.
Future<List<SmsAdded>> autoImportSms(
    {Future<({Expense? same})?> Function(ParsedTransaction, List<Expense>)? ask}) async {
  if (_autoRunning) return [];
  _autoRunning = true;
  try {
    final api = ApiService(), added = <SmsAdded>[];
    var found = await _pendingTransactions();
    if (found.isEmpty) return added;
    final saved = await api.getExpenses();
    // A regular payment added earlier that day with the same amount is this SMS: don't add it twice.
    if (RegularPayments.list.value.isNotEmpty) {
      final regular = saved.where((e) => e.description.startsWith(regularMark)).toList();
      final already = found.where((t) => findDuplicate(regular, t.amount, t.date) != null).toList();
      await Prefs.markImported(already.map((t) => t.smsId));
      found = found.where((t) => !already.contains(t)).toList();
    }
    // One typed by hand may be this SMS, or another payment of the same amount (two ₹20 teas): ask. Left out: what
    // an SMS added, and what already stood in for one (both are marked 'expense:<id>').
    final typed = saved.where((e) => !Prefs.isImported('expense:${e.id}')).toList();
    final fresh = <ParsedTransaction>[];
    for (final t in found) {
      final there = findDuplicates(
          typed.where((e) => (e.paymentMethod == 'Cash') == (t.paymentMethod == 'Cash')), t.amount, t.date);
      final answer = there.isEmpty ? (same: null) : await ask?.call(t, there);
      if (answer == null) {
        ask = null; // closed: the rest can wait too
      } else if (answer.same case final e?) {
        typed.remove(e);
        await Prefs.markImported([t.smsId, 'expense:${e.id}']);
      } else {
        fresh.add(t);
      }
    }
    found = fresh;
    for (var i = 0; i < found.length; i += 100) {
      final batch = found.sublist(i, i + 100 > found.length ? found.length : i + 100); // server takes 100 a call
      Map<String, ({String category, double confidence, bool fromGemini, String? item})> cats = {};
      try {
        cats = await api.categorize({for (final t in batch) t.smsId: describe(t)});
      } catch (_) {/* AI down: they land in Others, with the merchant as the description */}
      for (final t in batch) {
        final c = cats[t.smsId];
        final category = t.tags.contains('EMI')
            ? 'Bills'
            : c != null && Constants.expenseCategories.contains(c.category)
                ? c.category
                : 'Others';
        try {
          final e = await api.createExpense(Expense(
            date: t.date,
            category: category,
            amount: t.amount,
            description: c?.item == null ? t.merchant : '${c!.item} · ${t.merchant}',
            paymentMethod: t.paymentMethod,
            tags: t.tags, // EMI, Auto-pay
          ));
          await Prefs.markImported([t.smsId, 'expense:${e.id}']); // right after saving, so a crash midway can't add it twice
          final a = (t: t, category: category, item: c?.item);
          added.add(a);
          // only fresh ones: a first import of the last 30 days shouldn't tell about every old payment
          if (DateTime.now().difference(t.date).inHours < 48) {
            final lent = sentToAPerson(a);
            await Notify.show(
                t.smsId,
                'Added by itself: ${money(t.amount)}',
                '${c?.item == null ? '' : '${c!.item} · '}${t.merchant} · ${t.paymentMethod} · in $category'
                    '${lent ? '. Lent it? Tap and we\'ll remind you to take it back.' : ''}',
                payload: lent ? lentPayload(t.merchant, t.amount, t.date) : null,
                added: true);
          }
        } catch (_) {/* not marked: it's retried on the next run */}
      }
    }
    return added;
  } catch (_) {
    return [];
  } finally {
    _autoRunning = false;
  }
}

/// "📩 Added 3 expenses from your SMS" / "📩 Added Padika · Shree Pan Parlour from your SMS".
String smsAddedMessage(List<SmsAdded> added) => added.length == 1
    ? '📩 Added ${added.first.item ?? added.first.t.merchant} (${money(added.first.t.amount)}) from your SMS'
    : '📩 Added ${added.length} expenses from your SMS';

class SmsImportScreen extends StatefulWidget {
  const SmsImportScreen({Key? key}) : super(key: key);

  @override
  State<SmsImportScreen> createState() => _SmsImportScreenState();
}

enum _Stage { checking, needPermission, pickDate, working, done }

class _SmsImportScreenState extends State<SmsImportScreen> {
  _Stage _stage = _Stage.checking;
  List<SmsAdded> _added = [];
  int _left = 0; // still in SMS: closed without an answer, or couldn't be saved

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (!await SmsService.hasPermission()) {
      if (mounted) setState(() => _stage = _Stage.needPermission);
      return;
    }
    if (Prefs.smsSince == null) {
      if (mounted) setState(() => _stage = _Stage.pickDate);
    } else {
      await _run();
    }
  }

  Future<void> _syncFrom(DateTime d) async {
    HapticFeedback.selectionClick();
    await Prefs.setSmsSince(d);
    await _run();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: Prefs.smsSince ?? now.subtract(const Duration(days: 15)),
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now,
      helpText: 'Sync SMS payments from',
    );
    if (d != null) await _syncFrom(d);
  }

  Future<void> _askPermission() async {
    HapticFeedback.selectionClick();
    if (await SmsService.requestPermission()) {
      await _start();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No worries, you can allow SMS access anytime from here.')),
      );
    }
  }

  Future<void> _run() async {
    setState(() => _stage = _Stage.working);
    final added = await autoImportSms(ask: _sameOne);
    final left = await pendingSmsCount();
    if (!mounted) return;
    setState(() {
      _added = added;
      _left = left;
      _stage = _Stage.done;
    });
    if (added.isNotEmpty) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(smsAddedMessage(added))));
    }
  }

  /// "Already there?", as on the Add expense screen.
  Future<({Expense? same})?> _sameOne(ParsedTransaction t, List<Expense> there) async => !mounted
      ? null
      : askSameOne(context, there, '${money(t.amount)} to ${t.merchant} (${t.paymentMethod}) from your SMS');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Import from SMS')),
      body: AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: _body(cs)),
    );
  }

  Widget _body(ColorScheme cs) {
    switch (_stage) {
      case _Stage.checking:
        return const Center(key: ValueKey('c'), child: CircularProgressIndicator());
      case _Stage.needPermission:
        return _permission(cs);
      case _Stage.pickDate:
        return _dateChoice();
      case _Stage.working:
        return _busy(blockLime, Icons.auto_awesome_outlined, 'Adding your payments',
            'Bank and UPI payments since ${smsSinceLabel()}, sorted by Gemini');
      case _Stage.done:
        return _added.isEmpty ? _allCaughtUp(cs) : _addedList(cs);
    }
  }

  Widget _permission(ColorScheme cs) => ListView(key: const ValueKey('p'), padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        PageTitle('Read your bank SMS?',
            under: 'Spendscape adds your debit, card and UPI payments from a date you pick '
                'as expenses automatically, and keeps adding new ones as they come.'),
        const SizedBox(height: 20),
        _point(blockForest, Icons.lock_outline_rounded, 'Messages are read on this phone only.'),
        const SizedBox(height: 12),
        _point(blockLime, Icons.receipt_long_outlined, 'Only amount, merchant and method are sent to sort categories.'),
        const SizedBox(height: 12),
        _point(blockPeriwinkle, Icons.block_rounded, 'OTPs, promos, refunds and personal chats are skipped.'),
        const SizedBox(height: 24),
        ElevatedButton(onPressed: _askPermission, child: const Text('Allow SMS access')),
      ]);

  /// "From which date?": quick picks, or any day up to a year back.
  Widget _dateChoice() {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    final quick = [
      ('Last 7 days', today.subtract(const Duration(days: 7)), blockLime),
      ('Last 15 days', today.subtract(const Duration(days: 15)), blockPeriwinkle),
      ('This month', DateTime(now.year, now.month, 1), blockSalmon),
      ('Last 30 days', today.subtract(const Duration(days: 30)), blockLavender),
    ];
    return ListView(key: const ValueKey('d'), padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
      const PageTitle('From which date?',
          under: 'Payments in your SMS from this day on are added as expenses. Older ones are left out.'),
      const SizedBox(height: 20),
      for (final (label, day, color) in quick)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Block(
            color: color,
            onTap: () => _syncFrom(day),
            child: Row(children: [
              const IconRing(Icons.event_outlined),
              const SizedBox(width: 14),
              Expanded(child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
              Text('from ${DateFormat('d MMM').format(day)}', style: const TextStyle(fontSize: 14)),
            ]),
          ),
        ),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        onPressed: _pickDate,
        icon: const Icon(Icons.calendar_month_outlined),
        label: const Text('Pick a date'),
      ),
    ]);
  }

  /// "From 3 Dec 2026 · Change date", under a finished import.
  Widget _sinceRow() => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => _stage = _Stage.pickDate),
          icon: const Icon(Icons.event_outlined, size: 18),
          label: Text('From ${smsSinceLabel()} · Change date'),
        ),
      );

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
              LinearProgressIndicator(borderRadius: BorderRadius.circular(4)),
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
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const IconRing(Icons.done_all_rounded),
              const SizedBox(height: 40),
              Text(_left == 0 ? 'All caught up' : '$_left ${_left == 1 ? 'payment' : 'payments'} left to check',
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.6)),
              const SizedBox(height: 4),
              Text(_left == 0
                      ? 'No new bank or UPI payments in your SMS since ${smsSinceLabel()}.'
                      : 'Not added yet. Open this page again to finish.',
                  style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 12),
              _sinceRow(),
            ]),
          ),
        ),
      );

  /// Read-only list of what was just added (they're already saved as expenses).
  Widget _addedList(ColorScheme cs) {
    final total = _added.fold(0.0, (s, a) => s + a.t.amount);
    return ListView(key: const ValueKey('r'), padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), children: [
      PageTitle('Added ${_added.length} ${_added.length == 1 ? 'expense' : 'expenses'}',
          under: '${money(total)} from your SMS since ${smsSinceLabel()}'),
      _sinceRow(),
      const SizedBox(height: 8),
      for (final a in _added)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.t.merchant,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('${friendlyDate(a.t.date)} · ${a.t.paymentMethod}',
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                    if (a.item != null) ...[
                      const SizedBox(height: 4),
                      Text('Probably: ${a.item}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ],
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
                      decoration: ShapeDecoration(color: colorFor(a.category), shape: const StadiumBorder()),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(iconFor(a.category), size: 16, color: inkOn(colorFor(a.category))),
                        const SizedBox(width: 6),
                        Text(a.category,
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: inkOn(colorFor(a.category)))),
                      ]),
                    ),
                  ]),
                ),
                Text('-${money(a.t.amount)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ),
    ]);
  }
}
