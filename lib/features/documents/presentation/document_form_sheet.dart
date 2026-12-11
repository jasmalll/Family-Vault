import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/models/doc_category.dart';
import '../application/document_service.dart';
import '../domain/doc_utils.dart';

/// Bottom sheet used to add a document (after encryption) and to edit details.
/// Returns a [DocumentDraft], or null when dismissed.
class DocumentFormSheet extends StatefulWidget {
  const DocumentFormSheet({
    super.key,
    required this.heading,
    required this.confirmLabel,
    required this.initialTitle,
    required this.initialCategory,
    required this.initialTags,
    required this.initialExpiry,
    required this.initialSectionId,
    required this.sections,
    required this.allowMove,
  });

  final String heading;
  final String confirmLabel;
  final String initialTitle;
  final DocCategory initialCategory;
  final String initialTags;
  final DateTime? initialExpiry;
  final String initialSectionId;
  final List<Section> sections; // sections a document can live in
  final bool allowMove;

  @override
  State<DocumentFormSheet> createState() => _DocumentFormSheetState();
}

class _DocumentFormSheetState extends State<DocumentFormSheet> {
  late final TextEditingController _title =
      TextEditingController(text: widget.initialTitle);
  late final TextEditingController _tags =
      TextEditingController(text: widget.initialTags.split(',').join(', '));
  late DocCategory _category = widget.initialCategory;
  late String _sectionId = widget.initialSectionId;
  DateTime? _expiry;
  String? _error;

  @override
  void initState() {
    super.initState();
    _expiry = widget.initialExpiry;
  }

  @override
  void dispose() {
    _title.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 30),
      helpText: 'Expiry date',
    );
    if (picked != null) setState(() => _expiry = picked);
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Enter a title.');
      return;
    }
    Navigator.of(context).pop(DocumentDraft(
      title: title,
      category: _category.key,
      tags: normalizeTags(_tags.text),
      expiry: _expiry,
      sectionId: _sectionId,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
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
              maxLength: 80,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(labelText: 'Title', errorText: _error),
            ),
            const SizedBox(height: 4),
            Text('Category', style: t.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in DocCategory.values)
                  ChoiceChip(
                    label: Text(c.label),
                    avatar: Icon(c.icon, size: 18),
                    selected: c == _category,
                    onSelected: (_) => setState(() => _category = c),
                  ),
              ],
            ),
            if (widget.allowMove && widget.sections.length > 1) ...[
              const SizedBox(height: 16),
              Text('Section', style: t.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in widget.sections)
                    ChoiceChip(
                      label: Text(s.name),
                      selected: s.id == _sectionId,
                      onSelected: (_) => setState(() => _sectionId = s.id),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'Tags',
                hintText: 'passport, travel, 2027',
                helperText: 'Separate with commas',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.event_outlined),
                    label: Text(_expiry == null
                        ? 'Add expiry date'
                        : 'Expires ${DateFormat('d MMM yyyy').format(_expiry!)}'),
                  ),
                ),
                if (_expiry != null)
                  IconButton(
                    tooltip: 'Remove expiry date',
                    icon: Icon(Icons.close, color: p.textMuted),
                    onPressed: () => setState(() => _expiry = null),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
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
