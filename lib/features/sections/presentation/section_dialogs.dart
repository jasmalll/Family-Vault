import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/section_types.dart';
import '../../../shared/section_icons.dart';
import '../../home/application/home_providers.dart';
import '../../home/sections_provider.dart';

typedef SectionDraft = ({String name, String icon});

/// Name + icon editor used for both "add" and "edit".
class SectionEditorDialog extends StatefulWidget {
  const SectionEditorDialog({
    super.key,
    required this.title,
    required this.confirmLabel,
    required this.takenNames,
    this.initialName = '',
    this.initialIcon = 'folder',
  });

  final String title;
  final String confirmLabel;
  final Set<String> takenNames; // lower-case names already in use
  final String initialName;
  final String initialIcon;

  @override
  State<SectionEditorDialog> createState() => _SectionEditorDialogState();
}

class _SectionEditorDialogState extends State<SectionEditorDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName);
  late String _icon = kSectionIcons.containsKey(widget.initialIcon)
      ? widget.initialIcon
      : 'folder';
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    if (widget.takenNames.contains(name.toLowerCase())) {
      setState(() => _error = 'A section with this name already exists.');
      return;
    }
    Navigator.of(context).pop<SectionDraft>((name: name, icon: _icon));
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              controller: _name,
              autofocus: true,
              maxLength: 30,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Section name',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 8),
            Text('Icon', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final e in kSectionIcons.entries)
                  Semantics(
                    button: true,
                    selected: e.key == _icon,
                    label: e.key,
                    child: InkResponse(
                      onTap: () => setState(() => _icon = e.key),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: e.key == _icon ? p.accentSoft : p.card,
                          border: Border.all(
                            color: e.key == _icon ? p.primary : p.fieldBorder,
                            width: e.key == _icon ? 2 : 1,
                          ),
                        ),
                        child: Icon(e.value,
                            size: 22,
                            color: e.key == _icon ? p.primary : p.textMuted),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

Set<String> _takenNames(WidgetRef ref, {String? exceptId}) {
  final list = ref.read(sectionsProvider).value ?? const <Section>[];
  return {
    for (final s in list)
      if (s.id != exceptId) s.name.toLowerCase(),
  };
}

Future<void> showAddSectionDialog(BuildContext context, WidgetRef ref) async {
  final draft = await showDialog<SectionDraft>(
    context: context,
    builder: (_) => SectionEditorDialog(
      title: 'New section',
      confirmLabel: 'Add',
      takenNames: _takenNames(ref),
    ),
  );
  if (draft == null) return;
  await ref.read(sectionActionsProvider).add(draft.name, draft.icon);
}

Future<void> showEditSectionDialog(
  BuildContext context,
  WidgetRef ref,
  Section section,
) async {
  if (section.type != SectionType.custom) return; // seeded: protected
  final draft = await showDialog<SectionDraft>(
    context: context,
    builder: (_) => SectionEditorDialog(
      title: 'Edit section',
      confirmLabel: 'Save',
      takenNames: _takenNames(ref, exceptId: section.id),
      initialName: section.name,
      initialIcon: section.icon,
    ),
  );
  if (draft == null) return;
  await ref
      .read(sectionActionsProvider)
      .edit(section.id, draft.name, draft.icon);
}

/// Returns true if the section was deleted.
Future<bool> confirmDeleteSection(
  BuildContext context,
  WidgetRef ref,
  Section section,
) async {
  if (section.type != SectionType.custom) return false; // seeded: protected
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Delete "${section.name}"?'),
      content: const Text(
          'The section will be removed. A section that still contains '
          'documents cannot be deleted.'),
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
  if (ok != true) return false;
  final result = await ref.read(sectionActionsProvider).delete(section.id);
  if (!context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  switch (result) {
    case SectionDeleteResult.deleted:
      messenger.showSnackBar(const SnackBar(content: Text('Section deleted')));
      return true;
    case SectionDeleteResult.notEmpty:
      messenger.showSnackBar(const SnackBar(
          content: Text('Remove this section\'s documents first.')));
      return false;
    case SectionDeleteResult.notAllowed:
      messenger.showSnackBar(
          const SnackBar(content: Text('This section cannot be deleted.')));
      return false;
  }
}
