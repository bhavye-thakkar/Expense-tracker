import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/group.dart';
import '../models/group_expense.dart';
import '../services/api_service.dart';
import 'add_group_expense_screen.dart';
import '../theme.dart';
import '../utils/prefs.dart';


/// Rename a group, change its description, or switch between splitting bills and just tracking. Only its maker
/// may. Saves it and returns the new one; null if cancelled or refused (it says why).
Future<Group?> editGroup(BuildContext context, Group group) async {
  final messenger = ScaffoldMessenger.of(context);
  final name = TextEditingController(text: group.name);
  final about = TextEditingController(text: group.description);
  var kind = group.kind;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Edit group'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: about,
            maxLength: 300,
            maxLines: 2,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Description (optional)'),
          ),
          const SizedBox(height: 16),
          Pills(
            items: const ['Split bills', 'Just track'],
            value: kind == 'track' ? 1 : 0,
            onChanged: (i) => set(() => kind = i == 1 ? 'track' : 'split'),
          ),
          const SizedBox(height: 8),
          const Text('A new kind applies to expenses added from now on.', style: TextStyle(fontSize: 13)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return null;
  try {
    final g = await ApiService()
        .updateGroup(group.id, name: name.text.trim(), kind: kind, description: about.text.trim());
    messenger.showSnackBar(const SnackBar(content: Text('Group saved')));
    return g;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
    return null;
  }
}

