import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/security/file_crypto.dart';
import '../../auth/application/auth_controller.dart';
import '../data/document_picker.dart';
import '../domain/doc_utils.dart';

/// An encrypted file that exists on disk but has no database row yet.
/// The plaintext copy is already gone by the time you hold one of these.
class StagedDocument {
  const StagedDocument({
    required this.id,
    required this.encPath,
    required this.thumbPath,
    required this.wrappedKey,
    required this.nonce,
    required this.mime,
    required this.sizeBytes,
    required this.suggestedTitle,
  });

  final String id;
  final String encPath; // relative to app support dir
  final String? thumbPath; // relative
  final String wrappedKey;
  final String nonce;
  final String mime;
  final int sizeBytes;
  final String suggestedTitle;
}

class DocumentDraft {
  const DocumentDraft({
    required this.title,
    required this.category,
    required this.tags,
    required this.expiry,
    required this.sectionId,
  });

  final String title;
  final String category; // DocCategory.key
  final String tags; // normalized, comma separated
  final DateTime? expiry;
  final String sectionId;
}

class DocumentService {
  DocumentService(this._ref);
  final Ref _ref;

  static const _folder = 'vault_files';

  void _requireUnlocked() {
    if (_ref.read(authControllerProvider) != AuthStage.unlocked) {
      throw const ImportException('The vault is locked.');
    }
  }

  Future<SecretKey> _master() => _ref.read(keyManagerProvider).masterKey();
  Future<AppDatabase> _db() => _ref.read(databaseProvider.future);

  Future<File> _file(String relPath) async {
    final base = await getApplicationSupportDirectory();
    return File(p.join(base.path, relPath));
  }

  Future<void> _ensureFolder() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, _folder));
    if (!await dir.exists()) await dir.create(recursive: true);
  }

  // ---------------------------------------------------------------- import

  /// Encrypts [src] (and an encrypted thumbnail for images) and removes the
  /// plaintext copy. Nothing is written to the database yet.
  Future<StagedDocument> stage(PickedSource src) async {
    try {
      _requireUnlocked();
      final id = const Uuid().v4();
      final master = await _master();
      await _ensureFolder();

      final fileKey = SecretKey(FileCrypto.randomBytes(32));
      final encRel = p.join(_folder, '$id.enc');
      final encFile = await _file(encRel);
      String? thumbRel;
      File? thumbFile;

      try {
        final isImage = src.mime.startsWith('image/');
        final EncryptResult result;
        if (isImage) {
          final bytes = await src.readAll();
          Uint8List? thumb;
          try {
            result = await FileCrypto.encryptBytes(
                data: bytes, dest: encFile, key: fileKey);
            thumb = await _makeThumbnail(bytes);
            if (thumb != null) {
              thumbRel = p.join(_folder, '$id.thumb.enc');
              thumbFile = await _file(thumbRel);
              await FileCrypto.encryptBytes(
                  data: thumb, dest: thumbFile, key: fileKey);
            }
          } finally {
            // Phase 6.1.4: the plaintext image buffers are not needed any more.
            FileCrypto.zeroize(bytes);
            if (thumb != null) FileCrypto.zeroize(thumb);
          }
        } else {
          result = await FileCrypto.encryptStream(
              source: src.openRead(), dest: encFile, key: fileKey);
        }

        final wrapped =
            await KeyWrap.wrap(master, await fileKey.extractBytes(), id);
        return StagedDocument(
          id: id,
          encPath: encRel,
          thumbPath: thumbRel,
          wrappedKey: wrapped,
          nonce: base64Encode(result.noncePrefix),
          mime: src.mime,
          sizeBytes: result.plainLength,
          suggestedTitle: titleFromFileName(src.name),
        );
      } catch (_) {
        await _deleteQuietly(encFile);
        if (thumbFile != null) await _deleteQuietly(thumbFile);
        rethrow;
      }
    } finally {
      await src.cleanup(); // plaintext temp copy: always removed
    }
  }

  Future<void> discard(StagedDocument s) async {
    await _deleteQuietly(await _file(s.encPath));
    if (s.thumbPath != null) await _deleteQuietly(await _file(s.thumbPath!));
  }

  Future<void> commit(StagedDocument s, DocumentDraft d) async {
    _requireUnlocked();
    final db = await _db();
    await db.insertDocument(DocumentsCompanion.insert(
      id: s.id,
      sectionId: d.sectionId,
      category: d.category,
      title: d.title,
      tags: Value(d.tags),
      mime: s.mime,
      sizeBytes: s.sizeBytes,
      encPath: s.encPath,
      wrappedKey: s.wrappedKey,
      nonce: s.nonce,
      thumbEncPath: Value(s.thumbPath),
      expiryDate: Value(d.expiry),
    ));
  }

  // ------------------------------------------------------------ edit/delete

  Future<void> updateMeta(String id, DocumentDraft d) async {
    _requireUnlocked();
    final db = await _db();
    await db.updateDocumentMeta(
      id,
      title: d.title,
      category: d.category,
      tags: d.tags,
      expiry: d.expiry,
      sectionId: d.sectionId,
    );
  }

  /// Permanently removes the row, the encrypted file and its thumbnail.
  /// The wrapped key goes with the row, so the data is unrecoverable.
  Future<void> delete(Document doc) async {
    _requireUnlocked();
    final db = await _db();
    final row = await db.deleteDocumentRow(doc.id);
    final target = row ?? doc;
    await _deleteQuietly(await _file(target.encPath));
    if (target.thumbEncPath != null) {
      await _deleteQuietly(await _file(target.thumbEncPath!));
    }
  }

  Future<String?> receiptTitle(String id) async {
    final db = await _db();
    return (await db.getDocument(id))?.title;
  }

  // ---------------------------------------------------------------- decrypt

  /// Whole document, decrypted in memory only.
  Future<Uint8List> decryptDocument({
    required String id,
    required String encPath,
    required String wrappedKey,
  }) async {
    _requireUnlocked();
    final key = await KeyWrap.unwrap(await _master(), wrappedKey, id);
    return FileCrypto.decryptToBytes(src: await _file(encPath), key: key);
  }

  Future<Uint8List?> decryptThumbnail({
    required String id,
    required String thumbPath,
    required String wrappedKey,
  }) async {
    _requireUnlocked();
    final file = await _file(thumbPath);
    if (!await file.exists()) return null;
    final key = await KeyWrap.unwrap(await _master(), wrappedKey, id);
    return FileCrypto.decryptToBytes(src: file, key: key);
  }

  // ----------------------------------------------------------------- upkeep

  /// Removes encrypted files that no database row references (left behind by
  /// a crash mid-import). Files younger than 10 minutes are never touched.
  Future<void> sweepOrphans() async {
    try {
      _requireUnlocked();
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, _folder));
      if (!await dir.exists()) return;
      final db = await _db();
      final referenced = {
        for (final path in await db.referencedFilePaths()) p.basename(path),
      };
      final cutoff = DateTime.now().subtract(const Duration(minutes: 10));
      await for (final e in dir.list()) {
        if (e is! File) continue;
        if (referenced.contains(p.basename(e.path))) continue;
        if ((await e.lastModified()).isAfter(cutoff)) continue;
        await _deleteQuietly(e);
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------- helpers

  Future<void> _deleteQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Small PNG preview (max ~360 px wide), or null if the image can't decode.
  Future<Uint8List?> _makeThumbnail(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 360);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }
}

final documentServiceProvider =
    Provider<DocumentService>((ref) => DocumentService(ref));
