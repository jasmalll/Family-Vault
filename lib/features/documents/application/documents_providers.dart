import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/security/sensitive_memory.dart';
import '../../auth/application/auth_controller.dart';
import 'document_service.dart';

// Like every data provider: nothing is read or decrypted unless the vault is
// unlocked. All of these are dropped (and their bytes released) on lock.

final sectionDocumentsProvider =
    StreamProvider.family<List<Document>, String>((ref, sectionId) async* {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return;
  final db = await ref.watch(databaseProvider.future);
  yield* db.watchSectionDocuments(sectionId);
});

final documentProvider =
    StreamProvider.family<Document?, String>((ref, id) async* {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return;
  final db = await ref.watch(databaseProvider.future);
  yield* db.watchDocument(id);
});

typedef ThumbKey = ({String id, String thumbPath, String wrappedKey});

/// Runs [load] and ties the decrypted buffer to [ref]'s lifetime: the bytes are
/// zeroed (and evicted from the image cache) when the provider is disposed, when
/// the vault locks, or - if the provider was already gone - right after loading.
Future<Uint8List?> _loadTracked(Ref ref, Future<Uint8List?> Function() load) async {
  var disposed = false;
  Uint8List? held;
  ref.onDispose(() {
    disposed = true;
    SensitiveMemory.discard(held);
    held = null;
  });
  final bytes = await load();
  if (bytes == null) return null;
  if (disposed) {
    SensitiveMemory.discard(bytes);
    throw StateError('The vault is locked.');
  }
  held = SensitiveMemory.track(bytes);
  return bytes;
}

final thumbnailProvider =
    FutureProvider.autoDispose.family<Uint8List?, ThumbKey>((ref, k) async {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return null;
  try {
    return await _loadTracked(
      ref,
      () => ref.read(documentServiceProvider).decryptThumbnail(
            id: k.id,
            thumbPath: k.thumbPath,
            wrappedKey: k.wrappedKey,
          ),
    );
  } catch (_) {
    return null; // a broken thumbnail must never break the list
  }
});

typedef DocBytesKey = ({String id, String encPath, String wrappedKey});

/// Decrypted document, in memory only. autoDispose: released on leaving the
/// viewer or locking.
final documentBytesProvider =
    FutureProvider.autoDispose.family<Uint8List, DocBytesKey>((ref, k) async {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) {
    throw StateError('The vault is locked.');
  }
  final bytes = await _loadTracked(
    ref,
    () => ref.read(documentServiceProvider).decryptDocument(
          id: k.id,
          encPath: k.encPath,
          wrappedKey: k.wrappedKey,
        ),
  );
  return bytes!; // decryptDocument never returns null
});
