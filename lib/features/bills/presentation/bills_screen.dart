import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../../documents/application/document_service.dart';
import '../../documents/presentation/document_actions.dart';
import '../application/bill_service.dart';
import '../application/bills_providers.dart';
import '../domain/bill_logic.dart';
import 'bill_card.dart';
import 'bill_form_sheet.dart';

enum _Filter { all, unpaid, overdue, paid }

class BillsScreen extends ConsumerStatefulWidget {
  const BillsScreen({super.key});

  @override
  ConsumerState<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends ConsumerState<BillsScreen> {
  _Filter _filter = _Filter.all;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openForm({Bill? existing}) async {
    String? receiptTitle;
    if (existing?.receiptDocumentId != null) {
      receiptTitle = await ref
          .read(documentServiceProvider)
          .receiptTitle(existing!.receiptDocumentId!);
    }
    if (!mounted) return;
    final docs = ref.read(documentServiceProvider);
    final draft = await showModalBottomSheet<BillDraft>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => BillFormSheet(
        heading: existing == null ? 'Add bill' : 'Edit bill',
        confirmLabel: existing == null ? 'Add bill' : 'Save changes',
        existing: existing,
        existingReceiptTitle: receiptTitle,
        onAttach: () => pickAndStageDocument(sheetContext, ref),
        onDiscard: docs.discard,
      ),
    );
    if (draft == null) return;
    try {
      await ref.read(billServiceProvider).save(draft, existing: existing);
      _snack(existing == null ? 'Bill added' : 'Bill updated');
    } catch (_) {
      // BillService cleans up after itself; any leftover staged file is
      // removed by the orphan sweep on the next visit to Home.
      _snack('Could not save the bill.');
    }
  }

  Future<void> _togglePaid(Bill bill) async {
    final service = ref.read(billServiceProvider);
    final markPaid = !bill.isPaid;
    try {
      await service.setPaid(bill, markPaid);
    } catch (_) {
      _snack('Could not update the bill.');
      return;
    }
    final recurrence = Recurrence.fromKey(bill.recurrence);
    if (!markPaid || recurrence == Recurrence.none || !mounted) return;

    final next = nextDueDate(bill.dueDate, recurrence);
    final schedule = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Schedule the next bill?'),
        content: Text(
            'Create the next ${recurrence.label.toLowerCase()} "${bill.title}" '
            'bill, due ${DateFormat('d MMM yyyy').format(next)}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Schedule'),
          ),
        ],
      ),
    );
    if (schedule != true) return;
    try {
      final created = await service.scheduleNext(bill);
      _snack(created ? 'Next bill scheduled' : 'The next bill already exists');
    } catch (_) {
      _snack('Could not schedule the next bill.');
    }
  }

  Future<void> _confirmDelete(Bill bill) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${bill.title}"?'),
        content: Text(bill.receiptDocumentId == null
            ? 'This bill will be removed.'
            : 'This bill and its attached receipt (encrypted file) will be '
                'permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(billServiceProvider).delete(bill);
      _snack('Bill deleted');
    } catch (_) {
      _snack('Could not delete the bill.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(billsProvider);
    final all = async.value ?? const <Bill>[];
    final now = DateTime.now();

    BillLite lite(Bill b) =>
        (amountPaise: b.amountPaise, dueDate: b.dueDate, isPaid: b.isPaid);
    bool overdue(Bill b) =>
        billStatus(dueDate: b.dueDate, isPaid: b.isPaid, now: now) ==
        BillStatus.overdue;

    final summary = summarizeBills(all.map(lite), now);
    final counts = {
      _Filter.all: all.length,
      _Filter.unpaid: all.where((b) => !b.isPaid).length,
      _Filter.overdue: all.where(overdue).length,
      _Filter.paid: all.where((b) => b.isPaid).length,
    };
    final shown = all.where((b) {
      switch (_filter) {
        case _Filter.all:
          return true;
        case _Filter.unpaid:
          return !b.isPaid;
        case _Filter.overdue:
          return overdue(b);
        case _Filter.paid:
          return b.isPaid;
      }
    }).toList()
      ..sort((a, b) => compareBills(lite(a), lite(b)));

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: const Text('Bills'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('Add bill'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
        children: [
          _SummaryCard(summary: summary),
          const SizedBox(height: 18),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in _Filter.values) ...[
                  if (f != _Filter.all) const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text('${_label(f)} (${counts[f]})'),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (async.isLoading && all.isEmpty)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (shown.isEmpty)
            SizedBox(
              height: 280,
              child: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: all.isEmpty ? 'No bills yet' : 'Nothing here',
                message: all.isEmpty
                    ? 'Tap "Add bill" to track amounts, due dates and receipts.'
                    : 'No bills match this filter.',
              ),
            )
          else
            for (final b in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: BillCard(
                  bill: b,
                  now: now,
                  onTogglePaid: () => _togglePaid(b),
                  onEdit: () => _openForm(existing: b),
                  onDelete: () => _confirmDelete(b),
                ),
              ),
        ],
      ),
    );
  }

  static String _label(_Filter f) => switch (f) {
        _Filter.all => 'All',
        _Filter.unpaid => 'Unpaid',
        _Filter.overdue => 'Overdue',
        _Filter.paid => 'Paid',
      };
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});
  final BillSummary summary;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final warn = dark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00);

    Widget tile(String title, int count, int paise, Color color) => Expanded(
          child: NeuSurface(
            radius: 18,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: t.labelLarge?.copyWith(color: p.textMuted)),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(formatRupees(paise),
                      style: t.titleLarge?.copyWith(color: color)),
                ),
                Text('$count bill${count == 1 ? '' : 's'}',
                    style: t.bodySmall?.copyWith(color: p.textMuted)),
              ],
            ),
          ),
        );

    return Column(
      children: [
        NeuSurface(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total unpaid',
                        style: t.labelLarge?.copyWith(color: p.textMuted)),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(formatRupees(summary.unpaidPaise),
                          style: t.headlineMedium),
                    ),
                    Text(
                        '${summary.unpaidCount} unpaid bill${summary.unpaidCount == 1 ? '' : 's'}',
                        style: t.bodyMedium?.copyWith(color: p.textMuted)),
                  ],
                ),
              ),
              const NeuCircle(icon: Icons.account_balance_wallet_outlined, size: 56),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            tile('Due soon', summary.dueSoonCount, summary.dueSoonPaise, warn),
            const SizedBox(width: 16),
            tile('Overdue', summary.overdueCount, summary.overduePaise,
                scheme.error),
          ],
        ),
      ],
    );
  }
}
