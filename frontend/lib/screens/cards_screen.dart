import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/expense.dart';
import '../services/api_service.dart';
import '../services/budgets.dart';
import '../services/home_widgets.dart';
import '../services/lends.dart';
import '../services/regular_payments.dart';
import '../services/sms_parser.dart';
import '../services/sms_service.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/analytics_bento.dart' show smoothPath;
import '../widgets/expense_sheet.dart';
import '../widgets/regular_sheet.dart';
import '../widgets/motion.dart';
import 'add_expense_screen.dart';
import 'sms_import_screen.dart';

// ---------------------------------------------------------------------------------------------------------------
// The Cards tab: a dark bento with lime and lilac accents and mono figures, after the "web3 bento" the user picked.
// Each of its tiles maps to money here: net worth -> spent this month, cards -> cards and accounts from bank SMS,
// gas -> live fuel prices, portfolio vs ETH -> this period vs the one before, allocation -> categories, staking ->
// next scheduled payment, liquidity range -> today vs your usual day, block stream -> payment stream,
// onchain activity -> recent payments.
// ---------------------------------------------------------------------------------------------------------------

// Colors come from the app theme (see Bento in theme.dart), so this tab follows Light / Dark like every other.
Bento _b = Bento.dark; // set at the top of the builds below
Color get _bg => _b.bg;
Color get _tile => _b.tile;
Color get _line => _b.line;
Color get _fg => _b.fg;
Color get _muted => _b.muted;
Color get _accent => _b.accent;
Color get _accent2 => _b.accent2;
const _ink = Bento.ink; // on the solid lime tile
const _ease = Cubic(0.22, 1, 0.36, 1);
const _spring = Cubic(0.34, 1.35, 0.64, 1);

TextStyle _mono(double size, {Color? color, FontWeight weight = FontWeight.w600}) =>
    mono(size, color: color ?? _fg, weight: weight);

