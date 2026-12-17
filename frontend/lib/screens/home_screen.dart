import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../screens/add_expense_screen.dart';
import '../screens/login_screen.dart';
import '../services/api_service.dart';
import '../services/budgets.dart';
import '../services/home_widgets.dart';
import '../services/regular_payments.dart';
import '../services/sms_service.dart';
import '../services/tags.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/analytics_bento.dart';
import '../widgets/expense_sheet.dart';
import 'app_shell.dart';
import 'cards_screen.dart';
import 'sms_import_screen.dart';

/// Home: greeting, SMS nudge, the analytics bento over every expense, then the expense list.
class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key, this.onOpenTab}) : super(key: key);

  /// Lets the header buttons jump to another tab of the shell.
  final ValueChanged<int>? onOpenTab;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final ApiService _apiService = ApiService();
  List<Expense> _expenses = [];
  bool _isLoading = false;
  int _newSms = 0;
  bool _smsNeedsDate = false; // SMS allowed but no start date picked: the bar asks for one
  DateTime _lastCheck = DateTime(2000);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SmsService.received.addListener(_onNewSms);
    ApiService.changes.addListener(_loadExpenses);
    Prefs.currency.addListener(_rebuild);
    Tags.list.addListener(_rebuild);
    Budgets.sync(); // after a login too: this screen opens right after it
    // after the first frame: _loadExpenses may navigate to login, which can't happen inside initState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadExpenses();
      _loadProfile();
      _checkSms();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SmsService.received.removeListener(_onNewSms);
    ApiService.changes.removeListener(_loadExpenses);
    Prefs.currency.removeListener(_rebuild);
    Tags.list.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  /// Back from paying in GPay / PhonePe: add that payment from its SMS now (and ask "Lent it?" if it went to
  /// a person), instead of on the next launch. At most every 30 s, since pickers and dialogs resume it too.
  // The SMS app writes the message to the inbox a moment after it arrives: wait, then import it.
  void _onNewSms() => Future.delayed(const Duration(seconds: 6), () {
        if (mounted) _checkSms();
      });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && DateTime.now().difference(_lastCheck).inSeconds > 30) _checkSms();
  }

  Future<void> _loadProfile() async {
    if (_apiService.me != null) return;
    try {
      await _apiService.getMe();
      if (mounted) setState(() {});
    } catch (_) {/* title falls back to "Welcome" */}
  }

  /// Adds new SMS payments (last 15 days), then regular payments that came due, and says what it added;
  /// the bar only shows SMS payments that couldn't be saved this time. SMS first, so a regular payment
  /// the bank already texted about is seen as "already there".
  Future<void> _checkSms() async {
    _lastCheck = DateTime.now();
    final added = await autoImportSms();
    if (added.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(smsAddedMessage(added))));
    }
    final regular = await addDueRegularPayments();
    if (regular.added > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(regularAddedMessage(regular))));
    }
    final n = await pendingSmsCount();
    final needsDate = await smsNeedsDate();
    if (mounted) {
      setState(() {
        _newSms = n;
        _smsNeedsDate = needsDate;
      });
    }
  }

  Future<void> _loadExpenses() async {
    if (!mounted) return;
    setState(() => _isLoading = _expenses.isEmpty);
    try {
      if (!_apiService.isAuthenticated) {
        _navigateToLogin();
        return;
      }
      final expenses = await _apiService.getExpenses();
      expenses.sort((a, b) => b.date.compareTo(a.date));
      if (mounted) setState(() => _expenses = expenses);
      HomeWidgets.spend(expenses, DateTime.now());
      Budgets.check(expenses, DateTime.now());
    } catch (e) {
      if (mounted) {
        if (e.toString().contains('Unauthorized')) {
          _navigateToLogin();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load expenses: $e')));
        }
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _navigateToLogin() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (context) => LoginScreen(
          onLoginSuccess: () => Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const AppShell()),
            (_) => false,
          ),
        ),
      ),
      (_) => false,
    );
  }

  void _showAddExpenseScreen() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {})));
  }

  Future<void> _openSms() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsImportScreen()));
    _checkSms();
  }

  /// Swiped away: hidden at once, deleted on the server only if Undo isn't tapped.
  void _deleteExpense(Expense expense, int index) {
    HapticFeedback.mediumImpact();
    showUndo(context, 'Expense deleted',
        undo: () {
          if (mounted) setState(() => _expenses.insert(min(index, _expenses.length), expense));
        },
        commit: () => _apiService.deleteExpense(expense.id!));
  }

  String get _greeting {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning,';
    if (h < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  String get _firstName {
    final n = (_apiService.me?['full_name'] as String?)?.trim() ?? '';
    return n.isEmpty ? '' : n.split(' ').first;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final now = DateTime.now();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: cs.onSurface,
          onRefresh: () async {
            await _loadExpenses();
            await _checkSms();
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                sliver: SliverList.list(children: [
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    RoundButton(
                      icon: Icons.sms_outlined,
                      label: 'Payments found in SMS',
                      badge: _newSms,
                      fill: cs.surfaceContainerHighest,
                      onTap: _openSms,
                    ),
                    const SizedBox(width: 12),
                    RoundButton(
                      icon: Icons.person_rounded,
                      label: 'Profile',
                      fill: blockPeach,
                      onTap: () => widget.onOpenTab?.call(3),
                    ),
                  ]),
                  const SizedBox(height: 16),
                  PageTitle(_firstName.isEmpty ? 'Welcome' : _firstName, over: _greeting),
                  const SizedBox(height: 20),
                  if (_newSms > 0 || _smsNeedsDate) ...[_smsBar(cs), const SizedBox(height: 12)],
                ]),
              ),
              // tiles moved here from the Cards tab (long-press one to move it back)
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverToBoxAdapter(child: CardsScreen(page: 'home')),
              ),
              if (_isLoading)
                const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
              else if (_expenses.isEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + bottom),
                  sliver: SliverToBoxAdapter(child: _empty()),
                )
              else ...[
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverToBoxAdapter(
                    child: AnalyticsBento(
                      headline: _spending(_expenses, now),
                      waves: _activity(_expenses, now),
                      categories: _categories(_expenses, now),
                      seasonality: _seasonality(_expenses, now),
                      initialPeriod: 1, // Month
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
                  sliver: SliverToBoxAdapter(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(child: Text('Recent', style: Theme.of(context).textTheme.headlineSmall)),
                      Text('${_expenses.length} ${_expenses.length == 1 ? 'expense' : 'expenses'}',
                          style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + bottom),
                  sliver: SliverList.builder(
                    itemCount: _expenses.length,
                    itemBuilder: (context, i) => _expenseRow(_expenses[i], cs),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Gray pill like WristCraft's "Connecting to your watch" bar.
  Widget _smsBar(ColorScheme cs) => Material(
        color: cs.surfaceContainerHighest,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: _openSms,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Row(children: [
              const Icon(Icons.sms_outlined, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                    _smsNeedsDate
                        ? 'From which date should we add your SMS payments?'
                        : '$_newSms new ${_newSms == 1 ? 'payment' : 'payments'} found in your SMS',
                    style: const TextStyle(fontSize: 15)),
              ),
              Text(_smsNeedsDate ? 'Pick' : 'Review', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );

  Widget _empty() => Block(
        color: blockIndigo,
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const IconRing(Icons.receipt_long_outlined),
          const SizedBox(height: 40),
          const Text('No expenses yet', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -.8)),
          const SizedBox(height: 6),
          Text('Add one by hand, or import the payments your bank texts you.',
              style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 24),
          Wrap(spacing: 12, runSpacing: 12, children: [
            FilledButton(onPressed: _showAddExpenseScreen, child: const Text('Add expense')),
            OutlinedButton(onPressed: _openSms, child: const Text('Import from SMS')),
          ]),
        ]),
      );

  Widget _expenseRow(Expense expense, ColorScheme cs) {
    final title = expense.description.isNotEmpty ? expense.description : expense.category;
    final color = colorFor(expense.category);
    return Dismissible(
      key: Key(expense.id.toString()),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFFE5484D), borderRadius: BorderRadius.circular(24)),
        child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
      ),
      onDismissed: (_) {
        final index = _expenses.indexOf(expense);
        setState(() => _expenses.remove(expense));
        if (expense.id != null) _deleteExpense(expense, index);
      },
      // a tap opens the payment (with Delete); a swipe still deletes it
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showExpenseSheet(context, expense, onDelete: () {
          final index = _expenses.indexOf(expense);
          setState(() => _expenses.remove(expense));
          if (expense.id != null) _deleteExpense(expense, index);
        }),
        child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Icon(iconFor(expense.category), size: 22, color: inkOn(color)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16, letterSpacing: -.2)),
              const SizedBox(height: 2),
              Text('${expense.category} · ${friendlyDate(expense.date)} · ${expense.paymentMethod}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              if (tagsOf(expense) case final tags when tags.isNotEmpty)
                Text(tags.map((t) => '#$t').join('  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.primary, fontSize: 13, fontWeight: FontWeight.w600)),
            ]),
          ),
          const SizedBox(width: 12),
          Text('-${money(expense.amount)}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, letterSpacing: -.2)),
        ]),
      ),
      ),
    );
  }
}

