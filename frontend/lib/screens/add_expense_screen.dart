import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/expense.dart';
import '../services/api_service.dart';
import '../theme.dart';
import '../utils/prefs.dart';
import 'login_screen.dart';
import 'home_screen.dart';

class AddExpenseScreen extends StatefulWidget {
  final Function() onExpenseAdded;

  const AddExpenseScreen({
    Key? key,
    required this.onExpenseAdded,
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

  final _paymentMethods = [
    'Cash',
    'Credit Card',
    'Debit Card',
    'UPI',
    'Net Banking',
    'Other'
  ];

  Future<void> _selectDate(BuildContext context) async {
    final picked = await showDatePicker(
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
      setState(() => _isLoading = true);

      try {
        if (!_apiService.isAuthenticated) {
          if (mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                builder: (context) => LoginScreen(
                  onLoginSuccess: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const HomeScreen(),
                      ),
                    );
                  },
                ),
              ),
            );
          }
          return;
        }

        final expense = Expense(
          date: _selectedDate, // Use selected date
          category: _selectedCategory!,
          amount: double.parse(_amountController.text),
          description: _descriptionController.text,
          paymentMethod: _selectedPaymentMethod!,
        );

        await _apiService.createExpense(expense);
        widget.onExpenseAdded();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Expense added')),
          );
          Navigator.pop(context);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not add expense: $e')),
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
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Add expense')),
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
              _choices('Category', _categories, _selectedCategory, (v) => setState(() => _selectedCategory = v),
                  icon: iconFor),
              const SizedBox(height: 24),
              _choices('Paid with', _paymentMethods, _selectedPaymentMethod,
                  (v) => setState(() => _selectedPaymentMethod = v)),
              const SizedBox(height: 24),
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
                        child: Text(DateFormat('EEEE, d MMMM').format(_selectedDate),
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      ),
                      Text('Change', style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
              const SizedBox(height: 12),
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
                    : const Text('Save expense'),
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
            Semantics(
              button: true,
              selected: field.value == item,
              child: Material(
                color: field.value == item ? cs.onSurface : Colors.transparent,
                shape: StadiumBorder(side: BorderSide(color: field.value == item ? cs.onSurface : cs.outline)),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () {
                    field.didChange(item);
                    onPick(item);
                  },
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(icon == null ? 16 : 12, 10, 16, 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (icon != null) ...[
                        Icon(icon(item), size: 18, color: field.value == item ? cs.surface : cs.onSurface),
                        const SizedBox(width: 6),
                      ],
                      Text(item,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: field.value == item ? cs.surface : cs.onSurface)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
        if (field.hasError)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(field.errorText!, style: TextStyle(fontSize: 12, color: cs.error)),
          ),
      ]),
    );
  }
}