bool _still(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;
Duration _dur(BuildContext c, int ms) => _still(c) ? Duration.zero : Duration(milliseconds: ms);
double _sum(Iterable<Expense> es) => es.fold(0.0, (s, e) => s + e.amount);
bool _sameMonth(DateTime a, DateTime b) => a.year == b.year && a.month == b.month;

// ---- pure numbers (tested in test/unit/cards_test.dart) ----

/// Spend per day over the [days] days ending on [now]'s day, oldest first.
List<double> dailySpend(Iterable<Expense> es, DateTime now, int days) {
  final today = DateUtils.dateOnly(now), out = List.filled(days, 0.0);
  for (final e in es) {
    final i = days - 1 - (today.difference(DateUtils.dateOnly(e.date)).inHours / 24).round();
    if (i >= 0 && i < days) out[i] += e.amount;
  }
  return out;
}

List<double> runningTotal(List<double> xs) {
  var s = 0.0;
  return [for (final x in xs) s += x];
}

/// The middle half (25th to 75th percentile) of the days anything was spent; null with fewer than 4 such days.
(double, double)? usualDay(List<double> daily) {
  final spent = [
    for (final v in daily)
      if (v > 0) v
  ]..sort();
  if (spent.length < 4) return null;
  double at(double q) => spent[((spent.length - 1) * q).round()];
  return (at(.25), at(.75));
}

/// What the scheduled payments still take this month, from today on.
double dueThisMonth(List<RegularPayment> list, DateTime now) {
  final today = DateUtils.dateOnly(now);
  var total = 0.0;
  for (final r in list) {
    for (var n = r.done; r.times == null || n < r.times!; n++) {
      final d = r.occurrence(n);
      if (!_sameMonth(d, now) && d.isAfter(today)) break;
      if (!d.isBefore(today)) total += r.amount;
    }
  }
  return total;
}

// ---- screen ----

class CardsScreen extends StatefulWidget {
  const CardsScreen({super.key, this.page = 'cards'});

  /// 'cards': the Cards tab. 'home': just the tiles moved to Home, for the top of the Home page.
  final String page;

  @override
  State<CardsScreen> createState() => _CardsScreenState();
}

class _CardsScreenState extends State<CardsScreen> {
  final _api = ApiService();
  List<Expense> _expenses = []; // oldest first
  List<Account> _accounts = [];
  bool _loaded = false;
  int? _streamPick; // the payment-stream bar tapped, counted from the newest (0)

  @override
  void initState() {
    super.initState();
    ApiService.changes.addListener(_load);
    Prefs.currency.addListener(_rebuild);
    Budgets.map.addListener(_rebuild);
    Board.layout.addListener(_onBoard);
    _load();
  }

  @override
  void dispose() {
    ApiService.changes.removeListener(_load);
    Prefs.currency.removeListener(_rebuild);
    Budgets.map.removeListener(_rebuild);
    Board.layout.removeListener(_onBoard);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  // a tile moved here (or away): show it, loading the data first if this page had none
  void _onBoard() => _loaded ? _rebuild() : _load();

  Future<void> _load() async {
    if (Board.on(widget.page).isEmpty) return; // nothing here to show (Home, by default)
    var accounts = _accounts;
    try {
      if (await SmsService.hasPermission()) {
        final sms = await SmsService.readInbox(since: DateTime.now().subtract(const Duration(days: 90)), limit: 500);
        accounts = accountsIn([for (final m in sms) (id: m.id, address: m.address, body: m.body, date: m.date)]);
      }
    } catch (_) {/* no SMS: the stack shows payment methods instead */}
    try {
      final es = [...await _api.getExpenses()]..sort((a, b) => a.date.compareTo(b.date));
      if (_api.me == null) await _api.getMe();
      if (mounted) setState(() => _expenses = es);
    } catch (_) {/* offline: keep what's shown */}
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final name = ((_api.me?['full_name'] as String?) ?? '').trim().split(' ').first;
    final now = DateTime.now();
    Widget tile(String id) => switch (id) {
          'hero' => _hero(name.isEmpty ? 'there' : name, now),
          'cards' => _CardStack(faces: _faces(now)),
          'fuel' => const _FuelTile(),
          'trend' => _TrendTile(expenses: _expenses),
          'allocation' => _allocation(now),
          'next' => const _NextPaymentTile(),
          'usual' => _usualDay(now),
          'stream' => _stream(now),
          'budgets' => _budgets(now),
          _ => _activity(),
        };
    final ids = Board.on(widget.page);
    final tiles = [
      for (final id in ids)
        Padding(
          key: ValueKey(id), // keeps a tile's own state (fuel prices, range) when it moves
          padding: const EdgeInsets.only(bottom: 12),
          child: Entrance(
              child: Pressable(scale: .985, child: GestureDetector(onLongPress: () => _tileMenu(id), child: tile(id)))),
        ),
    ];
    if (widget.page != 'cards') {
      return ids.isEmpty || !_loaded ? const SizedBox.shrink() : Column(children: tiles);
    }
    return Theme(
      data: Theme.of(context), // the app's own Light / Dark bento
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: _accent,
            backgroundColor: _tile,
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: EdgeInsets.fromLTRB(16, 12, 16, 24 + MediaQuery.paddingOf(context).bottom),
              children: [
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  _chip(Row(mainAxisSize: MainAxisSize.min, children: [
                    _Dot(_accent),
                    const SizedBox(width: 8),
                    Text(DateFormat('MMMM').format(now),
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                  ])),
                  const SizedBox(width: 8),
                  _chip(Text(Prefs.currency.value == '₹' ? 'INR' : Prefs.currency.value, style: _mono(12, color: _bg)),
                      fill: _fg),
                ]),
                const SizedBox(height: 12),
                if (ids.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Every tile is on Home or turned off. Bring them back in Profile → Tiles.',
                        textAlign: TextAlign.center, style: TextStyle(color: _muted)),
                  )
                else if (!_loaded)
                  Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator(color: _accent)))
                else
                  ...tiles,
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Long-press: move the tile to the other page, up or down, or hide it.
  Future<void> _tileMenu(String id) async {
    HapticFeedback.mediumImpact();
    final here = Board.pageOf(id), other = here == 'home' ? 'cards' : 'home';
    final mates = Board.on(here), at = mates.indexOf(id);
    Widget item(IconData icon, String text, String result, {String? sub}) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: Icon(icon),
          title: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          subtitle: sub == null ? null : Text(sub),
          onTap: () => Navigator.pop(context, result),
        );
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(Board.names[id]!, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ),
          item(other == 'home' ? Icons.home_outlined : Icons.credit_card_outlined,
              'Move to ${other == 'home' ? 'Home' : 'Cards'}', other),
          if (at > 0) item(Icons.arrow_upward_rounded, 'Move up', 'up'),
          if (at < mates.length - 1) item(Icons.arrow_downward_rounded, 'Move down', 'down'),
          item(Icons.visibility_off_outlined, 'Hide', 'off', sub: 'Bring it back in Profile → Tiles'),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (pick == null) return;
    await switch (pick) { 'up' => Board.shift(id, -1), 'down' => Board.shift(id, 1), _ => Board.move(id, pick) };
    if (!mounted || pick == 'up' || pick == 'down') return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${Board.names[id]} ${pick == 'off' ? 'hidden' : 'moved to ${pick == 'home' ? 'Home' : 'Cards'}'}'),
      action: SnackBarAction(label: 'Undo', onPressed: () => Board.move(id, here)),
    ));
  }

  Widget _chip(Widget child, {Color? fill}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: ShapeDecoration(
            color: fill, shape: StadiumBorder(side: BorderSide(color: fill == null ? _line : Colors.transparent))),
        child: DefaultTextStyle.merge(style: TextStyle(color: _fg), child: child),
      );

  // Hero: greeting, spent this month, 30 days of daily spend.
  Widget _hero(String name, DateTime now) {
    final month = _sum(_expenses.where((e) => _sameMonth(e.date, now)));
    final lastMonth = DateTime(now.year, now.month - 1);
    final before = _sum(_expenses.where((e) => _sameMonth(e.date, lastMonth) && e.date.day <= now.day));
    final change = month - before, pct = before > 0 ? change / before * 100 : null;
    return _Tile(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text.rich(
          TextSpan(text: 'Hey, ', children: [TextSpan(text: name, style: TextStyle(color: _accent))]),
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -.8, height: 1.1),
        ),
        const SizedBox(height: 4),
        Text('Here’s your money month at a glance.', style: TextStyle(fontSize: 14, color: _muted)),
        const SizedBox(height: 20),
        Text('Spent this month', style: TextStyle(fontSize: 12, color: _muted)),
        const SizedBox(height: 6),
        _CountUp(month, _mono(36)),
        const SizedBox(height: 6),
        Text.rich(
            TextSpan(children: [
              TextSpan(
                text: '${change <= 0 ? '−' : '+'}${money(change.abs(), decimals: 0)}'
                    '${pct == null ? '' : ' (${pct.abs().toStringAsFixed(1)}%)'}',
                style: TextStyle(color: change <= 0 ? _accent : _accent2),
              ),
              TextSpan(text: ' vs last month so far', style: TextStyle(color: _muted)),
            ]),
            style: _mono(12, weight: FontWeight.w500)),
        const SizedBox(height: 22),
        _SpendStrip(daily: dailySpend(_expenses, now, 30), now: now),
      ]),
    );
  }

  /// The card stack: cards and accounts from bank SMS, by bank and kind (balance or limit from the newest SMS),
  /// else how money went out by payment method. Tapping the front one shows its own spending.
  List<_Face> _faces(DateTime now) {
    const looks = [
      (Color(0xFFF2B98A), Color(0xFFE0785F), Color(0xFF3A1D12)),
      (Color(0xFFCDB9F6), Color(0xFF8E6CE0), Color(0xFF221536)),
      (blockLime, Color(0xFF41D19C), Color(0xFF16300F)),
    ];
    final faces = <_Face>[];
    if (_accounts.isNotEmpty) {
      for (final a in _accounts.take(3)) {
        final when = a.seen == null ? '' : friendlyDate(a.seen!); // "used today", but "used Sunday"
        faces.add(_Face(
          label: a.bank,
          kind: a.kind,
          holder: '${a.kind} · used ${when == 'Today' || when == 'Yesterday' ? when.toLowerCase() : when}',
          balance:
              a.balance == null ? null : '${a.kind == 'Credit card' ? 'Limit ' : ''}${money(a.balance!, decimals: 0)}',
          items: [for (final t in a.debits) (name: t.merchant, amount: t.amount, date: t.date, expense: null)],
        ));
      }
    } else {
      final since = now.subtract(const Duration(days: 90)), byMethod = <String, List<Expense>>{};
      for (final e in _expenses.reversed.where((e) => e.date.isAfter(since))) {
        byMethod.putIfAbsent(e.paymentMethod, () => []).add(e);
      }
      final top = byMethod.entries.toList()..sort((a, b) => _sum(b.value).compareTo(_sum(a.value)));
      for (final m in top.take(3)) {
        final month = m.value.where((e) => _sameMonth(e.date, now));
        faces.add(_Face(
          label: m.key,
          kind: 'Paid by',
          holder: '${month.length} ${month.length == 1 ? 'payment' : 'payments'} this month',
          balance: money(_sum(month), decimals: 0),
          items: [
            for (final e in m.value)
              (
                name: e.description.isEmpty ? e.category : e.description.replaceFirst(regularMark, ''),
                amount: e.amount,
                date: e.date,
                expense: e,
              )
          ],
        ));
      }
      if (faces.isEmpty) {
        faces.add(const _Face(label: 'Your cards', kind: '', holder: 'Allow SMS and your cards show up here'));
      }
    }
    // most used in front (last), each with its own colors
    return [
      for (var i = faces.length - 1; i >= 0; i--)
        faces[i].look(looks[(faces.length - 1 - i) % looks.length],
            onTap: faces[i].kind.isEmpty ? _openSms : () => _showSpend(faces[i], now))
    ];
  }

  /// One card's (or payment method's) own spending: this month, the last 90 days, and each payment.
  void _showSpend(_Face f, DateTime now) {
    HapticFeedback.selectionClick();
    final month = f.items.where((i) => _sameMonth(i.date, now)).toList();
    double total(Iterable<_Pay> xs) => xs.fold(0.0, (s, i) => s + i.amount);
    Widget stat(String k, double v, int n) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: TextStyle(fontSize: 12, color: _muted)),
            const SizedBox(height: 4),
            Text(money(v, decimals: 0), style: _mono(22)),
            Text('$n ${n == 1 ? 'payment' : 'payments'}', style: _mono(11, color: _muted, weight: FontWeight.w400)),
          ]),
        );
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        maxChildSize: .92,
        builder: (ctx, scroll) =>
            ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
          Text(f.label, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -.4, color: _fg)),
          const SizedBox(height: 2),
          Text(f.holder, style: TextStyle(fontSize: 13, color: _muted)),
          const SizedBox(height: 20),
          Row(children: [
            stat('This month', total(month), month.length),
            stat('Last 90 days', total(f.items), f.items.length)
          ]),
          const SizedBox(height: 16),
          Divider(color: _line),
          if (f.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('No payments from it in the last 90 days.', style: TextStyle(color: _muted)),
            ),
          for (final i in f.items)
            InkWell(
              // a saved payment opens with Edit and Delete; a bank text is only shown
              onTap: i.expense == null
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      showExpenseSheet(context, i.expense!);
                    },
              child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(i.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _fg)),
                    Text(friendlyDate(i.date), style: TextStyle(fontSize: 12, color: _muted)),
                  ]),
                ),
                Text('−${money(i.amount)}', style: _mono(14, weight: FontWeight.w500)),
              ]),
            ),
            ),
        ]),
      ),
    );
  }

  void _openSms() => Navigator.push(context, MaterialPageRoute(builder: (_) => const SmsImportScreen()));

  // Allocation: this month by category, as a segmented bar.
  Widget _allocation(DateTime now) {
    final byCat = <String, double>{};
    for (final e in _expenses.where((e) => _sameMonth(e.date, now))) {
      byCat[e.category] = (byCat[e.category] ?? 0) + e.amount;
    }
    final sorted = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final parts = [
      for (final e in sorted.take(4)) (e.key, e.value),
      if (sorted.length > 4) ('Other', sorted.skip(4).fold(0.0, (s, e) => s + e.value)),
    ];
    return _Tile(
      title: 'Where it went',
      child: parts.isEmpty
          ? Text('Nothing spent this month yet.', style: TextStyle(color: _muted))
          : _Allocation(parts: parts),
    );
  }

  // This month per budgeted category, as bars that turn lilac at 80% of the limit. Tap one to change it.
  Widget _budgets(DateTime now) {
    final use = budgetUse(Budgets.map.value, _expenses, now);
    return _Tile(
      title: 'Budgets · ${DateFormat('MMMM').format(now)}',
      child: use.isEmpty
          ? Text('Set a monthly limit per category in Profile → Budgets.', style: TextStyle(color: _muted))
          : Column(children: [
              for (final (c, spent, limit) in use)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => openBudget(context, c),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(c, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                        Text('${money(spent, decimals: 0)} / ${money(limit, decimals: 0)}', style: _mono(12)),
                      ]),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (spent / limit).clamp(0.0, 1.0),
                          minHeight: 6,
                          backgroundColor: _line,
                          color: budgetLevel(spent, limit) == null ? _accent : _accent2,
                          semanticsLabel: '$c budget',
                          semanticsValue: '${(spent / limit * 100).round()}%',
                        ),
                      ),
                    ]),
                  ),
                ),
            ]),
    );
  }

  // Today vs the middle half of your spending days (the liquidity-range tile).
  Widget _usualDay(DateTime now) {
    final daily = dailySpend(_expenses, now, 61);
    final today = daily.last, range = usualDay(daily.sublist(0, 60));
    final biggest = dailySpend(_expenses.where((e) => _sameMonth(e.date, now)), now, now.day).fold(0.0, math.max);
    final state = range == null
        ? null
        : today > range.$2
            ? ('Above usual', _accent2)
            : today < range.$1
                ? ('Below usual', _accent)
                : ('In range', _accent);
    return _Tile(
      title: 'Today vs your usual day',
      action: state == null ? null : _Badge(state.$1, state.$2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _CountUp(today, _mono(22)),
        const SizedBox(height: 2),
        Text('spent today', style: _mono(11, color: _muted, weight: FontWeight.w400)),
        const SizedBox(height: 20),
        if (range == null)
          Text('Spend on a few more days and your usual range shows up here.',
              style: TextStyle(color: _muted, fontSize: 13))
        else
          _RangeBar(lo: range.$1, hi: range.$2, value: today),
        const SizedBox(height: 16),
        Text.rich(
            TextSpan(text: 'Biggest day this month ', children: [
              TextSpan(text: money(biggest, decimals: 0), style: _mono(12).copyWith(color: _fg)),
            ]),
            style: TextStyle(fontSize: 12, color: _muted)),
      ]),
    );
  }

  // Payment stream: the last 42 payments as bars, the newest one lit (the block-stream tile).
  Widget _stream(DateTime now) {
    final recent = _expenses.length > 42 ? _expenses.sublist(_expenses.length - 42) : _expenses;
    final month = _expenses.where((e) => now.difference(e.date).inDays < 30).toList();
    final last = recent.isEmpty ? null : recent.last;
    Widget stat(String k, String v) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: TextStyle(fontSize: 11, color: _muted)),
            const SizedBox(height: 3),
            Text(v, style: _mono(13), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        );
    return _Tile(
      title: 'Payment stream',
      action:
          last == null ? null : Text(friendlyDate(last.date), style: _mono(11, color: _muted, weight: FontWeight.w400)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('#${month.length}', style: _mono(22)),
        Text(
          last == null
              ? 'payments in 30 days'
              : _streamPick != null && _streamPick! < recent.length
                  ? () {
                      final e = recent[recent.length - 1 - _streamPick!];
                      return '${friendlyDate(e.date)} · ${money(e.amount, decimals: 0)} '
                          '${e.description.isEmpty ? e.category : e.description.replaceFirst(regularMark, '')}';
                    }()
                  : 'payments in 30 days · last ${money(last.amount, decimals: 0)} '
                      '${last.description.isEmpty ? last.category : last.description.replaceFirst(regularMark, '')}',
          style: _mono(11, color: _muted, weight: FontWeight.w400),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 64,
          child: _StreamBars(
            amounts: [for (final e in recent) e.amount],
            newest: last?.id,
            picked: _streamPick == null ? null : recent.length - 1 - _streamPick!,
            onPick: (i) {
              HapticFeedback.selectionClick();
              final fromNewest = recent.length - 1 - i;
              setState(() => _streamPick = _streamPick == fromNewest ? null : fromNewest);
            },
          ),
        ),
        const SizedBox(height: 14),
        Divider(height: 1, color: _line),
        const SizedBox(height: 12),
        Row(children: [
          stat('Avg payment', month.isEmpty ? '—' : money(_sum(month) / month.length, decimals: 0)),
          stat('Per day', (month.length / 30).toStringAsFixed(1)),
          stat('Biggest', month.isEmpty ? '—' : money(month.map((e) => e.amount).reduce(math.max), decimals: 0)),
        ]),
      ]),
    );
  }

  // Recent payments, newest first, with how they were paid and EMI / auto-pay / scheduled marks.
  Widget _activity() {
    final recent = _expenses.reversed.take(4).toList();
    IconData icon(String method) => switch (method) {
          'UPI' => Icons.qr_code_2_rounded,
          'Cash' => Icons.payments_outlined,
          'Credit Card' || 'Debit Card' => Icons.credit_card_rounded,
          'Bank Transfer' || 'Net Banking' => Icons.account_balance_outlined,
          _ => Icons.receipt_long_outlined,
        };
    (String, Color) status(Expense e) => e.tags.contains('EMI')
        ? ('EMI', _accent2)
        : e.tags.contains('Auto-pay')
            ? ('auto-pay', _accent)
            : e.description.startsWith(regularMark)
                ? ('scheduled', _accent)
                : (e.paymentMethod.toLowerCase(), _muted);
    return _Tile(
      title: 'Recent activity',
      child: recent.isEmpty
          ? Text('No payments yet.', style: TextStyle(color: _muted))
          : Column(children: [
              for (final e in recent)
                Entrance(
                  offset: 8,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => showExpenseSheet(context, e),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(12)),
                          child: Icon(icon(e.paymentMethod), size: 18, color: _fg),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(e.description.isEmpty ? e.category : e.description.replaceFirst(regularMark, ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: _fg)),
                            const SizedBox(height: 2),
                            Text('${e.category} · ${friendlyDate(e.date)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: _muted)),
                          ]),
                        ),
                        const SizedBox(width: 8),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text('−${money(e.amount)}', style: _mono(13, weight: FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text(status(e).$1, style: _mono(10, color: status(e).$2)),
                        ]),
                      ]),
                    ),
                  ),
                ),
            ]),
    );
  }
}

