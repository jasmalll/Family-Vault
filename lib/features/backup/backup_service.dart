import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/security/file_crypto.dart';
import '../auth/application/auth_controller.dart';
import 'backup_codec.dart';

class BackupArtifact {
  const BackupArtifact({
    required this.file,
    required this.documents,
    required this.bills,
    required this.skipped,
    required this.bytes,
  });

  final File file; // encrypted; the caller MUST delete it
  final int documents;
  final int bills;
  final int skipped; // documents left out because their file was unreadable
  final int bytes;
}

class RestoreSummary {
  const RestoreSummary({
    required this.documents,
    required this.bills,
    required this.sections,
  });
  final int documents;
  final int bills;
  final int sections;
}

/// Connects the portable [BackupCodec] to the database and the Keystore.
class BackupService {
  BackupService(this._ref);
  final Ref _ref;

  static const _folder = 'vault_files';
  static final _idRe = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  void _require({required bool allowFreshInstall}) {
    final stage = _ref.read(authControllerProvider);
    final ok = stage == AuthStage.unlocked ||
        (allowFreshInstall && stage == AuthStage.needsSetup);
    if (!ok) throw const BackupException('The vault is locked.');
  }

  // ---------------------------------------------------------------- export

  /// Builds an encrypted backup in the cache directory.
  /// Files stay encrypted with their own keys; those keys are unwrapped from
  /// this device's Keystore master key and carried INSIDE the passphrase-
  /// encrypted manifest, so another device can re-wrap them.
  Future<BackupArtifact> createBackup(
    String passphrase, {
    int iterations = BackupCodec.defaultIterations,
  }) async {
    _require(allowFreshInstall: false);
    final db = await _ref.read(databaseProvider.future);
    final master = await _ref.read(keyManagerProvider).masterKey();
    final snap = await db.exportSnapshot();
    final base = await getApplicationSupportDirectory();

    final entries = <BackupFileEntry>[];
    final docsJson = <Map<String, dynamic>>[];
    final kept = <String>{};
    var skipped = 0;

    for (final d in snap.documents) {
      final enc = File(p.join(base.path, d.encPath));
      if (!_idRe.hasMatch(d.id) || !await enc.exists()) {
        skipped++;
        continue;
      }
      final List<int> fileKey;
      try {
        fileKey = await (await KeyWrap.unwrap(master, d.wrappedKey, d.id))
            .extractBytes();
      } catch (_) {
        skipped++;
        continue;
      }
      final encName = '${d.id}.enc';
      entries.add(BackupFileEntry(encName, enc));

      String? thumbName;
      if (d.thumbEncPath != null) {
        final thumb = File(p.join(base.path, d.thumbEncPath!));
        if (await thumb.exists()) {
          thumbName = '${d.id}.thumb.enc';
          entries.add(BackupFileEntry(thumbName, thumb));
        }
      }
      kept.add(d.id);
      docsJson.add({
        'id': d.id,
        'sectionId': d.sectionId,
        'category': d.category,
        'title': d.title,
        'tags': d.tags,
        'mime': d.mime,
        'sizeBytes': d.sizeBytes,
        'encName': encName,
        'thumbName': thumbName,
        'nonce': d.nonce,
        'expiryDate': d.expiryDate?.toIso8601String(),
        'createdAt': d.createdAt.toIso8601String(),
        'fileKey': base64Encode(fileKey),
      });
    }

    final manifest = <String, dynamic>{
      'format': 1,
      'app': 'family_vault',
      'createdAt': DateTime.now().toIso8601String(),
      'sections': [
        for (final s in snap.sections)
          {
            'id': s.id,
            'name': s.name,
            'type': s.type,
            'icon': s.icon,
            'sortOrder': s.sortOrder,
          },
      ],
      'documents': docsJson,
      'bills': [
        for (final b in snap.bills)
          {
            'id': b.id,
            'title': b.title,
            'amountPaise': b.amountPaise,
            'dueDate': b.dueDate.toIso8601String(),
            'isPaid': b.isPaid,
            'paidAt': b.paidAt?.toIso8601String(),
            'recurrence': b.recurrence,
            'tags': b.tags,
            'receiptDocumentId':
                kept.contains(b.receiptDocumentId) ? b.receiptDocumentId : null,
            'createdAt': b.createdAt.toIso8601String(),
          },
      ],
    };

    final tmp = await getTemporaryDirectory();
    final out = File(p.join(
        tmp.path, 'fv_backup_${DateTime.now().millisecondsSinceEpoch}.fvault'));
    try {
      await BackupCodec.write(
        dest: out,
        passphrase: passphrase,
        manifest: manifest,
        files: entries,
        iterations: iterations,
      );
      return BackupArtifact(
        file: out,
        documents: docsJson.length,
        bills: snap.bills.length,
        skipped: skipped,
        bytes: await out.length(),
      );
    } catch (_) {
      try {
        if (await out.exists()) await out.delete();
      } catch (_) {}
      rethrow;
    }
  }

  // --------------------------------------------------------------- restore