/// "Delete this group?" True to go ahead.
Future<bool> confirmDeleteGroup(BuildContext context, Group group) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${group.name}"?'),
        content: const Text('The group and all its expenses are deleted for every member.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    ) ??
    false;

class GroupDetailScreen extends StatefulWidget {
  final Group group;

  /// Called with the group after its maker renames it or changes its kind.
  final ValueChanged<Group>? onEdited;

  const GroupDetailScreen({Key? key, required this.group, this.onEdited}) : super(key: key);

  @override
  _GroupDetailScreenState createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  final ApiService _apiService = ApiService();
  late Group _group = widget.group;
  List<GroupExpense> _expenses = [];
  Map<int, String> _userNames = {};  // Cache for user names
  List<Map<String, dynamic>> _summary = []; // paid / share / balance per member
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadGroupMembers();
    _loadGroupExpenses();
  }

  Future<void> _loadSummary() async {
    try {
      final s = await _apiService.getGroupSummary(_group.id);
      if (mounted) setState(() => _summary = s);
    } catch (_) {/* strip just stays hidden */}
  }

  Future<void> _addMember() async {
    final c = TextEditingController();
    final who = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add a member'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Their Spendscape number or email', prefixIcon: Icon(Icons.tag_rounded)),
          ),
          const SizedBox(height: 8),
          const Text('Their 6-digit number is on their Profile.', style: TextStyle(fontSize: 13)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    if (who == null || who.isEmpty) return;
    try {
      final m = await _apiService.addGroupMember(_group.id, who);
      await _loadGroupMembers();
      await _loadSummary();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${m.name} added to the group')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
  }

  /// The group's total (everyone's expenses added up) and your share of it.
  Widget _totalCard() {
    if (_summary.isEmpty) return const SizedBox.shrink();
    final total = _summary.fold(0.0, (s, m) => s + (m['paid'] as num).toDouble());
    final me = _summary.where((m) => m['id'] == _apiService.me?['id']).firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Block(
        color: blockIndigo,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Group total', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(money(total), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -.8)),
              ),
              Text('${_expenses.length} ${_expenses.length == 1 ? 'expense' : 'expenses'} · ${_summary.length} ${_summary.length == 1 ? 'member' : 'members'}',
                  style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
          if (me != null)
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(_group.splits ? 'Your share' : 'You spent',
                  style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              Text(money((me[_group.splits ? 'share' : 'paid'] as num).toDouble(), decimals: 0),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ]),
        ]),
      ),
    );
  }

  /// One member's expenses in this group: what they paid, and their share of everything.
  void _showMember(Map<String, dynamic> m) {
    final id = m['id'] as int, name = (m['full_name'] as String?) ?? 'Member';
    final paid = _expenses.where((e) => e.paidBy == id).toList();
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .6,
        maxChildSize: .9,
        builder: (ctx, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
          Text(name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.4)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: LabelValue('Spent', money((m['paid'] as num).toDouble()), icon: Icons.payments_outlined)),
            if (_group.splits)
              Expanded(child: LabelValue('Their share', money((m['share'] as num).toDouble()), icon: Icons.pie_chart_outline)),
          ]),
          const SizedBox(height: 16),
          const Divider(),
          Text(paid.isEmpty ? 'No expenses paid yet' : 'Paid ${paid.length} ${paid.length == 1 ? 'expense' : 'expenses'}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          for (final e in paid)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Icon(iconFor(e.category), size: 20, color: cs.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.description.isNotEmpty ? e.description : e.category,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(DateFormat('d MMM').format(e.date), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                  ]),
                ),
                Text(money(e.amount), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
          if (_group.splits && _apiService.me?['id'] is int && id != _apiService.me?['id']) ...[
            const SizedBox(height: 16),
            Builder(builder: (_) {
              // ponytail: from the expenses loaded here (the newest 100); the server settles all of them
              final net = owedBetween(_expenses, _apiService.me!['id'] as int, id);
              final square = net.abs() < .01;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(square ? 'You and $name are square' : net > 0 ? '$name owes you ${money(net)}' : 'You owe $name ${money(-net)}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                if (!square) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _settleUp(id, name, net);
                    },
                    icon: const Icon(Icons.handshake_outlined),
                    label: const Text('Settle up'),
                  ),
                ],
              ]);
            }),
          ],
          // the maker can remove anyone else; anyone else can leave. The server checks they're settled up.
          if (id != _group.createdBy && (_isMaker || id == _apiService.me?['id'])) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _removeMember(id, name);
              },
              icon: const Icon(Icons.person_remove_outlined),
              label: Text(id == _apiService.me?['id'] ? 'Leave this group' : 'Remove $name from the group'),
            ),
          ],
        ]),
      ),
    );
  }

  /// Squares up with [id]: every unpaid share between you two is marked paid.
  Future<void> _settleUp(int id, String name, double net) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Settle up with $name?'),
        content: Text(net > 0
            ? 'Did $name pay you ${money(net)}? Every share between you two is marked paid.'
            : 'Did you pay $name ${money(-net)}? Every share between you two is marked paid.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, settled')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _apiService.settleUp(_group.id, id);
      await _loadGroupExpenses();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Settled up with $name')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
      }
    }
  }

  /// One share paid back (or not), from an expense's split list.
  Future<void> _markSplit(GroupExpense e, ExpenseSplit s, bool paid) async {
    final who = s.userId == _apiService.me?['id'] ? 'Your' : "${_getUserName(s.userId)}'s";
    try {
      await _apiService.setSplitPaid(_group.id, e.id, s.userId, paid);
      await _loadGroupExpenses();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('$who ${money(s.amount)} marked ${paid ? 'paid' : 'not paid'}'),
        action: SnackBarAction(label: 'Undo', onPressed: () => _markSplit(e, s, !paid)),
      ));
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$err'.replaceFirst('Exception: ', ''))));
      }
    }
  }

  Future<void> _removeMember(int id, String name) async {
    final me = id == _apiService.me?['id'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(me ? 'Leave "${_group.name}"?' : 'Remove $name?'),
        content: Text(me
            ? 'You stop seeing this group. Your expenses in it stay, for the others.'
            : '$name stops seeing this group. Their expenses in it stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(me ? 'Leave' : 'Remove')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _apiService.removeGroupMember(_group.id, id);
      if (!mounted) return;
      if (me) {
        Navigator.pop(context, 'left');
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name removed')));
        _loadGroupMembers();
        _loadSummary();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
      }
    }
  }

  Widget _membersStrip() {
    if (_summary.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 136,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        itemCount: _summary.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final m = _summary[i];
          final name = (m['full_name'] as String?) ?? 'Member';
          final paid = (m['paid'] as num).toDouble(), bal = (m['balance'] as num).toDouble();
          final settled = bal.abs() < 0.01;
          final color = _memberColors[i % _memberColors.length], ink = inkOn(color);
          return SizedBox(
            width: 156,
            child: Block(
              color: color,
              onTap: () => _showMember(m),
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: ink.withOpacity(.15),
                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
                      style: TextStyle(fontWeight: FontWeight.w800, color: ink, fontSize: 13)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(name.split(' ').first,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ]),
              const Spacer(),
              Text(_group.splits ? 'Spent ${money(paid, decimals: 0)}' : 'Spent',
                  style: TextStyle(color: ink.withOpacity(.75), fontSize: 13)),
              const SizedBox(height: 2),
              Text(
                !_group.splits
                    ? money(paid, decimals: 0)
                    : settled
                        ? 'Settled'
                        : (bal > 0 ? 'Gets ${money(bal, decimals: 0)}' : 'Owes ${money(-bal, decimals: 0)}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: -.2),
              ),
            ]),
            ),
          );
        },
      ),
    );
  }

  Future<void> _loadGroupMembers() async {
    try {
      final members = await _apiService.getGroupMembers(_group.id);
      setState(() {
        _userNames = {for (var member in members) member.id: member.name};
      });
    } catch (e) {
      print('Error loading group members: $e');
    }
  }

  Future<void> _loadGroupExpenses() async {
    _loadSummary();
    setState(() => _isLoading = true);
    try {
      final expenses = await _apiService.getGroupExpenses(_group.id);
      setState(() => _expenses = expenses);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading expenses: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Swiped away: hidden at once, deleted for everyone only if Undo isn't tapped.
  void _deleteExpense(GroupExpense expense, int index) {
    showUndo(context, 'Expense deleted for everyone',
        undo: () {
          if (mounted) setState(() => _expenses.insert(index.clamp(0, _expenses.length), expense));
        },
        commit: () async {
          await _apiService.deleteGroupExpense(_group.id, expense.id);
          if (mounted) _loadSummary();
        });
  }

  bool get _isMaker => _apiService.me?['id'] == _group.createdBy;

  Future<void> _editGroup() async {
    final g = await editGroup(context, _group);
    if (g == null || !mounted) return;
    setState(() => _group = g);
    widget.onEdited?.call(g);
  }

  /// Asks, then goes back to the group list, which hides the group and offers Undo before deleting it.
  Future<void> _deleteGroup() async {
    if (await confirmDeleteGroup(context, _group) && mounted) Navigator.pop(context, 'deleted');
  }

  void _navigateToAddExpense() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddGroupExpenseScreen(
          groupId: _group.id,
          splits: _group.splits,
          onExpenseAdded: _loadGroupExpenses,
        ),
      ),
    );
  }

  static const _memberColors = [blockLime, blockSalmon, blockPeriwinkle, blockForest, blockAmber, blockLavender];

  String _getUserName(int userId) {
    return _userNames[userId] ?? 'User $userId';
  }

  void _showExpenseDetails(GroupExpense expense) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(money(expense.amount), style: Theme.of(context).textTheme.headlineMedium),
            Text(expense.category, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 16),
            if (expense.description.isNotEmpty) Text(expense.description, style: const TextStyle(fontSize: 16)),
            Text('Paid by ${_getUserName(expense.paidBy)} · split ${expense.splitType}'),
            const SizedBox(height: 8),
            const Divider(),
            const Text('Split', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            ...expense.splits.map(
              (split) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(_getUserName(split.userId)),
                    ),
                    Row(
                      children: [
                        Text(
                          money(split.amount),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        // whoever paid owes nothing; the two people in a share, or the maker, mark it paid back
                        if (_group.splits && split.userId != expense.paidBy) ...[
                          const SizedBox(width: 8),
                          if ([split.userId, expense.paidBy].contains(_apiService.me?['id']) || _isMaker)
                            TextButton.icon(
                              onPressed: () {
                                Navigator.pop(context);
                                _markSplit(expense, split, !split.paid);
                              },
                              icon: Icon(split.paid ? Icons.check_circle_rounded : Icons.radio_button_unchecked, size: 18),
                              label: Text(split.paid ? 'Paid' : 'Mark paid'),
                            )
                          else if (split.paid)
                            const Icon(Icons.check_circle_outline_rounded, size: 18),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (expense.paidBy == _apiService.me?['id'] || _isMaker) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    final index = _expenses.indexOf(expense);
                    setState(() => _expenses.remove(expense));
                    _deleteExpense(expense, index);
                  },
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Delete'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    Navigator.push(
                        this.context, // the screen's: the sheet's own context is closing
                        MaterialPageRoute(
                            builder: (_) => AddGroupExpenseScreen(
                                groupId: _group.id,
                                splits: _group.splits,
                                expense: expense,
                                onExpenseAdded: _loadGroupExpenses)));
                  },
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
              ),
            ],
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildExpenseList() {
    if (_expenses.isEmpty) {
      return Center(
          child: Text('No expenses in this group yet.',
              style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.onSurfaceVariant)));
    }

    final cs = Theme.of(context).colorScheme;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 96),
      itemCount: _expenses.length,
      itemBuilder: (context, index) {
        final expense = _expenses[index];
        return Dismissible(
          key: Key(expense.id.toString()),
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 24),
            margin: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(color: const Color(0xFFE5484D), borderRadius: BorderRadius.circular(24)),
            child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
          ),
          direction: DismissDirection.endToStart,
          onDismissed: (direction) {
            setState(() => _expenses.removeAt(index));
            _deleteExpense(expense, index);
          },
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _showExpenseDetails(expense),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: colorFor(expense.category), shape: BoxShape.circle),
                  child: Icon(iconFor(expense.category), size: 22, color: inkOn(colorFor(expense.category))),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(expense.description.isNotEmpty ? expense.description : expense.category,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('${_getUserName(expense.paidBy)} paid · ${DateFormat('d MMM').format(expense.date)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                  ]),
                ),
                const SizedBox(width: 12),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(money(expense.amount), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  if (expense.userSplit != null && _group.splits)
                    Text('You ${money(expense.userSplit!)}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
                ]),
              ]),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_group.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_alt_1_rounded),
            tooltip: 'Add member',
            onPressed: _addMember,
          ),
          if (_isMaker)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit group',
              onPressed: _editGroup,
            ),
          // the rest in a menu, so a phone-width bar still has room for the group's name
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _loadGroupExpenses,
                child: const ListTile(leading: Icon(Icons.refresh_rounded), title: Text('Refresh')),
              ),
              PopupMenuItem(
                value: () => exportCsv(context, '/groups/${_group.id}/export', '${_group.name} expenses.csv'),
                child: const ListTile(leading: Icon(Icons.download_rounded), title: Text('Export as CSV')),
              ),
              if (_isMaker)
                PopupMenuItem(
                  value: _deleteGroup,
                  child: const ListTile(leading: Icon(Icons.delete_outline_rounded), title: Text('Delete group')),
                ),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(children: [
        if (_group.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(_group.description,
                  style: TextStyle(fontSize: 14, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
          ),
        _totalCard(),
        _membersStrip(),
        Expanded(
          child: _isLoading ? const Center(child: CircularProgressIndicator()) : _buildExpenseList(),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _navigateToAddExpense,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add expense', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}