// ---- shared pieces ----

class _Tile extends StatelessWidget {
  const _Tile({this.title, this.action, required this.child});
  final String? title;
  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(20),
        decoration:
            BoxDecoration(color: _tile, borderRadius: BorderRadius.circular(26), border: Border.all(color: _line)),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: _fg),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null || action != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(children: [
                  Expanded(
                      child: Text(title ?? '',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: _muted))),
                  if (action != null) action!,
                ]),
              ),
            child,
          ]),
        ),
      );
}

class _Dot extends StatelessWidget {
  const _Dot(this.color, {this.size = 8});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: ShapeDecoration(color: color.withOpacity(.16), shape: const StadiumBorder()),
        child: Text(text, style: _mono(11, color: color)),
      );
}

class _CountUp extends StatelessWidget {
  const _CountUp(this.value, this.style);
  final double value;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value),
        duration: _dur(context, 1300),
        curve: Curves.easeOutQuart,
        builder: (_, v, __) => Text(money(v), style: style, maxLines: 1, softWrap: false),
      );
}

/// Runs 0 -> 1 once when first shown (instantly with reduced motion) and builds from it.
class _Grow extends StatefulWidget {
  const _Grow({super.key, required this.builder, this.ms = 1100});
  final Widget Function(double t) builder;
  final int ms;