  /// Verifies the whole backup first (wrong passphrase / tampering / truncation
  /// fail here, before anything on this device changes), then swaps the files
  /// and database in, re-keyed to THIS device's master key. Replaces all data.
  Future<RestoreSummary> restore(File src, String passphrase) async {
    _require(allowFreshInstall: true);
    final base = await getApplicationSupportDirectory();
    final staging = Directory(p.join(base.path, 'restore_staging'));
    final live = Directory(p.join(base.path, _folder));
    final old = Directory(p.join(base.path, '${_folder}_old'));

    try {
      final contents = await BackupCodec.read(
          src: src, passphrase: passphrase, stagingDir: staging);

      final parsed = _parse(contents);
      final master = await _ref.read(keyManagerProvider).masterKey();

      final docRows = <DocumentsCompanion>[];
      for (final d in parsed.documents) {
        final wrapped = await KeyWrap.wrap(
            master, base64Decode(d.fileKey), d.id); // re-key to this device
        docRows.add(DocumentsCompanion.insert(
          id: d.id,
          sectionId: d.sectionId,
          category: d.category,
          title: d.title,
          tags: Value(d.tags),
          mime: d.mime,
          sizeBytes: d.sizeBytes,
          encPath: p.join(_folder, '${d.id}.enc'),
          wrappedKey: wrapped,
          nonce: d.nonce,
          thumbEncPath: Value(
              d.thumbName == null ? null : p.join(_folder, '${d.id}.thumb.enc')),
          expiryDate: Value(d.expiry),
          createdAt: Value(d.createdAt),
        ));
      }

      final db = await _ref.read(databaseProvider.future);

      // Swap files: keep the old folder until the database commit succeeds.
      if (await old.exists()) await old.delete(recursive: true);
      final hadLive = await live.exists();
      if (hadLive) await live.rename(old.path);
      try {
        await staging.rename(live.path);
        await db.replaceAllData(
          sectionRows: parsed.sections,
          documentRows: docRows,
          billRows: parsed.bills,
        );
      } catch (_) {
        // Roll back to exactly what was here before.
        try {
          if (await live.exists()) await live.delete(recursive: true);
          if (hadLive && await old.exists()) await old.rename(live.path);
        } catch (_) {}
        rethrow;
      }
      if (await old.exists()) await old.delete(recursive: true);

      return RestoreSummary(
        documents: docRows.length,
        bills: parsed.bills.length,
        sections: parsed.sections.length,
      );
    } finally {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
    }
  }

  _Parsed _parse(BackupContents c) {
    try {
      final m = c.manifest;
      if (m['format'] != 1) {
        throw const BackupException('This backup was made by a newer version.');
      }
      final sections = <SectionsCompanion>[];
      final sectionIds = <String>{};
      for (final raw in (m['sections'] as List).cast<Map<String, dynamic>>()) {
        final id = raw['id'] as String;
        sectionIds.add(id);
        sections.add(SectionsCompanion.insert(
          id: id,
          name: raw['name'] as String,
          type: raw['type'] as String,
          icon: Value(raw['icon'] as String),
          sortOrder: Value(raw['sortOrder'] as int),
        ));
      }

      final docs = <_Doc>[];
      final docIds = <String>{};
      for (final raw in (m['documents'] as List).cast<Map<String, dynamic>>()) {
        final id = raw['id'] as String;
        final encName = raw['encName'] as String;
        final thumbName = raw['thumbName'] as String?;
        final sectionId = raw['sectionId'] as String;
        if (!_idRe.hasMatch(id) ||
            encName != '$id.enc' ||
            (thumbName != null && thumbName != '$id.thumb.enc') ||
            !c.stagedFiles.containsKey(encName) ||
            (thumbName != null && !c.stagedFiles.containsKey(thumbName)) ||
            !sectionIds.contains(sectionId) ||
            !docIds.add(id)) {
          throw const FormatException('Inconsistent backup.');
        }
        docs.add(_Doc(
          id: id,
          sectionId: sectionId,
          category: raw['category'] as String,
          title: raw['title'] as String,
          tags: raw['tags'] as String,
          mime: raw['mime'] as String,
          sizeBytes: raw['sizeBytes'] as int,
          thumbName: thumbName,
          nonce: raw['nonce'] as String,
          fileKey: raw['fileKey'] as String,
          expiry: raw['expiryDate'] == null
              ? null
              : DateTime.parse(raw['expiryDate'] as String),
          createdAt: DateTime.parse(raw['createdAt'] as String),
        ));
      }

      final bills = <BillMetaCompanion>[];
      for (final raw in (m['bills'] as List).cast<Map<String, dynamic>>()) {
        final receipt = raw['receiptDocumentId'] as String?;
        if (receipt != null && !docIds.contains(receipt)) {
          throw const FormatException('Inconsistent backup.');
        }
        bills.add(BillMetaCompanion.insert(
          id: raw['id'] as String,
          title: raw['title'] as String,
          amountPaise: raw['amountPaise'] as int,
          dueDate: DateTime.parse(raw['dueDate'] as String),
          isPaid: Value(raw['isPaid'] as bool),
          paidAt: Value(raw['paidAt'] == null
              ? null
              : DateTime.parse(raw['paidAt'] as String)),
          recurrence: Value(raw['recurrence'] as String),
          tags: Value(raw['tags'] as String),
          receiptDocumentId: Value(receipt),
          createdAt: Value(DateTime.parse(raw['createdAt'] as String)),
        ));
      }
      return _Parsed(sections, docs, bills);
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('The backup contents are invalid.');
    }
  }
}

class _Doc {
  const _Doc({
    required this.id,
    required this.sectionId,
    required this.category,
    required this.title,
    required this.tags,
    required this.mime,
    required this.sizeBytes,
    required this.thumbName,
    required this.nonce,
    required this.fileKey,
    required this.expiry,
    required this.createdAt,
  });

  final String id;
  final String sectionId;
  final String category;
  final String title;
  final String tags;
  final String mime;
  final int sizeBytes;
  final String? thumbName;
  final String nonce;
  final String fileKey;
  final DateTime? expiry;
  final DateTime createdAt;
}

class _Parsed {
  const _Parsed(this.sections, this.documents, this.bills);
  final List<SectionsCompanion> sections;
  final List<_Doc> documents;
  final List<BillMetaCompanion> bills;
}

final backupServiceProvider =
    Provider<BackupService>((ref) => BackupService(ref));
