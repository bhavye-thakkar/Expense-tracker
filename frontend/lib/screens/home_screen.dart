import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/expense.dart';
import '../screens/add_expense_screen.dart';
import '../screens/login_screen.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import '../widgets/ai_chat_widget.dart';
import 'app_shell.dart';
import 'sms_import_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key, this.onOpenTab}) : super(key: key);

  /// Lets the quick actions jump to another tab of the shell.
  final ValueChanged<int>? onOpenTab;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ApiService _apiService = ApiService();
  List<Expense> _expenses = [];
  bool _isLoading = false;
  int _newSms = 0;

  @override
  void initState() {
    super.initState();
    ApiService.changes.addListener(_loadExpenses);
    Prefs.currency.addListener(_rebuild);
    // after the first frame: _loadExpenses may navigate to login, which can't happen inside initState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadExpenses();
      _loadProfile();
      _checkSms();
    });
  }

  @override
  void dispose() {
    ApiService.changes.removeListener(_loadExpenses);
    Prefs.currency.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  Future<void> _loadProfile() async {
    if (_apiService.me != null) return;
    try {
      await _apiService.getMe();
      if (mounted) setState(() {});
    } catch (_) {/* greeting falls back to "there" */}
  }

  Future<void> _checkSms() async {
    final n = await pendingSmsCount();
    if (mounted) setState(() => _newSms = n);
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
    } catch (e) {
      if (mounted) {
        if (e.toString().contains('Unauthorized')) {
          _navigateToLogin();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error loading expenses: $e')));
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

  Future<void> _deleteExpense(Expense expense) async {
    HapticFeedback.mediumImpact();
    try {
      await _apiService.deleteExpense(expense.id!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gone 🗑️ Expense deleted')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error deleting expense: $e')));
      }
      _loadExpenses();
    }
  }

  String get _greeting {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning ☀️';
    if (h < 17) return 'Good afternoon 🌤️';
    return 'Good evening 🌙';
  }

  String get _firstName {
    final n = (_apiService.me?['full_name'] as String?)?.trim() ?? '';
    return n.isEmpty ? 'there' : n.split(' ').first;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            await _loadExpenses();
            await _checkSms();
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                sliver: SliverList.list(children: [
                  _header(cs),
                  const SizedBox(height: 18),
                  _HeroCard(expenses: _expenses),
                  const SizedBox(height: 18),
                  _quickActions(),
                  if (_newSms > 0) ...[const SizedBox(height: 14), _smsBanner(cs)],
                  const SizedBox(height: 24),
                  Row(children: [
                    Text('Recent', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    const Spacer(),
                    if (_expenses.isNotEmpty)
                      TextButton(onPressed: () => widget.onOpenTab?.call(1), child: const Text('See insights →')),
                  ]),
                  const SizedBox(height: 6),
                ]),
              ),
              if (_isLoading)
                const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
              else if (_expenses.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom), child: _empty(cs)),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.of(context).padding.bottom),
                  sliver: SliverList.builder(
                    itemCount: _expenses.length,
                    itemBuilder: (context, i) => _FadeIn(
                      index: i,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _expenseTile(_expenses[i], cs),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(ColorScheme cs) => Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_greeting, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14)),
            const SizedBox(height: 2),
            Text('Hey $_firstName 👋',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          ]),
        ),
        GestureDetector(
          onTap: () => widget.onOpenTab?.call(3),
          child: CircleAvatar(
            radius: 22,
            backgroundColor: cs.primaryContainer,
            child: Text(_firstName == 'there' ? '🙂' : _firstName[0].toUpperCase(),
                style: TextStyle(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer, fontSize: 18)),
          ),
        ),
      ]);

  Widget _quickActions() {
    Widget action(String emoji, String label, VoidCallback onTap) => Expanded(
          child: Card(
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Column(children: [
                  Text(emoji, style: const TextStyle(fontSize: 24)),
                  const SizedBox(height: 6),
                  Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                ]),
              ),
            ),
          ),
        );
    return Row(children: [
      action('➕', 'Add', _showAddExpenseScreen),
      const SizedBox(width: 10),
      action('📩', 'SMS', _openSms),
      const SizedBox(width: 10),
      action('✨', 'Ask AI', () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiChatPage()))),
      const SizedBox(width: 10),
      action('👥', 'Split', () => widget.onOpenTab?.call(2)),
    ]);
  }

  Widget _smsBanner(ColorScheme cs) => Material(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: _openSms,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              const Text('📩', style: TextStyle(fontSize: 26)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '$_newSms new ${_newSms == 1 ? 'payment' : 'payments'} spotted in your SMS',
                  style: TextStyle(fontWeight: FontWeight.w700, color: cs.onPrimaryContainer),
                ),
              ),
              Text('Review', style: TextStyle(fontWeight: FontWeight.w800, color: cs.primary)),
            ]),
          ),
        ),
      );

  Widget _empty(ColorScheme cs) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Text('🐷', style: TextStyle(fontSize: 56)),
          const SizedBox(height: 12),
          Text('No expenses yet', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text('Add one, or let us pull them from your bank SMS.',
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: _showAddExpenseScreen,
            icon: const Icon(Icons.add),
            label: const Text('Add Your First Expense'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: _openSms, icon: const Text('📩'), label: const Text('Import from SMS')),
        ]),
      );

  Widget _expenseTile(Expense expense, ColorScheme cs) {
    final title = expense.description.isNotEmpty ? expense.description : expense.category;
    return Dismissible(
      key: Key(expense.id.toString()),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 22),
        decoration: BoxDecoration(color: Colors.red.shade400, borderRadius: BorderRadius.circular(22)),
        child: const Icon(Icons.delete_rounded, color: Colors.white),
      ),
      onDismissed: (_) {
        setState(() => _expenses.remove(expense));
        if (expense.id != null) _deleteExpense(expense);
      },
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(15)),
              child: Text(emojiFor(expense.category), style: const TextStyle(fontSize: 22)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 3),
                Text('${expense.category} · ${friendlyDate(expense.date)} · ${expense.paymentMethod}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
              ]),
            ),
            const SizedBox(width: 8),
            Text('-${money(expense.amount)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ]),
        ),
      ),
    );
  }
}