  @override
  State<_Grow> createState() => _GrowState();
}

class _GrowState extends State<_Grow> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: widget.ms));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _c, builder: (_, __) => widget.builder(_c.value));
}

/// Mono pills, one picked ("1W 1M 1Y").
class _Pills extends StatelessWidget {
  const _Pills(this.options, this.value, this.onChanged);
  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(2),
        decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: _line))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final o in options)
            Semantics(
              button: true,
              selected: o == value,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (o == value) return;
                  HapticFeedback.selectionClick();
                  onChanged(o);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: ShapeDecoration(color: o == value ? _fg : Colors.transparent, shape: StadiumBorder()),
                  child: Text(o, style: _mono(11, color: o == value ? _bg : _muted, weight: FontWeight.w500)),
                ),
              ),
            ),
        ]),
      );
}

// ---- hero strip ----

class _SpendStrip extends StatefulWidget {
  const _SpendStrip({required this.daily, required this.now});
  final List<double> daily;
  final DateTime now;

  @override
  State<_SpendStrip> createState() => _SpendStripState();
}

class _SpendStripState extends State<_SpendStrip> {
  int? _hover;

  String _day(int i) => DateFormat('d MMM').format(widget.now.subtract(Duration(days: widget.daily.length - 1 - i)));

  void _at(double x, double w) =>
      setState(() => _hover = (x / w * widget.daily.length).floor().clamp(0, widget.daily.length - 1));

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final n = widget.daily.length;
    return Column(children: [
      LayoutBuilder(
        builder: (_, c) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            HapticFeedback.selectionClick();
            _at(d.localPosition.dx, c.maxWidth);
          },
          onHorizontalDragUpdate: (d) => _at(d.localPosition.dx, c.maxWidth),
          child: SizedBox(
            height: 64,
            width: double.infinity,
            child: _Grow(
              ms: 900 + 18 * n,
              builder: (t) => CustomPaint(painter: _StripPainter(widget.daily, t * (900 + 18 * n), _hover)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Text(_day(0), style: _mono(11, color: _muted, weight: FontWeight.w400)),
        Expanded(
          child: Text(
            _hover == null ? 'Daily spend' : '${_day(_hover!)} · ${money(widget.daily[_hover!], decimals: 0)}',
            textAlign: TextAlign.center,
            style: _mono(11, weight: FontWeight.w400),
          ),
        ),
        Text('Today', style: _mono(11, color: _muted, weight: FontWeight.w400)),
      ]),
    ]);
  }
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.values, this.ms, this.hover);
  final List<double> values;
  final double ms; // time since the bars started growing; each bar starts 18 ms after the one before
  final int? hover;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    final top = values.fold(0.01, math.max), avg = values.fold(0.0, (s, v) => s + v) / n;
    const gap = 3.0;
    final w = (size.width - gap * (n - 1)) / n;
    for (var i = 0; i < n; i++) {
      final v = values[i];
      final full = v <= 0 ? .06 : .18 + v / top * .82;
      final grow = _ease.transform(((ms - 18 * i) / 900).clamp(0.0, 1.0));
      final h = size.height * ui.lerpDouble(.06, full, grow)!;
      final opacity = hover == null ? .35 + v / top * .65 : (hover == i ? 1.0 : .25);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * (w + gap), size.height - h, w, h), const Radius.circular(4)),
        Paint()..color = (v > avg ? _accent2 : _accent).withOpacity(opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) => old.ms != ms || old.hover != hover || old.values != values;
}

