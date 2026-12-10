import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Small non-secret preferences, kept in the already-installed secure storage.
class PrefsStore {
  PrefsStore([FlutterSecureStorage? s]) : _s = s ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;

  static const _lastBackup = 'pref.last_backup';

  Future<DateTime?> readLastBackup() async {
    try {
      final v = await _s.read(key: _lastBackup);
      return v == null ? null : DateTime.tryParse(v);
    } catch (_) {
      return null;
    }
  }

  Future<void> writeLastBackup(DateTime when) async {
    try {
      await _s.write(key: _lastBackup, value: when.toIso8601String());
    } catch (_) {}
  }
}

final prefsStoreProvider = Provider<PrefsStore>((_) => PrefsStore());

final lastBackupProvider = FutureProvider.autoDispose<DateTime?>(
    (ref) => ref.read(prefsStoreProvider).readLastBackup());
