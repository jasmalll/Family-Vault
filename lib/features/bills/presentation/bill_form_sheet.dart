import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../documents/application/document_service.dart';
import '../../documents/domain/doc_utils.dart';
import '../application/bill_service.dart';
import '../domain/bill_logic.dart';

/// Add / edit a bill. Returns a [BillDraft], or null when dismissed.
/// A receipt chosen here is already encrypted (staged); if the sheet is
/// dismissed without saving, [onDiscard] deletes it again.
class BillFormSheet extends StatefulWidget {
  const BillFormSheet({
    super.key,
    required this.heading,
    required this.confirmLabel,
    required this.onAttach,
    required this.onDiscard,
    this.existing,
    this.existingReceiptTitle,
  });

  final String heading;
  final String confirmLabel;
  final Bill? existing;
  final String? existingReceiptTitle;
  final Future<StagedDocument?> Function() onAttach;
  final Future<void> Function(StagedDocument) onDiscard;

  @override
  State<BillFormSheet> createState() => _BillFormSheetState();
}

class _BillFormSheetState extends State<BillFormSheet> {
  late final TextEditingController _title =
      TextEditingController(text: widget.existing?.title ?? '');
  late final TextEditingController _amount = TextEditingController(
      text: widget.existing == null
          ? ''
          : paiseToInput(widget.existing!.amountPaise));
  late final TextEditingController _tags = TextEditingController(
      text: (widget.existing?.tags ?? '').split(',').join(', '));
  late DateTime _due = widget.existing?.dueDate ?? dateOnly(DateTime.now());
  late Recurrence _recurrence =
      Recurrence.fromKey(widget.existing?.recurrence ?? 'none');

  StagedDocument? _staged;
  bool _removeExisting = false;
  bool _submitted = false;
  String? _titleError;
  String? _amountError;

  @override
  void dispose() {
    final staged = _staged;
    if (!_submitted && staged != null) widget.onDiscard(staged);
    _title.dispose();
    _amount.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10),
      helpText: 'Due date',
    );
    if (picked != null) setState(() => _due = dateOnly(picked));
  }

  Future<void> _attach() async {
    final next = await widget.onAttach();
    if (next == null) return;
    if (!mounted) {
      await widget.onDiscard(next);
      return;
    }
    final previous = _staged;
    setState(() => _staged = next);
    if (previous != null) await widget.onDiscard(previous);
  }

  Future<void> _removeStaged() async {
    final previous = _staged;
    setState(() => _staged = null);
    if (previous != null) await widget.onDiscard(previous);
  }

  void _submit() {
    final title = _title.text.trim();
    final paise = parseRupeesToPaise(_amount.text);
    setState(() {
      _titleError = title.isEmpty ? 'Enter a title.' : null;
      _amountError = (paise == null || paise <= 0)
          ? 'Enter an amount like 1250 or 1250.50'
          : null;
    });
    if (_titleError != null || _amountError != null) return;

    _submitted = true;
    Navigator.of(context).pop(BillDraft(
      title: title,
      amountPaise: paise!,
      dueDate: _due,
      recurrence: _recurrence,
      tags: normalizeTags(_tags.text),
      newReceipt: _staged,
      removeReceipt: _removeExisting && _staged == null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    final hasExisting =
        widget.existing?.receiptDocumentId != null && !_removeExisting;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.heading, style: t.titleLarge),
            const SizedBox(height: 16),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 60,
              decoration:
                  InputDecoration(labelText: 'Title', errorText: _titleError),
            ),
            const SizedBox(height: 4),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              controller: _amount,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '₹ ',
                errorText: _amountError,
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event_outlined),
              label: Text('Due ${DateFormat('d MMM yyyy').format(_due)}'),
            ),
            const SizedBox(height: 16),
            Text('Repeats', style: t.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in Recurrence.values)
                  ChoiceChip(
                    label: Text(r == Recurrence.none ? 'None' : r.label),
                    selected: r == _recurrence,
                    onSelected: (_) => setState(() => _recurrence = r),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'Tags',
                hintText: 'electricity, home',
                helperText: 'Separate with commas',
              ),
            ),
            const SizedBox(height: 16),
            Text('Receipt / bill copy', style: t.titleSmall),
            const SizedBox(height: 8),
            if (_staged != null)
              _ReceiptRow(
                label: 'New file attached (encrypted)',
                onRemove: _removeStaged,
                onReplace: _attach,
              )
            else if (hasExisting)
              _ReceiptRow(
                label: widget.existingReceiptTitle ?? 'Receipt attached',
                onRemove: () => setState(() => _removeExisting = true),
                onReplace: _attach,
              )
            else
              OutlinedButton.icon(
                onPressed: _attach,
                icon: const Icon(Icons.attach_file),
                label: const Text('Attach PDF or image'),
              ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Cancel', style: TextStyle(color: p.textMuted)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _submit,
                    child: Text(widget.confirmLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceiptRow extends StatelessWidget {
  const _ReceiptRow({
    required this.label,
    required this.onRemove,
    required this.onReplace,
  });

  final String label;
  final VoidCallback onRemove;
  final VoidCallback onReplace;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.receipt_long_outlined, color: p.primary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
          ),
          IconButton(
            tooltip: 'Replace',
            icon: const Icon(Icons.swap_horiz),
            onPressed: onReplace,
          ),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.close),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
