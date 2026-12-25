import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/regular_payments.dart';
import '../services/tags.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/expense_sheet.dart';
import '../widgets/regular_sheet.dart';
import 'login_screen.dart';

/// The categories the Add screen offers (and Profile → Budgets).
const expenseCategories = ['Food', 'Transportation', 'Shopping', 'Bills', 'Entertainment', 'Health', 'Education', 'Other'];

/// The ways paid and how much, from a split's typed amounts (way -> text); blank and 0 are left out.
List<(String, double)> splitPayments(Map<String, String> parts) => [
      for (final MapEntry(key: way, value: t) in parts.entries)
        if ((double.tryParse(t.trim()) ?? 0) > 0) (way, double.parse(t.trim()))
    ];

/// What's wrong with splitting [total] into [parts] (way -> typed amount), or null when they add up.
String? splitProblem(double total, Map<String, String> parts) {
  final typed = [for (final t in parts.values) if (t.trim().isNotEmpty) double.tryParse(t.trim())];
  if (typed.any((n) => n == null || n < 0)) return 'Each amount must be a number';
  if (!typed.any((n) => n! > 0)) return 'Put the amount on at least one way';
  final left = total - typed.fold(0.0, (s, n) => s + n!);
  if (left.abs() < .005) return null;
  return left > 0 ? '${money(left)} still to put on a way' : '${money(-left)} more than the amount';
}

