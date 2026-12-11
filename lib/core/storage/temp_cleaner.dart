import 'temp_file_cleaner.dart';

/// Removes plaintext copies left behind by pickers, the camera and the PDF
/// renderer. Everything here lives in the app cache directory, which Android
/// treats as disposable.
///
/// Phase 6.1.5: this keeps its original API (used across the app) and now
/// delegates to [TempFileCleaner], which zero-overwrites small files before
/// unlinking them and refuses to touch protected vault directories.
class TempCleaner {
  /// Deletes [path] ONLY if it is inside the cache directory, so a picker that
  /// hands back the user's original file can never cause us to delete it.
  static Future<void> deleteIfTemp(String? path) =>
      TempFileCleaner.deleteIfTemp(path);

  /// Deletes every cache entry created or modified since [since].
  static Future<void> sweepSince(DateTime since) async {
    await TempFileCleaner.sweepSince(since);
  }

  /// Cold-start / lock / logout cleanup: empties the cache directory (e.g.
  /// after a crash or the OS killing the app mid-import).
  static Future<void> sweepAll() async {
    await TempFileCleaner.sweepAll();
  }
}
