import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/group_expense.dart';
import '../models/group_member.dart';
import '../services/api_service.dart';
import '../widgets/custom_split_form.dart';

extension StringExtension on String {
  String capitalize() {
    return "${this[0].toUpperCase()}${substring(1)}";
  }
}

class AddGroupExpenseScreen extends StatefulWidget {
  final int groupId;
  final VoidCallback onExpenseAdded;
  final bool splits; // false in a "just track" group: nothing to split, so no split options
  final GroupExpense? expense; // edit this one instead of adding

  const AddGroupExpenseScreen({
    Key? key,
    required this.groupId,
    required this.onExpenseAdded,
    this.splits = true,
    this.expense,
  }) : super(key: key);

  @override
  _AddGroupExpenseScreenState createState() => _AddGroupExpenseScreenState();
}

class _AddGroupExpenseScreenState extends State<AddGroupExpenseScreen> {
  final _formKey = GlobalKey<FormState>();
  final _apiService = ApiService();

  DateTime _selectedDate = DateTime.now();
  String? _selectedCategory;
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();
  String _splitType = 'equal';
  bool _isLoading = false;
  bool _isLoadingMembers = false;
  Map<int, double>? _customSplits;
  List<GroupMember> _groupMembers = [];

  final _categories = [
    'Food',
    'Transportation',
    'Shopping',
    'Bills',
    'Entertainment',
    'Health',
    'Education',
    'Other'
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.expense;
    if (e != null) {
      _selectedDate = e.date;
      _selectedCategory = _categories.contains(e.category) ? e.category : 'Other';
      _amountController.text = e.amount.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
      _descriptionController.text = e.description;
      _splitType = e.splitType == 'custom' ? 'custom' : 'equal';
      // the backend keeps amounts, not the percentages they came from
      if (_splitType == 'custom' && e.amount > 0) {
        _customSplits = {for (final s in e.splits) s.userId: s.amount / e.amount * 100};
      }
    }
    _loadGroupMembers();
  }

  Future<void> _loadGroupMembers() async {
    setState(() => _isLoadingMembers = true);
    try {
      final members = await _apiService.getGroupMembers(widget.groupId);
      setState(() {
        _groupMembers = members;
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading group members: $e')),
      );
    } finally {
      setState(() => _isLoadingMembers = false);
    }
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );

    if (picked != null && picked != _selectedDate) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _submitExpense() async {
    if (_formKey.currentState!.validate()) {
      if (_splitType == 'custom') {
        if (_groupMembers.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Cannot create custom split with no group members'),
            ),
          );
          return;
        }
        
        if (_customSplits == null ||
            (_customSplits!.values.fold<double>(0.0, (sum, value) => sum + value) - 100.0).abs() >
                0.01) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Custom split percentages must sum to 100%'),
            ),
          );
          return;
        }
      }

      setState(() => _isLoading = true);

      try {
        final expense = GroupExpense(
          id: 0,
          groupId: widget.groupId,
          paidBy: 0,
          date: _selectedDate,
          category: _selectedCategory!,
          amount: double.parse(_amountController.text),
          description: _descriptionController.text,
          splitType: _splitType,
          customSplits: _splitType == 'custom' ? _customSplits : null,
          splits: [],
        );

        if (widget.expense == null) {
          await _apiService.createGroupExpense(widget.groupId, expense);
        } else {
          await _apiService.updateGroupExpense(widget.groupId, widget.expense!.id, expense);
        }
        if (mounted) {
          widget.onExpenseAdded();
          Navigator.pop(context);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error saving expense: $e')),
          );
        }
      } finally {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  /// Asks, then deletes the group expense being edited, for everyone.
  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this expense?'),
        content: const Text('It is deleted for everyone in the group.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _isLoading = true);
    try {
      await _apiService.deleteGroupExpense(widget.groupId, widget.expense!.id);
      if (!mounted) return;
      widget.onExpenseAdded(); // reloads the group
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))));
    }
  }

  Widget _buildSplitTypeSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          value: _splitType,
          decoration: const InputDecoration(
            labelText: 'Split Type',
            prefixIcon: Icon(Icons.group),
          ),
          items: ['equal', 'custom']
              .map((type) => DropdownMenuItem(
                    value: type,
                    child: Text(type.capitalize()),
                  ))
              .toList(),
          onChanged: (value) => setState(() => _splitType = value!),
          validator: (value) => value == null ? 'Please select a split type' : null,
        ),
        if (_splitType == 'custom') ...[
          const SizedBox(height: 16),
          const Text(
            'Custom Split Percentages',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (_isLoadingMembers)
            const Center(child: CircularProgressIndicator())
          else
            CustomSplitForm(
              members: _groupMembers,
              onSplitsChanged: (splits) => _customSplits = splits,
              initial: widget.expense == null ? null : _customSplits,
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.expense == null ? 'Add group expense' : 'Edit group expense'),
        actions: [
          if (widget.expense != null)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _isLoading ? null : _delete,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              InkWell(
                onTap: () => _selectDate(context),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Date',
                    prefixIcon: Icon(Icons.calendar_today),
                  ),
                  child: Text(
                    DateFormat('MMMM dd, yyyy').format(_selectedDate),
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: _selectedCategory,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  prefixIcon: Icon(Icons.category),
                ),
                items: _categories
                    .map((category) => DropdownMenuItem(
                          value: category,
                          child: Text(category),
                        ))
                    .toList(),
                onChanged: (value) => setState(() => _selectedCategory = value),
                validator: (value) =>
                    value == null ? 'Please select a category' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amountController,
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                keyboardType: TextInputType.number,
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter an amount';
                  }
                  if (double.tryParse(value) == null) {
                    return 'Please enter a valid number';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _descriptionController,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  prefixIcon: Icon(Icons.description),
                ),
                maxLines: 2,
              ),
              if (widget.splits) ...[
                const SizedBox(height: 16),
                _buildSplitTypeSelector(),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _isLoading ? null : _submitExpense,
                child: _isLoading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Theme.of(context).colorScheme.surface))
                    : const Text('Save expense'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
