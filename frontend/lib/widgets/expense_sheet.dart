import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/expense.dart';
import '../screens/add_expense_screen.dart';
import '../services/api_service.dart';
import '../services/regular_payments.dart';
import '../services/tags.dart';
import '../theme.dart';
import '../utils/prefs.dart';

/// Takes a saved expense off every list at once; it's deleted on the server only if Undo isn't tapped.
void deleteWithUndo(BuildContext context, Expense e) {
  ApiService.hide(e.id!, true);
  showUndo(context, 'Expense deleted',
      undo: () => ApiService.hide(e.id!, false), commit: () => ApiService().deleteExpense(e.id!));
}

/// One payment, opened from a list: how much, what, when, how it was paid, its tags, with Edit and Delete when
/// it's saved (has an id). [onDelete] replaces the usual delete, for a list that hides the row itself.
void showExpenseSheet(BuildContext context, Expense e, {VoidCallback? onDelete}) {
  HapticFeedback.selectionClick();
  final delete = onDelete ??
      (e.id == null
          ? null
          : () => deleteWithUndo(context, e));
  final cs = Theme.of(context).colorScheme;
  final title = e.description.isEmpty ? e.category : e.description.replaceFirst(regularMark, '');
  final tags = tagsOf(e);
  Widget row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(v, textAlign: TextAlign.end, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconRing(iconFor(e.category), color: colorFor(e.category)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -.4)),
            ),
          ]),
          const SizedBox(height: 16),
          Text('−${money(e.amount)}', style: mono(34)),
          const SizedBox(height: 8),
          const Divider(),
          row('When', DateFormat('EEEE, d MMMM yyyy').format(e.date)),
          row('Category', e.category),
          row('Paid by', e.paymentMethod),
          if (tags.isNotEmpty) row('Tags', tags.map((t) => '#$t').join('  ')),
          if (e.description.startsWith(regularMark)) row('Added by', 'A scheduled payment'),
          if (e.id != null || delete != null) ...[
            const SizedBox(height: 12),
            Row(children: [
              if (e.id != null)
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      Navigator.push(context,
                          MaterialPageRoute(builder: (_) => AddExpenseScreen(onExpenseAdded: () {}, draft: e)));
                    },
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                ),
              if (e.id != null && delete != null) const SizedBox(width: 12),
              if (delete != null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      delete();
                    },
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Delete'),
                  ),
                ),
            ]),
          ],
        ]),
      ),
    ),
  );
}

/// "Already there?" for the payment being added, [adding] ("₹300 by UPI"): [found] are the ones with its amount on
/// its day, each with where and how it was paid, to tell them apart long after. Answers which one it is, or
/// (same: null) for a new payment; null = closed without an answer.
Future<({Expense? same})?> askSameOne(BuildContext context, List<Expense> found, String adding) {
  final cs = Theme.of(context).colorScheme, one = found.length == 1;
  return showDialog<({Expense? same})>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.warning_amber_rounded),
      title: Text(one ? 'Already there?' : 'You have ${found.length} like this'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(one ? 'Is this the $adding you are adding?' : 'Which one is the $adding you are adding?'),
        for (final e in found)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outline)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                leading: Icon(iconFor(e.category)),
                title: Text(e.description.isEmpty ? e.category : e.description.replaceFirst(regularMark, ''),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                subtitle: Text([
                  '${money(e.amount)} by ${e.paymentMethod}',
                  // a day picked by hand has no time
                  '${friendlyDate(e.date)}${e.date.hour + e.date.minute == 0 ? '' : DateFormat(', h:mm a').format(e.date)}',
                  if (e.description.isNotEmpty) e.category,
                ].join(' · ')),
                trailing: one ? null : const Icon(Icons.chevron_right_rounded),
                onTap: one ? null : () => Navigator.pop(ctx, (same: e)),
              ),
            ),
          ),
      ]),
      actions: one
          ? [
              TextButton(onPressed: () => Navigator.pop(ctx, (same: null)), child: const Text('No, add it too')),
              ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, (same: found.first)), child: const Text('Yes, same one')),
            ]
          : [
              OutlinedButton(
                  onPressed: () => Navigator.pop(ctx, (same: null)), child: const Text('None, add a new one')),
            ],
    ),
  );
}
