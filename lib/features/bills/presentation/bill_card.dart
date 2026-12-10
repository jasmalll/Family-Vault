import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../../documents/domain/doc_utils.dart';
import '../domain/bill_logic.dart';

class BillCard extends StatelessWidget {
  const BillCard({
    super.key,
    required this.bill,
    required this.now,
    required this.onTogglePaid,
    required this.onEdit,
    required this.onDelete,
  });

  final Bill bill;
  final DateTime now;
  final VoidCallback onTogglePaid;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final status =
        billStatus(dueDate: bill.dueDate, isPaid: bill.isPaid, now: now);
    final days = daysUntilDue(bill.dueDate, now);
    final recurrence = Recurrence.fromKey(bill.recurrence);
    final tags = splitTags(bill.tags);

    final warn = dark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00);
    final (Color color, String label) = switch (status) {
      BillStatus.paid => (p.primary, 'Paid'),
      BillStatus.overdue => (
          scheme.error,
          days == -1 ? 'Overdue by 1 day' : 'Overdue by ${-days} days'
        ),
      BillStatus.dueSoon => (
          warn,
          days == 0
              ? 'Due today'
              : days == 1
                  ? 'Due tomorrow'
                  : 'Due in $days days'
        ),
      BillStatus.upcoming => (
          p.textMuted,
          'Due ${DateFormat('d MMM yyyy').format(bill.dueDate)}'
        ),
    };

    return NeuSurface(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
      onTap: onEdit,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            tooltip: bill.isPaid ? 'Mark as unpaid' : 'Mark as paid',
            onPressed: onTogglePaid,
            icon: Icon(
              bill.isPaid ? Icons.check_circle : Icons.radio_button_unchecked,
              color: bill.isPaid ? p.primary : p.textMuted,
              size: 28,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bill.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleMedium?.copyWith(
                      decoration:
                          bill.isPaid ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    recurrence == Recurrence.none
                        ? DateFormat('d MMM yyyy').format(bill.dueDate)
                        : '${DateFormat('d MMM yyyy').format(bill.dueDate)} · ${recurrence.label}',
                    style: t.bodySmall?.copyWith(color: p.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(label,
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: color)),
                      ),
                      for (final tag in tags.take(2))
                        Text('#$tag',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: p.primary)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(formatRupees(bill.amountPaise), style: t.titleMedium),
                if (bill.receiptDocumentId != null)
                  IconButton(
                    tooltip: 'Open receipt',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.receipt_long_outlined,
                        color: p.primary, size: 22),
                    onPressed: () =>
                        context.push('/doc/${bill.receiptDocumentId}'),
                  ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Bill options',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'edit') onEdit();
              if (v == 'delete') onDelete();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }
}
