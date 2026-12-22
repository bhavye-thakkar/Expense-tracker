import 'package:flutter/material.dart';

import '../models/expense.dart';
import '../screens/add_expense_screen.dart';
import '../services/api_service.dart';
import '../services/regular_payments.dart';
import '../theme.dart';
import '../utils/prefs.dart';

/// A scheduled payment tapped, wherever it's listed: Edit and Delete. [expenses]: the user's, to find the ones
/// it already added.
void openRegular(BuildContext context, RegularPayment r, List<Expense> expenses) => showEditDelete(context,
    title: r.name,
    subtitle: '${money(r.amount)} · ${r.paymentMethod} · ${r.label}',
    onEdit: () => Navigator.push(
        context, MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {}, regular: r))),
    onDelete: () => deleteRegular(context, r, expenses));

/// Asks, then deletes a scheduled payment: just the schedule, or the payments it already added too.
/// False if the user backed out.
Future<bool> deleteRegular(BuildContext context, RegularPayment r, List<Expense> expenses) async {
  final messenger = ScaffoldMessenger.of(context); // the screen may close before the deletes are done
  final mine = addedBy(r, expenses), n = mine.length;
  final total = money(mine.fold(0.0, (s, e) => s + e.amount));
  final all = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Delete "${r.name}"?'),
      content: Text(n == 0
          ? 'It won\'t add itself any more.'
          : 'It won\'t add itself any more. It already added $n ${n == 1 ? 'payment' : 'payments'} ($total). '
              'Delete ${n == 1 ? 'that' : 'those'} too, or keep ${n == 1 ? 'it' : 'them'}?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        if (n > 0)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(n == 1 ? 'And its payment' : 'And its $n payments'),
          ),
        ElevatedButton(
            onPressed: () => Navigator.pop(ctx, false), child: Text(n == 0 ? 'Delete' : 'Only the schedule')),
      ],
    ),
  );
  if (all == null) return false;
  await RegularPayments.remove(r.id);
  var failed = 0;
  if (all) {
    for (final e in mine) {
      try {
        await ApiService().deleteExpense(e.id!);
      } catch (_) {
        failed++; // offline, or already deleted by hand
      }
    }
  }
  messenger.showSnackBar(SnackBar(
      content: Text(failed > 0
          ? 'Deleted ${r.name}; $failed of its payments could not be deleted'
          : !all
              ? 'Deleted ${r.name}'
              : 'Deleted ${r.name} and ${n == 1 ? 'its payment' : 'its $n payments'}')));
  return true;
}