// ---- card stack ----

typedef _Pay = ({String name, double amount, DateTime date, Expense? expense}); // expense: null for a bank text

/// One card in the stack: bank (or payment method) and kind, never a card number.
class _Face {
  const _Face(
      {required this.label,
      required this.kind,
      required this.holder,
      this.balance,
      this.items = const [],
      this.colors = const (Color(0xFF444450), Color(0xFF222228), Color(0xFFF4F4F5)),
      this.onTap});
  final String label, kind, holder;
  final String? balance;
  final List<_Pay> items; // its payments, newest first
  final (Color, Color, Color) colors; // gradient from, to, ink
  final VoidCallback? onTap;

  _Face look((Color, Color, Color) c, {VoidCallback? onTap}) =>
      _Face(label: label, kind: kind, holder: holder, balance: balance, items: items, colors: c, onTap: onTap);
}

/// Cards fanned in a stack; tap one behind to bring it to the front. A holographic sheen drifts across them.
class _CardStack extends StatefulWidget {
  const _CardStack({required this.faces});
  final List<_Face> faces; // back to front

  @override
  State<_CardStack> createState() => _CardStackState();
}

class _CardStackState extends State<_CardStack> with SingleTickerProviderStateMixin {
  late List<int> _order = [for (var i = 0; i < widget.faces.length; i++) i];
  late final _sheen = AnimationController(vsync: this, duration: const Duration(seconds: 7));

  @override
  void didUpdateWidget(_CardStack old) {
    super.didUpdateWidget(old);
    if (old.faces.length != widget.faces.length) _order = [for (var i = 0; i < widget.faces.length; i++) i];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_still(context) && !_sheen.isAnimating) _sheen.repeat();
  }

  @override
  void dispose() {
    _sheen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final front = widget.faces[_order.last];
    const peek = 46.0, panel = 78.0;
    final depth = _order.length - 1;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration:
          BoxDecoration(color: _tile, borderRadius: BorderRadius.circular(26), border: Border.all(color: _line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Text.rich(
            TextSpan(text: 'Cards ', children: [
              TextSpan(text: '${widget.faces.length}', style: _mono(10, color: _muted)),
              TextSpan(text: '  ·  tap the front one for its spending', style: TextStyle(fontSize: 11, color: _muted)),
            ]),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: _muted),
          ),
        ),
        LayoutBuilder(builder: (_, c) {
          final cardW = math.min(300.0, c.maxWidth - 32), cardH = cardW / 1.586;
          return SizedBox(
            height: depth * peek + cardH * .58 + panel,
            child: Stack(clipBehavior: Clip.hardEdge, children: [
              for (var pos = 0; pos < _order.length; pos++)
                _placed(_order[pos], depth - pos, c.maxWidth, cardW, cardH, peek, depth),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: panel,
                // ponytail: near-opaque fill instead of a live blur; BackdropFilter drops frames on mid-range phones
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  decoration: BoxDecoration(
                      color: _tile.withOpacity(.94), border: Border(top: BorderSide(color: Color(0x1AFFFFFF)))),
                  alignment: Alignment.bottomLeft,
                  child: AnimatedSwitcher(
                    duration: _dur(context, 250),
                    child: Row(key: ValueKey(front.label + front.kind), children: [
                      Expanded(
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(front.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _mono(15)),
                              const SizedBox(height: 4),
                              Text(front.holder,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, color: _muted)),
                            ]),
                      ),
                      if (front.balance != null) Text(front.balance!, style: _mono(15)),
                    ]),
                  ),
                ),
              ),
            ]),
          );
        }),
      ]),
    );
  }

  Widget _placed(int i, int fromFront, double width, double cardW, double cardH, double peek, int depth) {
    final face = widget.faces[i];
    return AnimatedPositioned(
      key: ValueKey(i),
      duration: _dur(context, 650),
      curve: _spring,
      top: (depth - fromFront) * peek,
      left: (width - cardW) / 2,
      width: cardW,
      height: cardH,
      child: AnimatedScale(
        scale: 1 - fromFront * .055,
        alignment: Alignment.topCenter,
        duration: _dur(context, 650),
        curve: _spring,
        child: Semantics(
          button: true,
          label: '${face.label} ${face.kind}${fromFront == 0 ? ', in front, shows its spending' : ', bring to front'}',
          child: GestureDetector(
            onTap: fromFront == 0
                ? face.onTap
                : () {
                    HapticFeedback.selectionClick();
                    setState(() => _order = [..._order.where((x) => x != i), i]);
                  },
            child: _CardView(face, _sheen, fromFront * .18),
          ),
        ),
      ),
    );
  }
}

class _CardView extends StatelessWidget {
  const _CardView(this.face, this.sheen, this.shift);
  final _Face face;
  final Animation<double> sheen;
  final double shift;

  @override
  Widget build(BuildContext context) {
    final (from, to, ink) = face.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [from, to]),
        boxShadow: const [
          BoxShadow(color: Color(0xAA000000), blurRadius: 28, spreadRadius: -14, offset: Offset(0, -10))
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(children: [
          // top light
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, .34],
                    colors: [Color(0x4DFFFFFF), Color(0x00FFFFFF)]),
              ),
            ),
          ),
          // holographic film; its own layer, so only it repaints as it drifts
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: sheen,
                builder: (_, __) {
                  final x = math.sin((sheen.value + shift) * 2 * math.pi) * 1.6;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment(x - 1.4, -1),
                        end: Alignment(x + 1.4, 1),
                        stops: const [.18, .32, .42, .52, .62, .78],
                        colors: const [
                          Color(0x00FFFFFF),
                          Color(0x30FF9AD5),
                          Color(0x309AD0FF),
                          Color(0x28B4FF9A),
                          Color(0x24FFD79A),
                          Color(0x00FFFFFF),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(children: [
              Container(
                width: 26,
                height: 20,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDE0AE),
                  borderRadius: BorderRadius.circular(4.5),
                  border: Border.all(color: const Color(0x99A1874A)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(face.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: -.2, color: ink)),
              ),
              if (face.kind.isNotEmpty) Text(face.kind, style: _mono(11, color: ink.withOpacity(.8))),
            ]),
          ),
          Positioned(
              right: 16, bottom: 14, child: Icon(Icons.contactless_outlined, size: 20, color: ink.withOpacity(.7))),
        ]),
      ),
    );
  }
}

// ---- fuel ----

/// Today's petrol, diesel and CNG price in the picked city, on a gauge (the gas tile).
class _FuelTile extends StatefulWidget {
  const _FuelTile();

  @override
  State<_FuelTile> createState() => _FuelTileState();
}

