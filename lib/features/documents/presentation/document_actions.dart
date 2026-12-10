import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/section_types.dart';
import '../../../core/security/auto_lock.dart';
import '../../../core/storage/temp_cleaner.dart';
import '../../../shared/models/doc_category.dart';
import '../../home/sections_provider.dart';
import '../application/document_service.dart';
import '../data/document_picker.dart';
import 'document_form_sheet.dart';

void _snack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

List<Section> _documentSections(WidgetRef ref) {
  final all = ref.read(sectionsProvider).value ?? const <Section>[];
  return all.where((s) => s.type != SectionType.bills).toList();
}

/// Shows a modal progress dialog while [task] runs. If the vault locks (which
/// closes dialogs), the cleanup is skipped safely instead of popping a page.
Future<T> runWithProgress<T>(
  BuildContext context,
  String label,
  Future<T> Function() task,
) async {
  final ready = Completer<BuildContext>();
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      if (!ready.isCompleted) ready.complete(ctx);
      return PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 20),
              Expanded(child: Text(label)),
            ],
          ),
        ),
      );
    },
  ));
  try {
    return await task();
  } finally {
    final dialogContext = await ready.future
        .timeout(const Duration(seconds: 2), onTimeout: () => context);
    if (dialogContext != context && dialogContext.mounted) {
      Navigator.of(dialogContext).pop();
    }
  }
}

Future<ImportSource?> _chooseSource(BuildContext context) {
  return showModalBottomSheet<ImportSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.of(ctx).pop(ImportSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.of(ctx).pop(ImportSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('Pick a PDF'),
            onTap: () => Navigator.of(ctx).pop(ImportSource.pdf),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// Choose source -> pick (auto-lock paused only meanwhile) -> encrypt.
/// The plaintext temp copy is already deleted when this returns. Returns null
/// if the user cancelled or something failed (a message was shown).
Future<StagedDocument?> pickAndStageDocument(
  BuildContext context,
  WidgetRef ref,
) async {
  final source = await _chooseSource(context);
  if (source == null || !context.mounted) return null;

  final started = DateTime.now().subtract(const Duration(seconds: 2));
  final service = ref.read(documentServiceProvider);

  PickedSource? picked;
  try {
    picked = await withAutoLockSuspended(
        ref, () => ref.read(documentPickerProvider).pick(source));
  } on ImportException catch (e) {
    _snack(context, e.message);
    await TempCleaner.sweepSince(started);
    return null;
  } catch (_) {
    _snack(context, 'Could not open the picker.');
    await TempCleaner.sweepSince(started);
    return null;
  }
  if (picked == null) {
    await TempCleaner.sweepSince(started);
    return null;
  }
  if (!context.mounted) {
    await picked.cleanup();
    await TempCleaner.sweepSince(started);
    return null;
  }

  final StagedDocument staged;
  try {
    final src = picked;
    staged = await runWithProgress(
        context, 'Encrypting…', () => service.stage(src));
  } catch (e) {
    _snack(context,
        e is ImportException ? e.message : 'Could not encrypt that file.');
    await TempCleaner.sweepSince(started);
    return null;
  }
  await TempCleaner.sweepSince(started);
  return staged;
}

/// Pick -> encrypt (plaintext copy deleted) -> ask for details -> save.
Future<void> startAddDocument(
  BuildContext context,
  WidgetRef ref, {
  required String sectionId,
  DocCategory? presetCategory,
}) async {
  final service = ref.read(documentServiceProvider);
  final staged = await pickAndStageDocument(context, ref);
  if (staged == null) return;
  if (!context.mounted) {
    await service.discard(staged);
    return;
  }

  final draft = await showModalBottomSheet<DocumentDraft>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => DocumentFormSheet(
      heading: 'Document details',
      confirmLabel: 'Save',
      initialTitle: staged.suggestedTitle,
      initialCategory: presetCategory ?? DocCategory.idProofs,
      initialTags: '',
      initialExpiry: null,
      initialSectionId: sectionId,
      sections: _documentSections(ref),
      allowMove: true,
    ),
  );

  if (draft == null) {
    await service.discard(staged); // cancelled (or the vault locked)
    return;
  }
  try {
    await service.commit(staged, draft);
    _snack(context, 'Document saved and encrypted');
  } catch (e) {
    await service.discard(staged);
    _snack(context, e is ImportException ? e.message : 'Could not save the document.');
  }
}

Future<void> editDocument(
  BuildContext context,
  WidgetRef ref,
  Document doc,
) async {
  final draft = await showModalBottomSheet<DocumentDraft>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => DocumentFormSheet(
      heading: 'Edit details',
      confirmLabel: 'Save changes',
      initialTitle: doc.title,
      initialCategory: DocCategory.fromKey(doc.category),
      initialTags: doc.tags,
      initialExpiry: doc.expiryDate,
      initialSectionId: doc.sectionId,
      sections: _documentSections(ref),
      allowMove: true,
    ),
  );
  if (draft == null) return;
  try {
    await ref.read(documentServiceProvider).updateMeta(doc.id, draft);
    _snack(context, 'Details updated');
  } catch (_) {
    _snack(context, 'Could not update the document.');
  }
}

/// Returns true if the document was deleted.
Future<bool> confirmDeleteDocument(
  BuildContext context,
  WidgetRef ref,
  Document doc,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Delete "${doc.title}"?'),
      content: const Text(
          'The encrypted file and its thumbnail are permanently deleted. '
          'This cannot be undone.'),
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
  try {
    await ref.read(documentServiceProvider).delete(doc);
    _snack(context, 'Document deleted');
    return true;
  } catch (_) {
    _snack(context, 'Could not delete the document.');
    return false;
  }
}
