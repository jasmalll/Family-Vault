import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Phase 6.1.5 - centralized, best-effort secure deletion of temporary files.
///
/// Scope is strictly the app CACHE directory (what `getTemporaryDirectory()`
/// returns on Android). It never touches the encrypted database, the encrypted
/// document store or any backup the user chose to save elsewhere, and it refuses
/// to delete anything that is, or contains, a protected directory.
///
/// "Secure" is best effort: small and moderate files are overwritten with zeros
/// before they are unlinked. Flash storage with wear levelling and journaling
/// file systems cannot guarantee that the old blocks are gone, so this only
/// shortens the window; the real protection is that plaintext is rarely on disk
/// at all (documents are decrypted in memory only).
class TempFileCleaner {
  TempFileCleaner._();

  /// Files up to this size are zero-overwritten before deletion. Larger files
  /// are simply deleted (overwriting hundreds of MB would stall the UI).
  static const int maxOverwriteBytes = 16 * 1024 * 1024;

  static const int _chunk = 64 * 1024;

  /// Test hook: where temporary files live.
  static Future<Directory> Function() tempDirProvider = getTemporaryDirectory;

  /// Test hook: directories that must survive every sweep (vault database,
  /// encrypted document store, ...). Only the application-support and documents
  /// directories are protected by default; the cache directory is separate on
  /// Android, so this is defense in depth against a misconfigured provider.
  static Future<List<Directory>> Function() protectedDirsProvider =
      _defaultProtectedDirs;

  static Future<List<Directory>> _defaultProtectedDirs() async {
    final dirs = <Directory>[];
    try {
      dirs.add(await getApplicationSupportDirectory());
    } catch (_) {}
    try {
      dirs.add(await getApplicationDocumentsDirectory());
    } catch (_) {}
    return dirs;
  }

  /// Restores the production providers (tests only).
  static void resetForTesting() {
    tempDirProvider = getTemporaryDirectory;
    protectedDirsProvider = _defaultProtectedDirs;
  }

  // ------------------------------------------------------------ file level

  /// Overwrites [file] with zeros (when small enough) and deletes it. Never
  /// throws; a missing file is fine. Returns true if the file is gone afterwards.
  static Future<bool> secureDelete(File file) async {
    try {
      if (!await file.exists()) return true;
      // Never follow a link: remove the link itself, not its target.
      if (await FileSystemEntity.isLink(file.path)) {
        await Link(file.path).delete();
        return true;
      }
      await zeroOverwrite(file);
    } catch (_) {
      // Overwrite is best effort; fall through to the delete.
    }
    try {
      if (await file.exists()) await file.delete();
      return !await file.exists();
    } catch (_) {
      return false;
    }
  }

  /// Overwrites the contents of [file] with zeros in place (same length).
  /// Skips empty and oversized files. May throw; [secureDelete] handles that.
  @visibleForTesting
  static Future<void> zeroOverwrite(File file) async {
    final length = await file.length();
    if (length <= 0 || length > maxOverwriteBytes) return;
    final raf = await file.open(mode: FileMode.writeOnly);
    try {
      final zeros = Uint8List(length < _chunk ? length : _chunk);
      var remaining = length;
      while (remaining > 0) {
        final n = remaining < zeros.length ? remaining : zeros.length;
        await raf.writeFrom(zeros, 0, n);
        remaining -= n;
      }
      await raf.flush();
    } finally {
      await raf.close();
    }
  }

  /// Deletes [path] ONLY when it lies inside the temp directory, so a picker
  /// that hands back the user's original file can never cause its deletion.
  static Future<void> deleteIfTemp(String? path) async {
    if (path == null) return;
    try {
      final tmp = await tempDirProvider();
      if (!p.isWithin(tmp.path, path)) return;
      if (await _isProtected(path)) return;
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        await secureDelete(File(path));
      } else if (type == FileSystemEntityType.directory) {
        await _deleteTree(Directory(path));
      } else if (type == FileSystemEntityType.link) {
        await Link(path).delete();
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------- directory level

  /// Removes every entry of the temp directory modified or created at or after
  /// [since]. Returns how many top-level entries were removed.
  static Future<int> sweepSince(DateTime since) =>
      _sweep((stat) => !stat.modified.isBefore(since) ||
          !stat.changed.isBefore(since));

  /// Empties the temp directory (cold start, vault lock, logout).
  /// Returns how many top-level entries were removed.
  static Future<int> sweepAll() => _sweep((_) => true);

  static Future<int> _sweep(bool Function(FileStat stat) matches) async {
    var removed = 0;
    try {
      final tmp = await tempDirProvider();
      if (!await tmp.exists()) return 0;
      final protected = await _protectedPaths();
      // Misconfiguration guard: never sweep a directory that IS, or sits
      // inside, a protected one.
      for (final prot in protected) {
        if (p.equals(tmp.path, prot) || p.isWithin(prot, tmp.path)) return 0;
      }
      await for (final e in tmp.list(followLinks: false)) {
        try {
          // Skip anything that is, or contains, a protected directory.
          if (protected.any((prot) =>
              p.equals(e.path, prot) || p.isWithin(e.path, prot))) {
            continue;
          }
          final stat = await e.stat();
          if (!matches(stat)) continue;
          if (e is Directory) {
            await _deleteTree(e);
          } else if (e is File) {
            await secureDelete(e);
          } else {
            await e.delete();
          }
          removed++;
        } catch (_) {}
      }
    } catch (_) {}
    return removed;
  }

  static Future<void> _deleteTree(Directory dir) async {
    try {
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) {
          await secureDelete(e);
        }
      }
    } catch (_) {}
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  static Future<List<String>> _protectedPaths() async {
    try {
      final dirs = await protectedDirsProvider();
      return [for (final d in dirs) p.normalize(d.absolute.path)];
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> _isProtected(String path) async {
    final protected = await _protectedPaths();
    final target = p.normalize(File(path).absolute.path);
    return protected.any((prot) => p.equals(target, prot) || p.isWithin(prot, target));
  }
}
