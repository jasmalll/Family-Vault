import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'file_crypto.dart';

/// Phase 6.1.4 - in-memory hygiene for decrypted data.
///
/// Dart cannot guarantee that no other copy of a buffer exists (the GC may have
/// moved it, the engine may have copied it for decoding). What this does is shrink
/// the window: the buffers we OWN are overwritten with zeros as soon as they are not
/// needed, and the decoded-image cache is dropped on lock / sign-out.
class SensitiveMemory {
  const SensitiveMemory._();

  // Identity set: two different buffers with equal content are tracked separately.
  static final Set<Uint8List> _tracked = HashSet<Uint8List>.identity();

  /// Test hook: replaces PaintingBinding's global image cache.
  @visibleForTesting
  static ImageCache? debugImageCache;

  static int get trackedCount => _tracked.length;

  /// Registers a decrypted buffer so it is zeroed on lock / sign-out even if its
  /// owner has not been disposed yet. Returns [bytes] for chaining.
  static Uint8List track(Uint8List bytes) {
    _tracked.add(bytes);
    return bytes;
  }

  /// Evicts [bytes] from the image cache, overwrites it with zeros and
  /// forgets it. Safe to call with null or more than once.
  static void discard(Uint8List? bytes) {
    if (bytes == null) return;
    _evict(bytes);
    FileCrypto.zeroize(bytes);
    _tracked.remove(bytes);
  }

  /// Zeroes every tracked buffer. Returns how many were wiped.
  static int releaseAll() {
    final all = List<Uint8List>.of(_tracked);
    _tracked.clear();
    for (final b in all) {
      _evict(b);
      FileCrypto.zeroize(b);
    }
    return all.length;
  }

  /// Drops decoded (decrypted) photos/thumbnails held by Flutter's image cache,
  /// including images still alive in the tree.
  static void clearImageCache() {
    try {
      final cache = debugImageCache ?? PaintingBinding.instance.imageCache;
      cache.clear();
      cache.clearLiveImages();
    } catch (_) {
      // No binding (pure unit test) - nothing to clear.
    }
  }

  /// Everything that must not survive a lock or sign-out.
  static void wipeOnLock() {
    releaseAll();
    clearImageCache();
  }

  static void _evict(Uint8List bytes) {
    try {
      final cache = debugImageCache ?? PaintingBinding.instance.imageCache;
      cache.evict(MemoryImage(bytes));
    } catch (_) {}
  }
}