class _FuelTileState extends State<_FuelTile> {
  static const _kinds = ['Petrol', 'Diesel', 'CNG'];
  static const _ranges = {'Petrol': (90.0, 120.0), 'Diesel': (85.0, 115.0), 'CNG': (70.0, 115.0)}; // gauge ends, ₹
  static final _cache = <String, Map<String, dynamic>>{}; // per city, for this app session
  String _kind = 'Petrol';
  Map<String, dynamic>? _prices;
  String? _error;

  @override
  void initState() {
    super.initState();
    Prefs.city.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    Prefs.city.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final city = Prefs.city.value;
    setState(() {
      _prices = _cache[city];
      _error = null;
    });
    if (_prices != null) return;
    try {
      final p = await ApiService().fuelPrices(city);
      _cache[city] = p;
      HomeWidgets.fuel(p);
      if (mounted && city == Prefs.city.value) setState(() => _prices = p);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _pickCity() async {
    final c = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _tile,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .6,
        builder: (ctx, scroll) => ListView(controller: scroll, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Text('Fuel prices in', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: _fg)),
          ),
          for (final city in Prefs.cities)
            ListTile(
              title: Text(city, style: TextStyle(color: _fg)),
              trailing: city == Prefs.city.value ? Icon(Icons.check_rounded, color: _accent) : null,
              onTap: () => Navigator.pop(ctx, city),
            ),
        ]),
      ),
    );
    if (c != null && c != Prefs.city.value) await Prefs.setCity(c);
  }

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final price = (_prices?[_kind.toLowerCase()] as num?)?.toDouble();
    final (lo, hi) = _ranges[_kind]!;
    final unit = _kind == 'CNG' ? 'kg' : 'L', fill = _kind == 'CNG' ? 5 : 10;
    return _Tile(
      title: 'Fuel today',
      action: GestureDetector(
        onTap: _pickCity,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(Prefs.city.value, style: _mono(11, color: _muted, weight: FontWeight.w400)),
            Icon(Icons.expand_more_rounded, size: 16, color: _muted),
          ]),
        ),
      ),
      child: Column(children: [
        GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _kind = _kinds[(_kinds.indexOf(_kind) + 1) % _kinds.length]);
          },
          child: SizedBox(
            width: 150,
            height: 86,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: price == null ? 0 : ((price - lo) / (hi - lo)).clamp(0.0, 1.0)),
              duration: _dur(context, 900),
              curve: _ease,
              builder: (_, t, __) => CustomPaint(painter: _GaugePainter(t)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(text: price == null ? '—' : money(price), children: [
            TextSpan(text: ' /$unit', style: _mono(14, color: _muted, weight: FontWeight.w400)),
          ]),
          style: _mono(26),
        ),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: _error == null ? null : _load,
          child: Text(
            _error != null
                ? '$_error · tap to retry'
                : price != null
                    ? '≈ ${money(price * fill, decimals: 0)} for $fill $unit'
                    : _prices == null
                        ? 'Checking today’s prices…'
                        : 'No $_kind price found for ${Prefs.city.value}',
            textAlign: TextAlign.center,
            style: _mono(11, color: _muted, weight: FontWeight.w400),
          ),
        ),
        const SizedBox(height: 16),
        _Pills(_kinds, _kind, (k) => setState(() => _kind = k)),
        if (_prices != null) ...[
          const SizedBox(height: 10),
          Text('${_prices!['date']} · from Goodreturns', style: _mono(10, color: _muted, weight: FontWeight.w400)),
        ],
      ]),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter(this.t);
  final double t; // 0..1 along the arc

  @override
  void paint(Canvas canvas, Size size) {
    const c = Offset(75, 78), r = 62.0;
    final arc = Rect.fromCircle(center: c, radius: r);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arc, math.pi, math.pi, false, stroke..color = _line);
    if (t > 0) canvas.drawArc(arc, math.pi, math.pi * t, false, stroke..color = _accent);
    final a = math.pi + math.pi * t;
    canvas.drawLine(
        c,
        c + Offset(math.cos(a), math.sin(a)) * 48,
        Paint()
          ..color = _fg
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round);
    canvas.drawCircle(c, 5, Paint()..color = _fg);
  }

  @override
  bool shouldRepaint(_GaugePainter old) => true; // cheap, and picks up a Light / Dark switch
}

// ---- this period vs the one before ----

class _TrendTile extends StatefulWidget {
  const _TrendTile({required this.expenses});
  final List<Expense> expenses;

  @override
  State<_TrendTile> createState() => _TrendTileState();
}

class _TrendTileState extends State<_TrendTile> {
  String _range = '1M';
  int? _hover;

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final n = const {'1W': 7, '1M': 30, '1Y': 365}[_range]!, step = _range == '1Y' ? 7 : 1;
    final now = DateTime.now(), d = dailySpend(widget.expenses, now, 2 * n);
    List<double> pick(List<double> xs) => [
          for (var i = 0; i < xs.length; i++)
            if (i % step == 0 || i == xs.length - 1) xs[i]
        ];
    final cur = pick(runningTotal(d.sublist(n))), prev = pick(runningTotal(d.sublist(0, n)));
    final i = (_hover ?? cur.length - 1).clamp(0, cur.length - 1);
    final lead = prev.last > 0 ? (cur.last / prev.last - 1) * 100 : null;
    final first = now.subtract(Duration(days: n - 1));
    String label(double f) =>
        DateFormat(_range == '1Y' ? 'MMM' : 'd MMM').format(first.add(Duration(days: ((n - 1) * f).round())));
    return _Tile(
      title: 'This period vs the one before',
      action: _Pills(
          const ['1W', '1M', '1Y'],
          _range,
          (r) => setState(() {
                _range = r;
                _hover = null;
              })),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 28, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.end, children: [
          _legend('Spent', Container(width: 16, height: 3, color: _accent), money(cur[i], decimals: 0), _fg),
          _legend('Period before', SizedBox(width: 16, child: Divider(color: _muted, thickness: 2)),
              money(prev[i], decimals: 0), _muted),
          if (lead != null)
            _Badge('${lead <= 0 ? '−' : '+'}${lead.abs().toStringAsFixed(1)}%', lead <= 0 ? _accent : _accent2),
        ]),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (_, c) {
          void at(double x) =>
              setState(() => _hover = (x / c.maxWidth * (cur.length - 1)).round().clamp(0, cur.length - 1));
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (e) {
              HapticFeedback.selectionClick();
              at(e.localPosition.dx);
            },
            onHorizontalDragUpdate: (e) => at(e.localPosition.dx),
            onHorizontalDragEnd: (_) => setState(() => _hover = null),
            child: SizedBox(
              height: 190,
              width: double.infinity,
              child: _Grow(
                key: ValueKey(_range), // redraws the line when the range changes
                ms: 1300,
                builder: (t) => CustomPaint(painter: _TrendPainter(cur, prev, t, _hover)),
              ),
            ),
          );
        }),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (final f in const [0.0, .25, .5, .75])
            Text(label(f), style: _mono(11, color: _muted, weight: FontWeight.w400)),
          Text('Now', style: _mono(11, color: _muted, weight: FontWeight.w400)),
        ]),
      ]),
    );
  }

  Widget _legend(String name, Widget swatch, String value, Color color) =>
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          swatch,
          const SizedBox(width: 8),
          Text(name, style: TextStyle(fontSize: 12, color: _muted)),
        ]),
        const SizedBox(height: 4),
        Text(value, style: _mono(22, color: color)),
      ]);
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.cur, this.prev, this.t, this.hover);
  final List<double> cur, prev;
  final double t;
  final int? hover;

  @override
  void paint(Canvas canvas, Size size) {
    final top = [...cur, ...prev, 1.0].reduce(math.max);
    double y(double v) => size.height - 12 - v / top * (size.height - 28);
    List<Offset> pts(List<double> xs) =>
        [for (var i = 0; i < xs.length; i++) Offset(xs.length == 1 ? 0 : i / (xs.length - 1) * size.width, y(xs[i]))];
    final pc = pts(cur), pp = pts(prev);
    final grid = Paint()
      ..color = _line
      ..strokeWidth = 1;
    for (final f in const [.25, .5, .75]) {
      for (var x = 0.0; x < size.width; x += 6) {
        canvas.drawLine(Offset(x, size.height * f), Offset(x + 1, size.height * f), grid);
      }
    }
    final lineCur = smoothPath(pc), linePrev = smoothPath(pp);
    // fill under this period, fading in
    final fill = Path.from(lineCur)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = ui.Gradient.linear(
            Offset.zero, Offset(0, size.height), [_accent.withOpacity(.28 * t), _accent.withOpacity(0)]),
    );
    // period before: dashed
    final dash = Paint()
      ..color = _muted
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in linePrev.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), dash);
      }
    }
    // this period: drawn in along its length
    final line = Paint()
      ..color = _accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (final m in lineCur.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * _ease.transform(t)), line);
    }
    final i = (hover ?? cur.length - 1).clamp(0, cur.length - 1);
    if (hover != null) {
      canvas.drawLine(Offset(pc[i].dx, 0), Offset(pc[i].dx, size.height), Paint()..color = _line);
      canvas.drawCircle(pp[i], 4, Paint()..color = _muted);
    }
    if (t > .95) {
      canvas.drawCircle(pc[i], 7, Paint()..color = _tile);
      canvas.drawCircle(pc[i], 4.5, Paint()..color = _accent);
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.t != t || old.hover != hover || old.cur != cur;
}