/* ---------------- bento data ---------------- */

const _timeFrames = ['Week', 'Month', 'Year'];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

bool _inTimeFrame(DateTime d, String timeFrame, DateTime now) {
  switch (timeFrame) {
    case 'Week':
      final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
      return !d.isBefore(monday) && d.isBefore(now.add(const Duration(days: 1)));
    case 'Month':
      return d.year == now.year && d.month == now.month;
    default:
      return d.year == now.year;
  }
}

(DateTime, DateTime) _previousWindow(String timeFrame, DateTime now) {
  switch (timeFrame) {
    case 'Week':
      final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
      return (DateTime(monday.year, monday.month, monday.day - 7), monday);
    case 'Month':
      return (DateTime(now.year, now.month - 1), DateTime(now.year, now.month));
    default:
      return (DateTime(now.year - 1), DateTime(now.year));
  }
}

bool _between(DateTime d, DateTime from, DateTime to) => !d.isBefore(from) && d.isBefore(to);
double _sum(Iterable<Expense> xs) => xs.fold(0.0, (s, e) => s + e.amount);
double? _pct(double current, double previous) => previous == 0 ? null : (current - previous) / previous * 100;
bool _isCard(String paymentMethod) => paymentMethod.toLowerCase().contains('card');

BentoHeadline _spending(List<Expense> xs, DateTime now) {
  final today = DateTime.utc(now.year, now.month, now.day);
  final start = today.subtract(const Duration(days: 29));
  final daily = List<double>.filled(30, 0);
  var count = 0;
  for (final e in xs) {
    final i = DateTime.utc(e.date.year, e.date.month, e.date.day).difference(start).inDays;
    if (i >= 0 && i < 30) {
      daily[i] += e.amount;
      count++;
    }
  }
  final total = daily.fold(0.0, (s, v) => s + v);
  final prevFrom = DateTime(now.year, now.month, now.day - 59), prevTo = DateTime(now.year, now.month, now.day - 29);
  final previous = _sum(xs.where((e) => _between(e.date, prevFrom, prevTo)));
  var running = 0.0;
  return BentoHeadline(
    label: 'Last 30 days',
    value: total,
    delta: _pct(total, previous),
    note: count == 0 ? 'Nothing spent yet' : 'Avg. expense ${bentoMoney(total / count)}',
    caption: 'Running total',
    series: [
      for (var i = 0; i < 30; i++)
        BentoPoint(DateFormat('MMM d').format(start.add(Duration(days: i))), running += daily[i]),
    ],
  );
}

