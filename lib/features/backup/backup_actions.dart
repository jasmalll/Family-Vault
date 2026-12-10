import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/security/auto_lock.dart';
import '../../core/storage/prefs_store.dart';
import '../../core/storage/temp_cleaner.dart';
import '../documents/presentation/document_actions.dart' show runWithProgress;
import 'backup_codec.dart';
import 'backup_dialogs.dart';
import 'backup_service.dart';

/// Largest backup the system "save" dialog can take (it needs the bytes in
/// memory). Bigger vaults would need a streaming share, see the notes.
const _maxSaveBytes = 250 * 1024 * 1024;

void _snack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Passphrase -> encrypt -> system "save file" dialog -> delete the temp file.
Future<void> runBackupFlow(BuildContext context, WidgetRef ref) async {
  final passphrase = await showCreatePassphraseDialog(context);
  if (passphrase == null || !context.mounted) return;

  final service = ref.read(backupServiceProvider);
  final prefs = ref.read(prefsStoreProvider);
  final started = DateTime.now().subtract(const Duration(seconds: 2));
  BackupArtifact? artifact;
  var saved = false;

  try {
    // Long operation + external save dialog: keep auto-lock paused, always
    // restored in `finally` inside withAutoLockSuspended.
    await withAutoLockSuspended(ref, () async {
      artifact = await runWithProgress(
        context,
        'Encrypting backup…',
        () => service.createBackup(passphrase),
      );
      final a = artifact!;
      if (a.bytes > _maxSaveBytes) {
        throw const BackupException(
            'This backup is larger than 250 MB and cannot be saved with the '
            'system save dialog.');
      }
      final name =
          'FamilyVault_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.fvault';
      final bytes = await a.file.readAsBytes();
      final result = await FilePicker.saveFile(
        dialogTitle: 'Save encrypted backup',
        fileName: name,
        bytes: bytes,
      );
      saved = result != null;
    });
    if (saved) {
      await prefs.writeLastBackup(DateTime.now());
      ref.invalidate(lastBackupProvider);
      final a = artifact!;
      _snack(
        context,
        a.skipped == 0
            ? 'Backup saved (${a.documents} documents).'
            : 'Backup saved. ${a.skipped} document(s) were skipped because '
                'their files could not be read.',
      );
    }
  } on BackupException catch (e) {
    _snack(context, e.message);
  } catch (_) {
    _snack(context, 'The backup could not be created.');
  } finally {
    // No backup temp file may outlive this call, success or failure.
    try {
      final f = artifact?.file;
      if (f != null && await f.exists()) await f.delete();
    } catch (_) {}
    await TempCleaner.sweepSince(started);
  }
}

/// Pick file -> passphrase -> verify + restore. Returns true on success.
/// [confirmReplace] asks "replace all data?" first (not needed on a fresh
/// install, where there is nothing to replace).
Future<bool> runRestoreFlow(
  BuildContext context,
  WidgetRef ref, {
  required bool confirmReplace,
}) async {
  if (confirmReplace) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore from backup?'),
        content: const Text(
            'Restoring REPLACES everything currently in this vault '
            '(documents, bills and sections) with the contents of the backup. '
            'Your login, PIN and theme are not changed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Choose file'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
  }

  final started = DateTime.now().subtract(const Duration(seconds: 2));
  final service = ref.read(backupServiceProvider);
  String? pickedPath;

  try {
    final picked = await withAutoLockSuspended(
      ref,
      () => FilePicker.pickFile(), // any type: ".fvault" has no registered MIME type
    );
    if (picked == null) return false;
    pickedPath = picked.path;
    if (pickedPath == null) {
      _snack(context, 'Could not access that file.');
      return false;
    }
    final file = File(pickedPath);
    if (!await BackupCodec.looksLikeBackup(file)) {
      _snack(context, 'That is not a Family Vault backup file.');
      return false;
    }
    if (!context.mounted) return false;

    final passphrase = await showEnterPassphraseDialog(context);
    if (passphrase == null || !context.mounted) return false;

    final summary = await withAutoLockSuspended(
      ref,
      () => runWithProgress(
        context,
        'Verifying and restoring…',
        () => service.restore(file, passphrase),
      ),
    );
    _snack(
      context,
      'Restored ${summary.documents} documents and ${summary.bills} bills.',
    );
    return true;
  } on BackupException catch (e) {
    _snack(context, e.message);
    return false;
  } catch (_) {
    _snack(context, 'The backup could not be restored.');
    return false;
  } finally {
    await TempCleaner.deleteIfTemp(pickedPath);
    await TempCleaner.sweepSince(started);
  }
}