// ---- allocation ----

class _Allocation extends StatefulWidget {
  const _Allocation({required this.parts});
  final List<(String, double)> parts;

  @override
  State<_Allocation> createState() => _AllocationState();
}

class _AllocationState extends State<_Allocation> {
  static List<Color> get _colors => [_accent, _accent2, Color(0xFFBDBDCB), Color(0xFF80808F), Color(0xFF52525C)];
  int? _hover;

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final parts = widget.parts, total = parts.fold(0.0, (s, p) => s + p.$2);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _CountUp(total, _mono(22)),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (_, c) {
        const gap = 4.0;
        final room = c.maxWidth - gap * (parts.length - 1) - 1; // 1px slack so rounding never overflows the row
        return _Grow(
          ms: 1000 + 60 * parts.length,
          builder: (t) => Row(children: [
            for (var i = 0; i < parts.length; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _hover = _hover == i ? null : i);
                },
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: _hover == null || _hover == i ? 1 : .3,
                  child: Container(
                    height: 36,
                    width: ui.lerpDouble(room / parts.length, room * parts[i].$2 / total,
                        _ease.transform(((t * (1000 + 60 * parts.length) - 200 - 60 * i) / 1000).clamp(0.0, 1.0)))!,
                    decoration:
                        BoxDecoration(color: _colors[i % _colors.length], borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
            ],
          ]),
        );
      }),
      const SizedBox(height: 16),
      LayoutBuilder(
        builder: (_, c) => Wrap(runSpacing: 10, spacing: 16, children: [
          for (var i = 0; i < parts.length; i++)
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _hover = _hover == i ? null : i);
              },
              child: SizedBox(
                width: (c.maxWidth - 16) / 2,
                child: Row(children: [
                  _Dot(_colors[i % _colors.length]),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(parts[i].$1,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                  Text('${(parts[i].$2 / total * 100).toStringAsFixed(1)}%',
                      style: _mono(12, color: _muted, weight: FontWeight.w400)),
                ]),
              ),
            ),
        ]),
      ),
    ]);
  }
}

// ---- next scheduled payment (the solid lime tile) ----

class _NextPaymentTile extends StatefulWidget {
  const _NextPaymentTile();

  @override
  State<_NextPaymentTile> createState() => _NextPaymentTileState();
}