BentoWaves _activity(List<Expense> xs, DateTime now) {
  final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
  final card = <List<double>>[], other = <List<double>>[];
  final counts = <int>[];
  for (var w = 0; w < 3; w++) {
    final from = DateTime(monday.year, monday.month, monday.day - 7 * w);
    final to = DateTime(from.year, from.month, from.day + 7);
    final top = List<double>.filled(7, 0), bottom = List<double>.filled(7, 0);
    var n = 0;
    for (final e in xs.where((e) => _between(e.date, from, to))) {
      (_isCard(e.paymentMethod) ? top : bottom)[e.date.weekday - 1] += e.amount;
      n++;
    }
    card.add(top);
    other.add(bottom);
    counts.add(n);
  }
  return BentoWaves(
    label: 'This week',
    count: counts[0],
    delta: _pct(counts[0].toDouble(), counts[1].toDouble()),
    note: 'Expenses by weekday, last 3 weeks',
    top: card,
    bottom: other,
    axis: _weekdays,
    topLabel: 'Card',
    bottomLabel: 'Cash & other',
  );
}

BentoCategories _categories(List<Expense> xs, DateTime now) {
  final inFrame = [
    for (final f in _timeFrames) xs.where((e) => _inTimeFrame(e.date, f, now)).toList(),
  ];
  final categories = <String>{for (final e in xs) e.category};
  String orDash(List<Expense> l, double Function(List<Expense>) f) => l.isEmpty ? '-' : bentoMoney(f(l));

  return BentoCategories(
    title: 'Categories',
    periods: [
      for (var i = 0; i < _timeFrames.length; i++)
        () {
          final total = _sum(inFrame[i]);
          final (from, to) = _previousWindow(_timeFrames[i], now);
          final previous = _sum(xs.where((e) => _between(e.date, from, to)));
          return BentoPeriod(_timeFrames[i], total,
              delta: _pct(total, previous), compare: 'vs ${bentoMoney(previous)} last ${_timeFrames[i].toLowerCase()}');
        }(),
    ],
    items: [
      for (final c in categories)
        BentoItem(c, [for (final l in inFrame) _sum(l.where((e) => e.category == c))], color: colorFor(c)),
    ],
    columns: ['Summary', ..._timeFrames],
    rows: [
      ('Total', [for (final l in inFrame) orDash(l, _sum)]),
      ('Average', [for (final l in inFrame) orDash(l, (l) => _sum(l) / l.length)]),
      ('Highest', [for (final l in inFrame) orDash(l, (l) => l.map((e) => e.amount).reduce((a, b) => a > b ? a : b))]),
    ],
  );
}

BentoSeasonality _seasonality(List<Expense> xs, DateTime now) {
  final years = <int>{for (final e in xs) e.date.year}.toList()..sort((a, b) => b.compareTo(a));
  double yearTotal(int y) => _sum(xs.where((e) => e.date.year == y));
  return BentoSeasonality(
    title: 'Seasonality',
    years: [
      for (final y in years.take(3))
        () {
          final months = List<double>.filled(12, 0);
          final methods = <String, double>{};
          var count = 0;
          for (final e in xs.where((e) => e.date.year == y)) {
            months[e.date.month - 1] += e.amount;
            methods.update(e.paymentMethod, (v) => v + e.amount, ifAbsent: () => e.amount);
            count++;
          }
          final total = months.fold(0.0, (s, v) => s + v), previous = yearTotal(y - 1);
          final avg = total / (y == now.year ? now.month : 12);
          final top = methods.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
          return BentoYear('$y', months, stats: [
            BentoStat('Monthly avg', avg, delta: _pct(avg, previous / 12), note: 'per month'),
            BentoStat('Year total', total, delta: _pct(total, previous), note: '$count expenses'),
          ], rows: [
            for (final m in top.take(3)) (m.key, bentoMoney(m.value)),
          ]);
        }(),
    ],
  );
}
