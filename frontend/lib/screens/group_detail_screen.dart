import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/group.dart';
import '../models/group_expense.dart';
import '../services/api_service.dart';
import 'add_group_expense_screen.dart';
import '../utils/prefs.dart';


class GroupDetailScreen extends StatefulWidget {
  final Group group;

  const GroupDetailScreen({Key? key, required this.group}) : super(key: key);

  @override
  _GroupDetailScreenState createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  final ApiService _apiService = ApiService();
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
      final s = await _apiService.getGroupSummary(widget.group.id);
      if (mounted) setState(() => _summary = s);
    } catch (_) {/* strip just stays hidden */}
  }

  Future<void> _addMember() async {
    final c = TextEditingController();
    final email = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add a member 👥'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Their Spendscape email', prefixIcon: Icon(Icons.alternate_email)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    if (email == null || email.isEmpty) return;
    try {
      final m = await _apiService.addGroupMember(widget.group.id, email);
      await _loadGroupMembers();
      await _loadSummary();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${m.name} joined the squad 🎉')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
  }

  Widget _membersStrip() {
    if (_summary.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 118,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        itemCount: _summary.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final m = _summary[i];
          final name = (m['full_name'] as String?) ?? 'Member';
          final paid = (m['paid'] as num).toDouble(), bal = (m['balance'] as num).toDouble();
          final settled = bal.abs() < 0.01;
          final chipColor =
              settled ? cs.surfaceContainerHighest : (bal > 0 ? Colors.green : Colors.orange).withOpacity(.18);
          return Container(
            width: 150,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: cs.primaryContainer,
                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
                      style: TextStyle(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer, fontSize: 13)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(name.split(' ').first,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ]),
              const Spacer(),
              Text('Paid ${money(paid, decimals: 0)}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: chipColor, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  settled
                      ? 'All settled ✅'
                      : (bal > 0 ? 'Gets ${money(bal, decimals: 0)}' : 'Owes ${money(-bal, decimals: 0)}'),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                ),
              ),
            ]),
          );
        },
      ),
    );
  }

  Future<void> _loadGroupMembers() async {
    try {
      final members = await _apiService.getGroupMembers(widget.group.id);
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
      final expenses = await _apiService.getGroupExpenses(widget.group.id);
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

  Future<void> _deleteExpense(int expenseId) async {
    try {
      await _apiService.deleteGroupExpense(widget.group.id, expenseId);
      _loadGroupExpenses();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error deleting expense: $e')),
        );
      }
    }
  }

  void _navigateToAddExpense() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddGroupExpenseScreen(
          groupId: widget.group.id,
          onExpenseAdded: _loadGroupExpenses,
        ),
      ),
    );
  }

  String _getUserName(int userId) {
    return _userNames[userId] ?? 'User $userId';
  }

  void _showExpenseDetails(GroupExpense expense) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Expense Details',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            Text('Category: ${expense.category}'),
            if (expense.description.isNotEmpty)
              Text('Description: ${expense.description}'),
            Text('Total Amount: ${money(expense.amount)}'),
            Text('Split Type: ${expense.splitType.capitalize()}'),
            Text('Paid by: ${_getUserName(expense.paidBy)}'),
            const SizedBox(height: 8),
            const Divider(),
            const Text(
              'Split Details:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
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
                        if (split.paid)
                          const Padding(
                            padding: EdgeInsets.only(left: 8.0),
                            child: Icon(
                              Icons.check_circle,
                              color: Colors.green,
                              size: 16,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildExpenseList() {
    if (_expenses.isEmpty) {
      return const Center(child: Text('No expenses in this group.'));
    }

    return ListView.builder(
      itemCount: _expenses.length,
      itemBuilder: (context, index) {
        final expense = _expenses[index];
        return Dismissible(
          key: Key(expense.id.toString()),
          background: Container(
            color: Colors.red,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 16),
            child: const Icon(Icons.delete, color: Colors.white),
          ),
          direction: DismissDirection.endToStart,
          confirmDismiss: (direction) async {
            return await showDialog(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Delete Expense'),
                content: const Text('Are you sure you want to delete this expense?'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            );
          },
          onDismissed: (direction) => _deleteExpense(expense.id),
          child: Card(
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: ListTile(
              title: Row(
                children: [
                  Text(expense.category),
                  const SizedBox(width: 8),
                  Text(
                    'by ${_getUserName(expense.paidBy)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (expense.description.isNotEmpty) Text(expense.description),
                  Text(
                    DateFormat('MMM d, yyyy').format(expense.date),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (expense.userSplit != null)
                    Text(
                      'Your share: ${money(expense.userSplit!)}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.secondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                ],
              ),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    money(expense.amount),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    expense.splitType.capitalize(),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              onTap: () => _showExpenseDetails(expense),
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
        title: Text(widget.group.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.person_add_alt_1_rounded),
            tooltip: 'Add member',
            onPressed: _addMember,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadGroupExpenses,
          ),
        ],
      ),
      body: Column(children: [
        _membersStrip(),
        Expanded(
          child: _isLoading ? const Center(child: CircularProgressIndicator()) : _buildExpenseList(),
        ),
      ]),
      floatingActionButton: FloatingActionButton(
        onPressed: _navigateToAddExpense,
        child: const Icon(Icons.add),
        tooltip: 'Add Expense',
      ),
    );
  }
}