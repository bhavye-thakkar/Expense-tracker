import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../widgets/ai_chat_widget.dart';
import '../widgets/analytics_bento.dart';
import '../utils/prefs.dart';

class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({Key? key}) : super(key: key);

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  final ApiService _apiService = ApiService();
  List<Expense> _expenses = [];
  bool _isLoading = true;

  static const _timeFrames = ['Week', 'Month', 'Year'];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  void initState() {
    super.initState();
    ApiService.changes.addListener(_loadData);
    Prefs.currency.addListener(_rebuild);
    _loadData();
  }

  @override
  void dispose() {
    ApiService.changes.removeListener(_loadData);
    Prefs.currency.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = _expenses.isEmpty);
    try {
      final expenses = await _apiService.getExpenses();
      if (mounted) setState(() => _expenses = expenses);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading statistics: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // Same window rules the old Week / Month / Year filter used.
  bool _inTimeFrame(DateTime expenseDate, String timeFrame, DateTime now) {
    switch (timeFrame) {
      case 'Week':
        final startOfWeek = now.subtract(Duration(days: now.weekday - 1));
        final startOfWeekDate = DateTime(startOfWeek.year, startOfWeek.month, startOfWeek.day);
        return expenseDate.isAfter(startOfWeekDate.subtract(const Duration(days: 1))) &&
            expenseDate.isBefore(now.add(const Duration(days: 1)));
      case 'Month':
        return expenseDate.year == now.year && expenseDate.month == now.month;
      case 'Year':
        return expenseDate.year == now.year;
      default:
        return true;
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

  static bool _between(DateTime d, DateTime from, DateTime to) => !d.isBefore(from) && d.isBefore(to);
  static double _sum(Iterable<Expense> xs) => xs.fold(0.0, (s, e) => s + e.amount);
  static double? _pct(double current, double previous) =>
      previous == 0 ? null : (current - previous) / previous * 100;
  static bool _isCard(String paymentMethod) => paymentMethod.toLowerCase().contains('card');

  // Bento tile colors; Shopping and Education are dark enough for white ink.
  static const _categoryColors = {
    'Food': Color(0xFFFF5A1F),
    'Transportation': Color(0xFF22D3EE),
    'Shopping': Color(0xFF8B3DFF),
    'Entertainment': Color(0xFFFF3DA5),
    'Bills': Color(0xFFFFB800),
    'Health': Color(0xFF7CFF5B),
    'Education': Color(0xFF3C2CFF),
  };

  BentoHeadline _spending(DateTime now) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final start = today.subtract(const Duration(days: 29));
    final daily = List<double>.filled(30, 0);
    var count = 0;
    for (final e in _expenses) {
      final i = DateTime.utc(e.date.year, e.date.month, e.date.day).difference(start).inDays;
      if (i >= 0 && i < 30) {
        daily[i] += e.amount;
        count++;
      }
    }
    final total = daily.fold(0.0, (s, v) => s + v);
    final prevFrom = DateTime(now.year, now.month, now.day - 59), prevTo = DateTime(now.year, now.month, now.day - 29);
    final previous = _sum(_expenses.where((e) => _between(e.date, prevFrom, prevTo)));
    var running = 0.0;
    return BentoHeadline(
      label: 'Spent · last 30 days',
      value: total,
      delta: _pct(total, previous),
      note: count == 0 ? 'No expenses yet' : 'Avg. expense ${bentoMoney(total / count)}',
      caption: 'Running total',
      series: [
        for (var i = 0; i < 30; i++)
          BentoPoint(DateFormat('MMM d').format(start.add(Duration(days: i))), running += daily[i]),
      ],
    );
  }

  BentoWaves _activity(DateTime now) {
    final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
    final card = <List<double>>[], other = <List<double>>[];
    final counts = <int>[];
    for (var w = 0; w < 3; w++) {
      final from = DateTime(monday.year, monday.month, monday.day - 7 * w);
      final to = DateTime(from.year, from.month, from.day + 7);
      final top = List<double>.filled(7, 0), bottom = List<double>.filled(7, 0);
      var n = 0;
      for (final e in _expenses.where((e) => _between(e.date, from, to))) {
        (_isCard(e.paymentMethod) ? top : bottom)[e.date.weekday - 1] += e.amount;
        n++;
      }
      card.add(top);
      other.add(bottom);
      counts.add(n);
    }
    return BentoWaves(
      label: 'Expenses this week',
      count: counts[0],
      delta: _pct(counts[0].toDouble(), counts[1].toDouble()),
      note: 'Spend by weekday, last 3 weeks',
      top: card,
      bottom: other,
      axis: _weekdays,
      topLabel: 'Card',
      bottomLabel: 'Cash & other',
    );
  }

  BentoCategories _categories(DateTime now) {
    final inFrame = [
      for (final f in _timeFrames) _expenses.where((e) => _inTimeFrame(e.date, f, now)).toList(),
    ];
    final categories = <String>{for (final e in _expenses) e.category};
    String money(double v) => bentoMoney(v);
    String orDash(List<Expense> xs, double Function(List<Expense>) f) => xs.isEmpty ? '—' : money(f(xs));

    return BentoCategories(
      title: 'Spending by category',
      periods: [
        for (var i = 0; i < _timeFrames.length; i++)
          () {
            final total = _sum(inFrame[i]);
            final (from, to) = _previousWindow(_timeFrames[i], now);
            final previous = _sum(_expenses.where((e) => _between(e.date, from, to)));
            return BentoPeriod(_timeFrames[i], total,
                delta: _pct(total, previous),
                compare: 'vs ${money(previous)} last ${_timeFrames[i].toLowerCase()}');
          }(),
      ],
      items: [
        for (final c in categories)
          BentoItem(
            c,
            [for (final xs in inFrame) _sum(xs.where((e) => e.category == c))],
            color: _categoryColors[c],
            lightInk: c == 'Shopping' || c == 'Education',
          ),
      ],
      columns: ['Summary', ..._timeFrames],
      rows: [
        ('Total', [for (final xs in inFrame) orDash(xs, _sum)]),
        ('Average', [for (final xs in inFrame) orDash(xs, (l) => _sum(l) / l.length)]),
        ('Highest', [for (final xs in inFrame) orDash(xs, (l) => l.map((e) => e.amount).reduce((a, b) => a > b ? a : b))]),
      ],
    );
  }

  BentoSeasonality _seasonality(DateTime now) {
    final years = <int>{for (final e in _expenses) e.date.year}.toList()..sort((a, b) => b.compareTo(a));
    double yearTotal(int y) => _sum(_expenses.where((e) => e.date.year == y));
    return BentoSeasonality(
      title: 'Seasonality',
      years: [
        for (final y in years.take(3))
          () {
            final months = List<double>.filled(12, 0);
            final methods = <String, double>{};
            var count = 0;
            for (final e in _expenses.where((e) => e.date.year == y)) {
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

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Insights'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _loadData,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Insights 📊'),
              Tab(text: 'Ask AI ✨'),
            ],
          ),
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  // Statistics Tab
                  BentoBackdrop(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(16, 20, 16, 32 + MediaQuery.of(context).padding.bottom),
                      child: AnalyticsBento(
                        headline: _spending(now),
                        waves: _activity(now),
                        categories: _categories(now),
                        seasonality: _seasonality(now),
                        initialPeriod: 1, // Month, as before
                      ),
                    ),
                  ),
                  // AI Assistant Tab
                  const AIChatWidget(),
                ],
              ),
      ),
    );
  }
}
