import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/expense.dart';
import '../services/regular_payments.dart';
import '../services/tags.dart';
import '../theme.dart';
import '../utils/prefs.dart';

/// One payment, opened from a list: how much, what, when, how it was paid, its tags. Delete when [onDelete] is given.
void showExpenseSheet(BuildContext context, Expense e, {VoidCallback? onDelete}) {
  HapticFeedback.selectionClick();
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
          if (onDelete != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                onDelete();
              },
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Delete'),
            ),
          ],
        ]),
      ),
    ),
  );
}
