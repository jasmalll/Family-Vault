import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Removes plaintext copies left behind by pickers, the camera and the PDF
/// renderer. Everything here lives in the app cache directory, which Android
/// treats as disposable.
class TempCleaner {
  /// Deletes [path] ONLY if it is inside the cache directory, so a picker that
  /// hands back the user's original file can never cause us to delete it.
  static Future<void> deleteIfTemp(String? path) async {
    if (path == null) return;
    try {
      final tmp = (await getTemporaryDirectory()).path;
      if (!p.isWithin(tmp, path)) return;
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Deletes every cache entry created or modified since [since].
  static Future<void> sweepSince(DateTime since) async {
    try {
      final tmp = await getTemporaryDirectory();
      await for (final e in tmp.list()) {
        try {
          final stat = await e.stat();
          if (stat.modified.isAfter(since) || stat.changed.isAfter(since)) {
            await e.delete(recursive: true);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Cold-start cleanup: empties the cache directory (e.g. after a crash or
  /// the OS killing the app mid-import).
  static Future<void> sweepAll() async {
    try {
      final tmp = await getTemporaryDirectory();
      await for (final e in tmp.list()) {
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