/// 200.0 -> "200", 57.5 -> "57.5": an amount as it's typed.
String _plain(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

class AddExpenseScreen extends StatefulWidget {
  final Function() onExpenseAdded;

  /// Filled in ahead, e.g. from a bill the AI read; the user checks it and saves.
  /// A saved expense (one with an id) is edited instead.
  final Expense? draft;

  /// How much of [draft] was paid each way ({'Cash': 200, 'UPI': 300}), when the bill or the user said so.
  final Map<String, double> parts;

  /// A regular payment to edit: its amount, note, category, how it's paid and how often.
  final RegularPayment? regular;

  /// Opened to schedule a payment: starts at every month from tomorrow, instead of once today.
  final bool schedule;

  /// How it was paid, picked ahead ('Cash' from the daily cash question).
  final String? paidBy;

  const AddExpenseScreen({
    Key? key,
    required this.onExpenseAdded,
    this.draft,
    this.parts = const {},
    this.regular,
    this.schedule = false,
    this.paidBy,
  }) : super(key: key);

  @override
  _AddExpenseScreenState createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  final _formKey = GlobalKey<FormState>();
  final _apiService = ApiService();
  bool _isLoading = false;

  String? _selectedCategory;
  String? _selectedPaymentMethod;
  DateTime _selectedDate = DateTime.now();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();

  final _categories = [...expenseCategories];

  // Cash and UPI are the two big buttons; these are the small ones under them.
  final _otherMethods = ['Debit Card', 'Credit Card', 'Net Banking', 'Other'];
  String _repeat = repeatChoices.first;
  final _everyController = TextEditingController(text: '2'); // Custom: every N ...
  String _everyUnit = 'week'; // ... days / weeks / months
  final _timesController = TextEditingController(); // stop after N payments; empty = no end
  int? _onDay; // monthly: the date of the month picked (31 = last day); null: the start date's
  final _tags = <String>{}; // picked by hand
  // Paid partly one way, partly another (₹300 cash + ₹200 UPI): saved as one expense per way, so every card's
  // and UPI's total stays right. Not offered when editing: an edit changes one of those payments.
  bool _split = false;
  late final _parts = {for (final m in ['Cash', 'UPI', ..._otherMethods]) m: TextEditingController()};
  Map<String, String> get _partTexts => {for (final MapEntry(:key, :value) in _parts.entries) key: value.text};

  Expense? _online; // the saved payment picked as the bill's online part: it isn't added, nor asked about, again

  final _saved = <(String, double)>{}; // ways saved before another one failed: Save again skips them

  // Loaded while the form is filled in, for the "already there?" check on save.
  late Future<List<Expense>> _existing = _loadExisting();
  int _existingAt = 0; // ApiService.changes when it was loaded
  Future<List<Expense>> _loadExisting() {
    _existingAt = ApiService.changes.value;
    return _apiService.getExpenses().catchError((_) => <Expense>[]);
  }

  @override
  void initState() {
    super.initState();
    _existing; // start loading now
    _selectedPaymentMethod = widget.paidBy;
    if (widget.schedule) {
      final now = DateTime.now();
      _repeat = 'Every month';
      _selectedDate = DateTime(now.year, now.month, now.day + 1);
    }
    final d = widget.draft;
    if (d != null) {
      // an edit keeps a category or payment method the pills don't have (one from an SMS import)
      if (_editing && !_categories.contains(d.category)) _categories.add(d.category);
      if (_editing && !['Cash', 'UPI', ..._otherMethods].contains(d.paymentMethod)) _otherMethods.add(d.paymentMethod);
      _amountController.text = _plain(d.amount);
      _descriptionController.text = d.description.replaceFirst(regularMark, '');
      _selectedCategory = _categories.contains(d.category) ? d.category : 'Other';
      if (['Cash', 'UPI', ..._otherMethods].contains(d.paymentMethod)) _selectedPaymentMethod = d.paymentMethod;
      _selectedDate = d.date;
      _tags.addAll(d.tags);
      _split = widget.parts.length > 1;
      for (final MapEntry(key: way, value: a) in widget.parts.entries) {
        _parts[way]?.text = _plain(a);
      }
    }
    final r = widget.regular;
    if (r != null) {
      if (!_categories.contains(r.category)) _categories.add(r.category);
      if (!['Cash', 'UPI', ..._otherMethods].contains(r.paymentMethod)) _otherMethods.add(r.paymentMethod);
      _amountController.text = _plain(r.amount);
      _descriptionController.text = r.name == r.category ? '' : r.name;
      _selectedCategory = r.category;
      _selectedPaymentMethod = r.paymentMethod;
      _selectedDate = r.next;
      _onDay = r.onDay;
      _tags.addAll(r.tags);
      _repeat = r.times == 1
          ? repeatChoices.first
          : r.interval != 1
              ? 'Custom'
              : const {'day': 'Every day', 'week': 'Every week', 'month': 'Every month'}[r.every]!;
      _everyUnit = r.every;
      _everyController.text = '${r.interval}';
      if (r.times != null && r.times! > 1) _timesController.text = '${r.times! - r.done}'; // how many more
    }
  }

  bool get _editing => widget.draft?.id != null;
  bool get _bill => widget.draft != null && !_editing;
  bool get _editingRegular => widget.regular != null;

  bool get _later => DateUtils.dateOnly(_selectedDate).isAfter(DateUtils.dateOnly(DateTime.now()));

  /// 'day' | 'week' | 'month' and how many of them between payments, for the picked repeat.
  (String, int) get _every => _repeat == 'Custom'
      ? (_everyUnit, int.tryParse(_everyController.text) ?? 1)
      : (const ['day', 'day', 'week', 'month'][repeatChoices.indexOf(_repeat)], 1);

  /// The first 3 dates the picked repeat falls on ("Mon 21 Dec").
  List<String> _nextDates() {
    final (every, interval) = _every;
    final r = RegularPayment(
        id: '', name: '', category: '', paymentMethod: '', amount: 0, every: every, interval: interval,
        start: DateUtils.dateOnly(_selectedDate), onDay: every == 'month' ? _onDay : null,
        times: int.tryParse(_timesController.text.trim()));
    return [for (var n = 0; n < 3 && (r.times == null || n < r.times!); n++) DateFormat('EEE d MMM').format(r.occurrence(n))];
  }

  /// "every 2 weeks", "every month".
  String get _howOften {
    final (unit, n) = _every;
    return 'every ${n == 1 ? unit : '$n ${unit}s'}';
  }

  Future<void> _selectDate(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus(); // else the keyboard pops back up when the picker closes
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 5), // a later day schedules it (with a reminder the day before)
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
        _onDay = null; // a date picked by hand sets the day of the month too
      });
    }
  }

  Future<void> _submitExpense() async {
    FocusManager.instance.primaryFocus?.unfocus(); // so "Already there?" closing doesn't bring the keyboard back
    if (_formKey.currentState!.validate()) {
      setState(() => _isLoading = true);

      try {
        if (!_apiService.isAuthenticated) {
          if (mounted) goToLogin(context);
          return;
        }

        final amount = double.parse(_amountController.text);
        final note = _descriptionController.text.trim();
        final name = note.isEmpty ? _selectedCategory! : note;
        if (_editingRegular) {
          final (every, interval) = _every;
          await RegularPayments.replace(rescheduled(widget.regular!,
              name: name,
              category: _selectedCategory!,
              paymentMethod: _selectedPaymentMethod!,
              amount: amount,
              from: DateUtils.dateOnly(_selectedDate),
              every: every,
              interval: interval,
              onDay: every == 'month' ? _onDay : null,
              timesLeft: _repeat == repeatChoices.first ? 1 : int.tryParse(_timesController.text.trim()),
              tags: _tags.toList()));
          if (!_later) unawaited(addDueRegularPayments()); // due today now: add it, not on the next open
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('🔁 Regular payment saved')));
            Navigator.pop(context);
          }
          return;
        }
        if (_editing) {
          final d = widget.draft!;
          await _apiService.updateExpense(d.id!, Expense(
            date: _selectedDate,
            category: _selectedCategory!,
            amount: amount,
            description: d.description.startsWith(regularMark) ? '$regularMark$name' : note,
            paymentMethod: _selectedPaymentMethod!,
            tags: _tags.toList(),
          ));
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Expense updated')));
            Navigator.pop(context);
          }
          return;
        }

        final repeats = _repeat != repeatChoices.first, later = _later;
        final times = repeats ? int.tryParse(_timesController.text.trim()) : 1;
        final payments = [
          for (final p in _split ? splitPayments(_partTexts) : [(_selectedPaymentMethod!, amount)])
            if (!_saved.contains(p)) p
        ];
        final kept = <(String, double)>{}; // already there: left as it is, only the others are added
        if (!later) {
          if (_existingAt != ApiService.changes.value) _existing = _loadExisting(); // say an SMS came in meanwhile
          final left = [...await _existing];
          for (final p in payments) {
            final (method, a) = p;
            final online = left.where((e) => e.id == _online?.id).firstOrNull;
            if (online != null && method != 'Cash' && (online.amount - a).abs() < .005) {
              kept.add(p);
              left.remove(online);
              continue;
            }
            // half cash, half online: the cash half is not the online payment of the same amount
            final found = findDuplicates(
                left.where((e) => !_split || (e.paymentMethod == 'Cash') == (method == 'Cash')), a, _selectedDate);
            if (found.isEmpty) continue;
            if (!mounted) return;
            final answer = await askSameOne(context, found, '${money(a)} by $method');
            if (answer == null) return;
            if (answer.same == null) continue;
            kept.add(p);
            left.remove(answer.same); // it stands in for one way only
          }
        }

        final day = DateUtils.dateOnly(_selectedDate);
        // ponytail: one request per way; if the second fails the first is in _saved, so a retry adds only the rest.
        // Leaving the form instead keeps the first. Save them in one request if that ever bites.
        for (final (i, p) in payments.indexed) {
          final (method, a) = p;
          Expense? first;
          if (!later && !kept.contains(p)) {
            first = await _apiService.createExpense(Expense(
              date: _selectedDate,
              category: _selectedCategory!,
              amount: a,
              description: repeats ? '$regularMark$name' : note,
              paymentMethod: method,
              tags: _tags.toList(),
            ));
          }
          // A later day, or more to come: the app adds them when it opens on their day, with a reminder the day before.
          if (later || times == null || times > 1) {
            final (every, interval) = _every;
            await RegularPayments.add(RegularPayment(
              id: '${DateTime.now().millisecondsSinceEpoch}$i',
              name: name,
              category: _selectedCategory!,
              paymentMethod: method,
              every: every,
              interval: interval,
              onDay: every == 'month' ? _onDay : null,
              times: times,
              amount: a,
              start: day,
              done: later ? 0 : 1, // added today (or already there), this one counts as the first
              added: [if (first?.id != null) first!.id!],
              tags: _tags.toList(),
            ));
          }
          _saved.add(p);
        }
        widget.onExpenseAdded();

        if (mounted) {
          final on = DateFormat('d MMM').format(day);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(!repeats
                  ? (later
                      ? '📅 Scheduled for $on. You get a reminder before it'
                      : kept.length == payments.length
                          ? 'It was already there, so nothing was added'
                          : kept.isNotEmpty
                              ? 'Added ${money(amount - kept.fold(0.0, (s, p) => s + p.$2))}. The rest was already there'
                              : payments.length > 1
                                  ? 'Added as ${payments.length} payments'
                                  : 'Expense added')
                  : later
                      ? '🔁 Starts $on, then adds itself $_howOften'
                      : '🔁 Saved. It adds itself $_howOften now')));
          Navigator.pop(context);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_editingRegular
                ? 'Could not save the regular payment: $e'
                : 'Could not ${_editing ? 'save' : 'add'} expense: $e')),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  /// Delete, in the top bar while editing. An expense goes with Undo; a schedule asks about its payments first.
  Future<void> _delete() async {
    if (_editing) {
      deleteWithUndo(context, widget.draft!);
      Navigator.pop(context);
      return;
    }
    setState(() => _isLoading = true); // the server may be slow to say what it already added
    final expenses = await _existing;
    if (!mounted) return;
    setState(() => _isLoading = false);
    if (await deleteRegular(context, widget.regular!, expenses) && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_editingRegular
            ? 'Edit scheduled payment'
            : _editing
                ? 'Edit expense'
                : widget.schedule
                    ? 'Schedule a payment'
                    : 'Add expense'),
        actions: [
          if (_editing || _editingRegular)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _isLoading ? null : _delete,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Amount, big, on a lime block
              Block(
                color: blockLime,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Row(children: [
                    IconRing(Icons.payments_outlined),
                    SizedBox(width: 12),
                    Text('Amount', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ]),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _amountController,
                    autofocus: true,
                    // "left to put on a way" and the bill's online part follow it
                    onChanged: (_) => _split || _bill ? setState(() {}) : null,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: -1.2, color: blockBlack),
                    cursorColor: blockBlack,
                    decoration: InputDecoration(
                      prefixText: '${Prefs.currency.value} ',
                      prefixStyle: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: blockBlack),
                      hintText: '0',
                      hintStyle: TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: blockBlack.withOpacity(.3)),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      errorStyle: const TextStyle(color: blockBlack, fontWeight: FontWeight.w600),
                    ),
                    validator: (value) {
                      if (value == null || value.isEmpty) return 'Enter an amount';
                      if (double.tryParse(value) == null) return 'That is not a number';
                      return null;
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 24),
              if (_bill && !_split) _paidOnline(),
              if (_split) _splitWays() else _paidWith(),
              if (!_editing && !_editingRegular) // a regular payment is paid one way
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _toggleSplit,
                    icon: Icon(_split ? Icons.close_rounded : Icons.call_split_rounded),
                    label: Text(_split ? 'Paid one way' : 'Paid more than one way? Split it'),
                  ),
                ),
              const SizedBox(height: 24),
              _choices('Category', _categories, _selectedCategory, (v) => setState(() => _selectedCategory = v),
                  icon: iconFor),
              const SizedBox(height: 24),
              if (widget.schedule || _editingRegular) ...[
                Text(_editingRegular ? 'Next payment on' : 'First payment on',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
                const SizedBox(height: 12),
              ],
              // Date, as a gray pill row
              Material(
                color: cs.surfaceContainerHighest,
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => _selectDate(context),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 20, 8),
                    child: Row(children: [
                      const IconRing(Icons.calendar_today_outlined),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(DateFormat('EEEE, d MMM').format(_selectedDate),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 12),
                      Text('Change', style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
              // an edit changes this one payment; repeats are set when adding
              if (!_editing) ...[
              const SizedBox(height: 24),
              const Text('Repeats', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
              const SizedBox(height: 12),
              Pills(
                items: repeatChoices,
                value: repeatChoices.indexOf(_repeat),
                onChanged: (i) => setState(() => _repeat = repeatChoices[i]),
              ),
              if (_repeat == 'Custom') ...[
                const SizedBox(height: 12),
                Row(children: [
                  const Text('Every', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 72,
                    child: TextFormField(
                      controller: _everyController,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      onChanged: (_) => setState(() {}),
                      validator: (v) => (int.tryParse(v ?? '') ?? 0) >= 1 ? null : '1 or more',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Pills(
                      items: const ['days', 'weeks', 'months'],
                      value: const ['day', 'week', 'month'].indexOf(_everyUnit),
                      onChanged: (i) => setState(() => _everyUnit = const ['day', 'week', 'month'][i]),
                    ),
                  ),
                ]),
              ],
              if (_repeat != repeatChoices.first && _every.$1 == 'week') ...[
                const SizedBox(height: 16),
                const Text('On', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Pills(
                  items: const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
                  value: _selectedDate.weekday - 1,
                  onChanged: (i) {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedDate = nextWeekday(DateTime.now(), i + 1));
                  },
                ),
              ],
              if (_repeat != repeatChoices.first && _every.$1 == 'month') ...[
                const SizedBox(height: 16),
                Row(children: [
                  const Expanded(
                      child: Text('On day of the month', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
                  DropdownButton<int>(
                    value: _onDay ?? _selectedDate.day,
                    borderRadius: BorderRadius.circular(16),
                    menuMaxHeight: 320,
                    items: [for (var d = 1; d <= 31; d++) DropdownMenuItem(value: d, child: Text(d == 31 ? '31 (last)' : '$d'))],
                    onChanged: (d) {
                      if (d == null) return;
                      HapticFeedback.selectionClick();
                      setState(() {
                        _onDay = d;
                        _selectedDate = nextMonthDay(DateTime.now(), d);
                      });
                    },
                  ),
                ]),
              ],
              if (_repeat != repeatChoices.first) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _timesController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Stop after how many payments? (optional)', hintText: '12 for a year of EMIs'),
                  validator: (v) => v == null || v.trim().isEmpty || (int.tryParse(v.trim()) ?? 0) >= 1
                      ? null
                      : 'A whole number, or leave it empty',
                ),
              ],
              if (_repeat != repeatChoices.first || _later)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      _repeat == repeatChoices.first
                          ? 'Added on its own on ${DateFormat('d MMM').format(_selectedDate)}, '
                              'with a reminder the day before.'
                          : 'Added on its own $_howOften from ${DateFormat('d MMM').format(_selectedDate)}'
                              '${(int.tryParse(_timesController.text.trim()) ?? 0) > 0 ? ', ${_timesController.text.trim()} times' : ''}'
                              '${_every == ('day', 1) ? '' : ', with a reminder the day before each'}. '
                              'Stop it any time in Profile.',
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ),
              if (_repeat != repeatChoices.first)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(spacing: 12, runSpacing: 4, children: [
                    Text('Next', style: mono(13, color: cs.onSurfaceVariant, weight: FontWeight.w500)),
                    for (final d in _nextDates())
                      Text(d, style: mono(13, color: Bento.of(context).accent, weight: FontWeight.w500)),
                  ]),
                ),
              ],
              const SizedBox(height: 24),
              const Text('Tags', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
              const SizedBox(height: 12),
              ValueListenableBuilder<List<TagRule>>(
                valueListenable: Tags.list,
                builder: (_, rules, __) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final r in rules)
                      _pill('#${r.name}', _tags.contains(r.name),
                          () => setState(() => _tags.contains(r.name) ? _tags.remove(r.name) : _tags.add(r.name))),
                    _pill('New tag', false, () async {
                      final t = await editTag(context);
                      if (t != null) setState(() => _tags.add(t.name));
                    }, icon: Icons.add_rounded),
                  ]),
                  if (rules.any((r) => r.words.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Tags whose words are in the note are added on their own.',
                          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                    ),
                ]),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _descriptionController,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
                textCapitalization: TextCapitalization.sentences,
                maxLines: 2,
                minLines: 1,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _isLoading ? null : _submitExpense,
                child: _isLoading
                    ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: cs.surface))
                    : Text(_editing || _editingRegular
                        ? 'Save changes'
                        : _later || widget.schedule
                            ? 'Schedule payment'
                            : 'Save expense'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Required single choice as a wrap of pills; the picked one is filled.
  Widget _choices(String label, List<String> items, String? value, ValueChanged<String> onPick,
      {IconData Function(String)? icon}) {
    final cs = Theme.of(context).colorScheme;
    return FormField<String>(
      initialValue: value,
      validator: (v) => v == null ? 'Pick one' : null,
      builder: (field) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final item in items)
            _pill(item, field.value == item, () {
              field.didChange(item);
              onPick(item);
            }, icon: icon?.call(item)),
        ]),
        if (field.hasError)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(field.errorText!, style: TextStyle(fontSize: 12, color: cs.error)),
          ),
      ]),
    );
  }

  /// One choice pill; the picked one is filled.
  Widget _pill(String text, bool on, VoidCallback onTap, {IconData? icon}) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? cs.onSurface : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: on ? cs.onSurface : cs.outline)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(icon == null ? 16 : 12, 10, 16, 10),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: on ? cs.surface : cs.onSurface),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? cs.surface : cs.onSurface)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _toggleSplit() {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _split = !_split;
      // start from the way already picked holding the whole amount; take some off it for the next way
      if (_split && _selectedPaymentMethod != null && _parts.values.every((c) => c.text.trim().isEmpty)) {
        _parts[_selectedPaymentMethod]?.text = _amountController.text.trim();
      }
    });
  }

  /// A bill shows only its total, but the online part of it is often here already, from the bank's SMS: offers that
  /// day's smaller online payments. Picking one splits the bill into it and the rest in cash.
  Widget _paidOnline() => FutureBuilder<List<Expense>>(
        future: _existing,
        builder: (context, saved) {
          final total = double.tryParse(_amountController.text) ?? 0, all = saved.data ?? const <Expense>[];
          final online = [
            for (final e in all)
              if (e.paymentMethod != 'Cash' && e.amount < total - .005 && DateUtils.isSameDay(e.date, _selectedDate)) e
          ];
          // the whole amount is there: that's asked about on Save
          if (online.isEmpty || findDuplicate(all, total, _selectedDate) != null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Was part of it paid online?',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
              const SizedBox(height: 4),
              Text('These are already added for that day. Tap the one from this bill and the rest goes in as cash.',
                  style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in online)
                  _pill('${money(e.amount)} ${e.paymentMethod} · ${e.description.isEmpty ? e.category : e.description}',
                      false, () => _restInCash(e, total), icon: iconFor(e.category)),
              ]),
            ]),
          );
        },
      );

  void _restInCash(Expense e, double total) {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _split = true;
      _online = e;
      for (final c in _parts.values) {
        c.clear();
      }
      (_parts[e.paymentMethod] ?? _parts['Other']!).text = _plain(e.amount);
      _parts['Cash']!.text = _plain(total - e.amount);
    });
  }

  /// Split: how much went each way. They must add up to the amount.
  Widget _splitWays() {
    final cs = Theme.of(context).colorScheme;
    return FormField<void>(
      validator: (_) {
        final total = double.tryParse(_amountController.text);
        return total == null ? null : splitProblem(total, _partTexts); // the amount field says what's wrong with it
      },
      builder: (field) {
        final total = double.tryParse(_amountController.text);
        final problem = total == null ? null : splitProblem(total, _partTexts);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('How much each way?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
          const SizedBox(height: 4),
          Text('Fill the ones you used. Each is saved as its own payment.',
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          for (final MapEntry(key: way, value: c) in _parts.entries)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Expanded(child: Text(way, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                SizedBox(
                  width: 150,
                  child: TextField(
                    controller: c,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.end,
                    decoration: InputDecoration(prefixText: '${Prefs.currency.value} ', hintText: '0', isDense: true),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ]),
            ),
          if (total != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(problem ?? 'Adds up to ${money(total)}',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: field.hasError && problem != null ? cs.error : cs.onSurfaceVariant)),
            ),
        ]);
      },
    );
  }

  /// "Cash or UPI?" as two big buttons, with cards and the rest as small pills under them. Required.
  Widget _paidWith() {
    final cs = Theme.of(context).colorScheme;
    return FormField<String>(
      initialValue: _selectedPaymentMethod,
      validator: (v) => v == null ? 'Cash or UPI?' : null,
      builder: (field) {
        void pick(String m) {
          HapticFeedback.selectionClick();
          field.didChange(m);
          setState(() => _selectedPaymentMethod = m);
        }

        Widget big(String m, IconData icon) {
          final on = field.value == m;
          final shape = RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24), side: BorderSide(color: on ? cs.onSurface : cs.outline));
          return Expanded(
            child: Semantics(
              button: true,
              selected: on,
              child: Material(
                color: on ? cs.onSurface : Colors.transparent,
                shape: shape,
                child: InkWell(
                  customBorder: shape,
                  onTap: () => pick(m),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Column(children: [
                      Icon(icon, size: 30, color: on ? cs.surface : cs.onSurface),
                      const SizedBox(height: 6),
                      Text(m,
                          style: TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700, color: on ? cs.surface : cs.onSurface)),
                    ]),
                  ),
                ),
              ),
            ),
          );
        }

        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Cash or UPI?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.3)),
          const SizedBox(height: 12),
          Row(children: [
            big('Cash', Icons.payments_outlined),
            const SizedBox(width: 12),
            big('UPI', Icons.qr_code_2_rounded),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in _otherMethods) _pill(m, field.value == m, () => pick(m)),
          ]),
          if (field.hasError)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(field.errorText!, style: TextStyle(fontSize: 12, color: cs.error)),
            ),
        ]);
      },
    );
  }
}