class _NextPaymentTileState extends State<_NextPaymentTile> {
  // ticks only while the tab is on screen (hidden tabs stay built, with tickers muted)
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) {
    if (mounted && TickerMode.of(context)) setState(() {});
  });
  List<Expense> _expenses = [];
  int? _month; // the month bar tapped

  @override
  void initState() {
    super.initState();
    _tick; // starts it
    ApiService.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _tick.cancel();
    ApiService.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final es = await ApiService().getExpenses();
      if (mounted) setState(() => _expenses = es);
    } catch (_) {}
  }

  static String _countdown(Duration d) {
    if (d.isNegative) return 'Today';
    String two(int v) => v.toString().padLeft(2, '0');
    return d.inDays > 0
        ? '${d.inDays}d ${two(d.inHours % 24)}h'
        : '${two(d.inHours)}h ${two(d.inMinutes % 60)}m ${two(d.inSeconds % 60)}s';
  }

  @override
  Widget build(BuildContext context) {
    _b = Bento.of(context);
    final now = DateTime.now();
    final months = [
      for (var k = 9; k >= 0; k--) _sum(_expenses.where((e) => _sameMonth(e.date, DateTime(now.year, now.month - k))))
    ];
    final topMonth = months.fold(1.0, math.max);
    return ValueListenableBuilder<List<RegularPayment>>(
      valueListenable: RegularPayments.list,
      builder: (_, list, __) {
        final next = nextPayment(list);
        final coming = [...list]..sort((a, b) => a.next.compareTo(b.next));
        final lent = Lends.list.value.fold(0.0, (s, l) => s + l.amount);
        final progress = next == null || next.prev == null
            ? 0.0
            : (now.difference(next.prev!).inMinutes / next.due.difference(next.prev!).inMinutes).clamp(0.0, 1.0);
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: blockLime, borderRadius: BorderRadius.circular(26)),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: _ink),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Expanded(
                    child: Text('Next payment', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: ShapeDecoration(color: _ink.withOpacity(.12), shape: const StadiumBorder()),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const _Dot(_ink, size: 6),
                    const SizedBox(width: 6),
                    Text(next == null ? 'None set' : 'Scheduled', style: _mono(11, color: _ink)),
                  ]),
                ),
              ]),
              const SizedBox(height: 20),
              Text(next == null ? '—' : _countdown(next.due.difference(now)), style: _mono(46, color: _ink)),
              const SizedBox(height: 6),
              Text(
                next == null
                    ? 'Rent, EMIs, Netflix… schedule one and get a reminder the day before.'
                    : '${next.r.name} · ${money(next.r.amount, decimals: 0)} by ${next.r.paymentMethod}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: _ink.withOpacity(.75)),
              ),
              if (next != null) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: _ink.withOpacity(.1), borderRadius: BorderRadius.circular(16)),
                  child: Column(children: [
                    Row(children: [
                      Text('Due ${DateFormat('EEE d MMM').format(next.due)}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Text(next.r.label, style: _mono(11, color: _ink)),
                    ]),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: progress),
                        duration: _dur(context, 1000),
                        curve: _ease,
                        builder: (_, v, __) => LinearProgressIndicator(
                            value: v, minHeight: 6, color: _ink, backgroundColor: _ink.withOpacity(.14)),
                      ),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 14),
              for (final (k, v) in [
                ('Still due this month', money(dueThisMonth(list, now), decimals: 0)),
                ('Lent out', money(lent, decimals: 0)),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Text(k, style: TextStyle(fontSize: 12, color: _ink.withOpacity(.7))),
                    const Spacer(),
                    Text(v, style: _mono(12, color: _ink)),
                  ]),
                ),
              if (coming.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text('Scheduled', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                // each opens with Edit and Delete
                for (final r in coming)
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => openRegular(context, r, _expenses),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(children: [
                          Expanded(
                            child: Text('${r.name} · ${DateFormat('d MMM').format(r.next)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _ink)),
                          ),
                          const SizedBox(width: 8),
                          Text(money(r.amount, decimals: 0), style: _mono(13, color: _ink)),
                          const SizedBox(width: 4),
                          Icon(Icons.more_vert_rounded, size: 18, color: _ink.withOpacity(.6)),
                        ]),
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 18),
              SizedBox(
                height: 48,
                child: LayoutBuilder(
                  builder: (_, c) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) {
                      HapticFeedback.selectionClick();
                      final i = (d.localPosition.dx / c.maxWidth * months.length).floor().clamp(0, months.length - 1);
                      setState(() => _month = _month == i ? null : i);
                    },
                    child: _Grow(
                      ms: 1200,
                      builder: (t) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        for (var i = 0; i < months.length; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Expanded(
                            child: FractionallySizedBox(
                              heightFactor: math.max(.06,
                                  months[i] / topMonth * _ease.transform(((t * 1200 - 60 * i) / 600).clamp(0.0, 1.0))),
                              child: Container(
                                decoration: BoxDecoration(
                                    color: i == _month ? _ink : _ink.withOpacity(.12 + i / months.length * .5),
                                    borderRadius: BorderRadius.circular(4)),
                              ),
                            ),
                          ),
                        ],
                      ]),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                  _month == null
                      ? 'Spent, last 10 months'
                      : '${DateFormat('MMM yyyy').format(DateTime(now.year, now.month - 9 + _month!))} · '
                          '${money(months[_month!], decimals: 0)}',
                  style: _mono(10, color: _ink.withOpacity(_month == null ? .6 : 1), weight: FontWeight.w400)),
              const SizedBox(height: 14),
              Pressable(
                child: Material(
                  color: _ink,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => AddExpenseScreen(onExpenseAdded: () {}, schedule: true))),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Center(
                        child: Text('Schedule a payment',
                            style: TextStyle(color: blockLime, fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

// ---- today vs usual: a range band with today's marker ----

class _RangeBar extends StatelessWidget {
  const _RangeBar({required this.lo, required this.hi, required this.value});
  final double lo, hi, value;

  @override
  Widget build(BuildContext context) {
    final pad = math.max((hi - lo) * .45, 1.0), a = lo - pad, b = hi + pad;
    double pos(double v) => ((v - a) / (b - a)).clamp(0.02, .98);
    return LayoutBuilder(builder: (_, c) {
      final w = c.maxWidth;
      return Column(children: [
        SizedBox(
          height: 48,
          child: Stack(alignment: Alignment.centerLeft, children: [
            Container(height: 2, color: _line),
            Positioned(
              left: pos(lo) * w,
              width: (pos(hi) - pos(lo)) * w,
              top: 4,
              bottom: 4,
              child: CustomPaint(painter: _StripesPainter()),
            ),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: pos(lo), end: pos(value)),
              duration: _dur(context, 900),
              curve: _ease,
              builder: (_, p, __) => Positioned(
                left: p * w - 1.5,
                top: 0,
                bottom: 0,
                child:
                    Container(width: 3, decoration: BoxDecoration(color: _fg, borderRadius: BorderRadius.circular(2))),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 6),
        Text('your usual day ${money(lo, decimals: 0)} – ${money(hi, decimals: 0)}',
            style: _mono(11, color: _muted, weight: FontWeight.w400)),
      ]);
    });
  }
}

class _StripesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10));
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRRect(r, Paint()..color = _accent.withOpacity(.12));
    final stripe = Paint()
      ..color = _accent.withOpacity(.26)
      ..strokeWidth = 6;
    for (var x = -size.height; x < size.width + size.height; x += 12) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), stripe);
    }
    canvas.restore();
    canvas.drawRRect(
        r,
        Paint()
          ..color = _accent.withOpacity(.55)
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_StripesPainter old) => true;
}

// ---- payment stream bars ----

class _StreamBars extends StatelessWidget {
  const _StreamBars({required this.amounts, required this.newest, required this.picked, required this.onPick});
  final List<double> amounts; // oldest first
  final int? newest;
  final int? picked; // index of the tapped bar
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    if (amounts.isEmpty) return const SizedBox.shrink();
    final top = math.sqrt(amounts.reduce(math.max));
    return LayoutBuilder(
        builder: (_, c) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) =>
                onPick((d.localPosition.dx / c.maxWidth * amounts.length).floor().clamp(0, amounts.length - 1)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (var i = 0; i < amounts.length; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                Expanded(
                  child: FractionallySizedBox(
                    heightFactor: math.max(.12, math.sqrt(amounts[i]) / (top == 0 ? 1 : top)),
                    child: i == amounts.length - 1
                        // the newest one pops up (again whenever a new payment lands)
                        ? TweenAnimationBuilder<double>(
                            key: ValueKey(newest),
                            tween: Tween(begin: 0, end: 1),
                            duration: _dur(context, 500),
                            curve: const Cubic(.3, 1.5, .6, 1),
                            builder: (_, s, child) =>
                                Transform.scale(scaleY: s, alignment: Alignment.bottomCenter, child: child),
                            child: _bar(_accent),
                          )
                        : _bar(i == picked ? _accent2 : _muted.withOpacity(.15 + i / amounts.length * .45)),
                  ),
                ),
              ],
            ])));
  }

  Widget _bar(Color c) => DecoratedBox(decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)));
}
