import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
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

final thumbnailProvider =
    FutureProvider.autoDispose.family<Uint8List?, ThumbKey>((ref, k) async {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return null;
  try {
    return await ref.read(documentServiceProvider).decryptThumbnail(
          id: k.id,
          thumbPath: k.thumbPath,
          wrappedKey: k.wrappedKey,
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
  return ref.read(documentServiceProvider).decryptDocument(
        id: k.id,
        encPath: k.encPath,
        wrappedKey: k.wrappedKey,
      );
});
