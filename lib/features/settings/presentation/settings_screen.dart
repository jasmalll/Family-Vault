import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../app/palette.dart';
import '../../../app/theme_provider.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/storage/prefs_store.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../../auth/application/auth_controller.dart';
import '../../backup/backup_actions.dart';
import '../../documents/domain/doc_utils.dart';
import 'credential_dialogs.dart';

class StorageStats {
  const StorageStats({
    required this.documents,
    required this.bills,
    required this.diskBytes,
  });
  final int documents;
  final int bills;
  final int diskBytes; // encrypted files + thumbnails on disk
}

final storageStatsProvider =
    FutureProvider.autoDispose<StorageStats>((ref) async {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) {
    return const StorageStats(documents: 0, bills: 0, diskBytes: 0);
  }
  final db = await ref.watch(databaseProvider.future);
  final counts = await db.storageCounts();
  var bytes = 0;
  final base = await getApplicationSupportDirectory();
  final dir = Directory(p.join(base.path, 'vault_files'));
  if (await dir.exists()) {
    await for (final e in dir.list()) {
      if (e is File) bytes += await e.length();
    }
  }
  return StorageStats(
      documents: counts.documents, bills: counts.bills, diskBytes: bytes);
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _snack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    final mode = ref.watch(themeModeProvider);
    final last = ref.watch(lastBackupProvider).value;
    final stats = ref.watch(storageStatsProvider).value;

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 12),
          child: Text(text, style: t.titleMedium),
        );

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: const Text('Settings & security'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
        children: [
          heading('Appearance'),
          NeuSurface(
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                ],
                selected: {mode},
                onSelectionChanged: (s) =>
                    ref.read(themeModeProvider.notifier).setMode(s.first),
              ),
            ),
          ),
          heading('Backup & restore'),
          NeuSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.history, color: p.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        last == null
                            ? 'No backup yet'
                            : 'Last backup: ${DateFormat('d MMM yyyy, h:mm a').format(last)}',
                        style: t.bodyMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Backups are encrypted with a passphrase you choose and work '
                  'on any phone. Keep the file and the passphrase safe: '
                  'neither can be recovered if lost.',
                  style: t.bodySmall?.copyWith(color: p.textMuted),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () => runBackupFlow(context, ref),
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Create encrypted backup'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await runRestoreFlow(context, ref,
                        confirmReplace: true);
                    if (ok) ref.invalidate(storageStatsProvider);
                  },
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Restore from backup'),
                ),
              ],
            ),
          ),
          heading('Login & PIN'),
          NeuSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.key_outlined, color: p.primary),
                  title: const Text('Change login password'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final ok =
                        await showChangeCredentialDialog(context, isPin: false);
                    if (ok) _snack(context, 'Password changed');
                  },
                ),
                ListTile(
                  leading: Icon(Icons.pin_outlined, color: p.primary),
                  title: const Text('Change 6-digit PIN'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final ok =
                        await showChangeCredentialDialog(context, isPin: true);
                    if (ok) _snack(context, 'PIN changed');
                  },
                ),
              ],
            ),
          ),
          heading('Storage'),
          NeuSurface(
            child: Column(
              children: [
                _StatRow(
                    icon: Icons.description_outlined,
                    label: 'Documents',
                    value: stats == null ? '…' : '${stats.documents}'),
                const SizedBox(height: 10),
                _StatRow(
                    icon: Icons.receipt_long_outlined,
                    label: 'Bills',
                    value: stats == null ? '…' : '${stats.bills}'),
                const SizedBox(height: 10),
                _StatRow(
                    icon: Icons.lock_outline,
                    label: 'Encrypted size on disk',
                    value: stats == null ? '…' : formatBytes(stats.diskBytes)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Row(
      children: [
        Icon(icon, color: p.primary, size: 22),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
        Text(value, style: Theme.of(context).textTheme.titleMedium),
      ],
    );
  }
}