/// Green gradient card: this month's spend, change vs last month, and today.
class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.expenses});
  final List<Expense> expenses;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    double sum(bool Function(DateTime) f) => expenses.where((e) => f(e.date)).fold(0.0, (s, e) => s + e.amount);
    final month = sum((d) => d.year == now.year && d.month == now.month);
    final lm = DateTime(now.year, now.month - 1);
    final lastMonth = sum((d) => d.year == lm.year && d.month == lm.month);
    final today = sum((d) => d.year == now.year && d.month == now.month && d.day == now.day);
    final pct = lastMonth == 0 ? null : (month - lastMonth) / lastMonth * 100;

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [brandGreen, brandGreenDeep],
        ),
        boxShadow: [BoxShadow(color: brandGreen.withOpacity(.35), blurRadius: 24, offset: const Offset(0, 10))],
      ),
      child: Stack(children: [
        Positioned(
          right: -8,
          top: -6,
          child: Opacity(opacity: .16, child: Icon(Icons.savings_rounded, size: 110, color: Colors.white)),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Spent this month', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: month),
            duration: const Duration(milliseconds: 900),
            curve: Curves.easeOutCubic,
            builder: (_, v, __) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(money(v),
                  style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w800, letterSpacing: -1)),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _pill(pct == null
                ? '✨ First month tracked'
                : '${pct > 0 ? '📈' : '📉'} ${pct.abs().toStringAsFixed(0)}% ${pct > 0 ? 'more' : 'less'} than last month'),
            _pill('☕ Today ${money(today)}'),
          ]),
        ]),
      ]),
    );
  }

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: Colors.white.withOpacity(.16), borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12.5)),
      );
}

/// Short staggered fade/slide for list items (first screenful only).
class _FadeIn extends StatelessWidget {
  const _FadeIn({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (index > 8 || MediaQuery.of(context).disableAnimations) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 260 + index * 45),
      curve: Curves.easeOutCubic,
      builder: (_, t, c) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: c)),
      child: child,
    );
  }
}
