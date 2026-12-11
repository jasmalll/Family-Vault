import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../security/key_manager.dart';
import 'search_hit.dart';
import 'section_types.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [Sections, Documents, BillMeta])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seed();
          await _setupFts();
        },
        onUpgrade: (m, from, to) async {
          // v2 (Phase 4): full-text index over document titles and tags.
          if (from < 2) await _setupFts();
          // v3 (Phase 5): bill_meta becomes a standalone bills table. It was
          // never written to before, so recreating it loses nothing.
          if (from < 3) {
            await m.deleteTable('bill_meta');
            await m.createTable(billMeta);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  Future<void> _seed() async {
    const seeds = [
      ('member_father', 'Father', 'member', 'person'),
      ('member_mother', 'Mother', 'member', 'person'),
      ('member_brother1', 'Brother 1', 'member', 'person'),
      ('member_brother2', 'Brother 2', 'member', 'person'),
      ('bills', 'Bills', 'bills', 'receipt'),
    ];
    await batch((b) {
      b.insertAll(sections, [
        for (var i = 0; i < seeds.length; i++)
          SectionsCompanion.insert(
            id: seeds[i].$1,
            name: seeds[i].$2,
            type: seeds[i].$3,
            icon: Value(seeds[i].$4),
            sortOrder: Value(i),
          ),
      ]);
    });
  }

  Stream<List<Section>> watchSections() => (select(sections)
        ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
      .watch();

  // ---------------- Phase 3: counts ----------------

  /// Document count per section id (sections without documents are absent).
  Stream<Map<String, int>> watchDocumentCounts() {
    final count = documents.id.count();
    final query = selectOnly(documents)
      ..addColumns([documents.sectionId, count])
      ..groupBy([documents.sectionId]);
    return query.watch().map((rows) => {
          for (final r in rows) r.read(documents.sectionId)!: r.read(count) ?? 0,
        });
  }

  /// Document count per category key inside one section.
  Stream<Map<String, int>> watchCategoryCounts(String sectionId) {
    final count = documents.id.count();
    final query = selectOnly(documents)
      ..addColumns([documents.category, count])
      ..where(documents.sectionId.equals(sectionId))
      ..groupBy([documents.category]);
    return query.watch().map((rows) => {
          for (final r in rows) r.read(documents.category)!: r.read(count) ?? 0,
        });
  }

  // ---------------- Phase 3: custom sections ----------------
  // Seeded sections (members, bills) can never be renamed or deleted here.

  Future<void> addCustomSection({
    required String name,
    required String icon,
  }) async {
    final all = await select(sections).get();
    final next =
        all.fold<int>(0, (m, s) => s.sortOrder > m ? s.sortOrder : m) + 1;
    await into(sections).insert(
      SectionsCompanion.insert(
        id: const Uuid().v4(),
        name: name,
        type: SectionType.custom,
        icon: Value(icon),
        sortOrder: Value(next),
      ),
    );
  }

  Future<bool> updateCustomSection(
    String id, {
    required String name,
    required String icon,
  }) async {
    final changed = await (update(sections)
          ..where((s) => s.id.equals(id) & s.type.equals(SectionType.custom)))
        .write(SectionsCompanion(name: Value(name), icon: Value(icon)));
    return changed > 0;
  }

  /// Only custom sections that contain no documents can be deleted, so no
  /// encrypted file is ever orphaned on disk.
  Future<SectionDeleteResult> deleteCustomSection(String id) async {
    final section = await (select(sections)..where((s) => s.id.equals(id)))
        .getSingleOrNull();
    if (section == null || section.type != SectionType.custom) {
      return SectionDeleteResult.notAllowed;
    }
    final count = documents.id.count();
    final docCount = await (selectOnly(documents)
          ..addColumns([count])
          ..where(documents.sectionId.equals(id)))
        .map((r) => r.read(count) ?? 0)
        .getSingle();
    if (docCount > 0) return SectionDeleteResult.notEmpty;
    await (delete(sections)..where((s) => s.id.equals(id))).go();
    return SectionDeleteResult.deleted;
  }

  // ---------------- Phase 4: documents ----------------

  Future<void> insertDocument(DocumentsCompanion entry) =>
      into(documents).insert(entry);

  Stream<List<Document>> watchSectionDocuments(String sectionId) =>
      (select(documents)
            ..where((d) => d.sectionId.equals(sectionId))
            ..orderBy([(d) => OrderingTerm.desc(d.createdAt)]))
          .watch();

  Stream<Document?> watchDocument(String id) =>
      (select(documents)..where((d) => d.id.equals(id))).watchSingleOrNull();

  Future<Document?> getDocument(String id) =>
      (select(documents)..where((d) => d.id.equals(id))).getSingleOrNull();

  Future<void> updateDocumentMeta(
    String id, {
    required String title,
    required String category,
    required String tags,
    required DateTime? expiry,
    required String sectionId,
  }) async {
    await (update(documents)..where((d) => d.id.equals(id))).write(
      DocumentsCompanion(
        title: Value(title),
        category: Value(category),
        tags: Value(tags),
        expiryDate: Value(expiry),
        sectionId: Value(sectionId),
      ),
    );
  }

  /// Deletes the row and returns it (so the caller can remove its files).
  Future<Document?> deleteDocumentRow(String id) async {
    final row = await getDocument(id);
    if (row == null) return null;
    await (delete(documents)..where((d) => d.id.equals(id))).go();
    return row;
  }

  /// Every encrypted-file path the database still references.
  Future<Set<String>> referencedFilePaths() async {
    final rows = await select(documents).get();
    return {
      for (final d in rows) ...[d.encPath, if (d.thumbEncPath != null) d.thumbEncPath!],
    };
  }

  // ---------------- Phase 5: bills ----------------

  Stream<List<Bill>> watchBills() => (select(billMeta)
        ..orderBy([(b) => OrderingTerm.asc(b.dueDate)]))
      .watch();

  Future<Bill?> getBill(String id) =>
      (select(billMeta)..where((b) => b.id.equals(id))).getSingleOrNull();

  Future<void> insertBill(BillMetaCompanion entry) =>
      into(billMeta).insert(entry);

  Future<void> updateBill(String id, BillMetaCompanion changes) async {
    await (update(billMeta)..where((b) => b.id.equals(id))).write(changes);
  }

  Future<void> setBillPaid(String id, bool paid) => updateBill(
        id,
        BillMetaCompanion(
          isPaid: Value(paid),
          paidAt: Value(paid ? DateTime.now() : null),
        ),
      );

  Future<void> deleteBillRow(String id) async {
    await (delete(billMeta)..where((b) => b.id.equals(id))).go();
  }

  /// True if an unpaid bill with the same title, due date and recurrence
  /// already exists (prevents scheduling the same next cycle twice).
  Future<bool> unpaidBillExists({
    required String title,
    required DateTime dueDate,
    required String recurrence,
  }) async {
    final rows = await (select(billMeta)
          ..where((b) =>
              b.title.equals(title) &
              b.dueDate.equals(dueDate) &
              b.recurrence.equals(recurrence) &
              b.isPaid.equals(false)))
        .get();
    return rows.isNotEmpty;
  }

  // ---------------- Phase 5: backup / restore / stats ----------------

  /// Consistent read of everything, taken inside one transaction.
  Future<({List<Section> sections, List<Document> documents, List<Bill> bills})>
      exportSnapshot() => transaction(() async {
            final s = await select(sections).get();
            final d = await select(documents).get();
            final b = await select(billMeta).get();
            return (sections: s, documents: d, bills: b);
          });

  /// Replaces ALL data atomically (used by restore). Rolls back on any error.
  Future<void> replaceAllData({
    required List<SectionsCompanion> sectionRows,
    required List<DocumentsCompanion> documentRows,
    required List<BillMetaCompanion> billRows,
  }) =>
      transaction(() async {
        await delete(billMeta).go();
        await delete(documents).go();
        await delete(sections).go();
        await batch((b) {
          b.insertAll(sections, sectionRows);
          b.insertAll(documents, documentRows);
          b.insertAll(billMeta, billRows);
        });
      });

  Future<({int documents, int plainBytes, int bills})> storageCounts() async {
    final docCount = documents.id.count();
    final total = documents.sizeBytes.sum();
    final docRow = await (selectOnly(documents)
          ..addColumns([docCount, total]))
        .getSingle();
    final billCount = billMeta.id.count();
    final billRow =
        await (selectOnly(billMeta)..addColumns([billCount])).getSingle();
    return (
      documents: docRow.read(docCount) ?? 0,
      plainBytes: docRow.read(total) ?? 0,
      bills: billRow.read(billCount) ?? 0,
    );
  }

  // ---------------- Phase 4: full-text search (FTS5) ----------------
  // Kept in sync by triggers. If FTS5 is not compiled into the SQLite build,
  // setup is skipped and search silently uses LIKE only.

  bool? _ftsAvailable;

  Future<void> _setupFts() async {
    try {
      await customStatement(
          "CREATE VIRTUAL TABLE IF NOT EXISTS documents_fts USING fts5("
          "title, tags, content='documents', content_rowid='rowid', "
          "tokenize='unicode61 remove_diacritics 2')");
      await customStatement(
          'CREATE TRIGGER IF NOT EXISTS documents_fts_ai AFTER INSERT ON documents '
          'BEGIN INSERT INTO documents_fts(rowid, title, tags) '
          'VALUES (new.rowid, new.title, new.tags); END');
      await customStatement(
          'CREATE TRIGGER IF NOT EXISTS documents_fts_ad AFTER DELETE ON documents '
          'BEGIN INSERT INTO documents_fts(documents_fts, rowid, title, tags) '
          "VALUES ('delete', old.rowid, old.title, old.tags); END");
      await customStatement(
          'CREATE TRIGGER IF NOT EXISTS documents_fts_au AFTER UPDATE OF title, tags ON documents '
          'BEGIN INSERT INTO documents_fts(documents_fts, rowid, title, tags) '
          "VALUES ('delete', old.rowid, old.title, old.tags); "
          'INSERT INTO documents_fts(rowid, title, tags) '
          'VALUES (new.rowid, new.title, new.tags); END');
      await customStatement(
          "INSERT INTO documents_fts(documents_fts) VALUES ('rebuild')");
    } catch (_) {
      // FTS5 unavailable: no triggers were created, LIKE search still works.
    }
  }

  Future<bool> _hasFts() async {
    return _ftsAvailable ??= (await customSelect(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'documents_fts'",
    ).get())
        .isNotEmpty;
  }

  /// Document ids matching the query by prefix, best match first.
  Future<List<String>> _ftsDocumentIds(String raw) async {
    if (!await _hasFts()) return const [];
    final tokens = raw
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), ''))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return const [];
    final match = tokens.map((t) => '"$t"*').join(' ');
    try {
      final rows = await customSelect(
        'SELECT d.id AS id FROM documents_fts f '
        'JOIN documents d ON d.rowid = f.rowid '
        'WHERE documents_fts MATCH ? ORDER BY f.rank LIMIT 50',
        variables: [Variable.withString(match)],
        readsFrom: {documents},
      ).get();
      return [for (final r in rows) r.read<String>('id')];
    } catch (_) {
      return const [];
    }
  }

  // ---------------- global search ----------------
  // Sections: name LIKE. Documents: FTS5 prefix matches first, then any
  // title/tag substring matches (LIKE). The pattern is always a bound
  // parameter, so user input cannot inject SQL.

  Future<List<SearchHit>> search(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return const [];
    final pattern = '%$q%';

    final sectionRows = await (select(sections)
          ..where((s) => s.name.like(pattern))
          ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
        .get();

    final ftsIds = await _ftsDocumentIds(q);
    final docQuery = select(documents).join([
      innerJoin(sections, sections.id.equalsExp(documents.sectionId)),
    ])
      ..where(documents.title.like(pattern) |
          documents.tags.like(pattern) |
          documents.id.isIn(ftsIds))
      ..orderBy([OrderingTerm.desc(documents.createdAt)])
      ..limit(50);
    final docRows = [...await docQuery.get()];

    final rank = {for (var i = 0; i < ftsIds.length; i++) ftsIds[i]: i};
    int rankOf(TypedResult r) => rank[r.readTable(documents).id] ?? (1 << 20);
    docRows.sort((a, b) => rankOf(a).compareTo(rankOf(b)));

    return [
      for (final s in sectionRows)
        SearchHit(
          kind: SearchHitKind.section,
          sectionId: s.id,
          sectionName: s.name,
          sectionIcon: s.icon,
          sectionType: s.type,
          title: s.name,
        ),
      for (final r in docRows)
        SearchHit(
          kind: SearchHitKind.document,
          sectionId: r.readTable(sections).id,
          sectionName: r.readTable(sections).name,
          sectionIcon: r.readTable(sections).icon,
          sectionType: r.readTable(sections).type,
          title: r.readTable(documents).title,
          category: r.readTable(documents).category,
          documentId: r.readTable(documents).id,
        ),
    ];
  }
}

/// Opens (or creates) the encrypted database in app-private storage.
Future<AppDatabase> openAppDatabase(KeyManager keys) async {
  final dir = await getApplicationSupportDirectory();
  final file = File(p.join(dir.path, 'vault.db'));
  final keyHex = await keys.databaseKeyHex();

  return AppDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (raw) {
        // Fails loudly if the sqlite3mc hook is missing from pubspec.yaml
        // (plain SQLite has no `cipher` pragma), so an unencrypted database
        // is never opened silently.
        if (raw.select('PRAGMA cipher;').isEmpty) {
          throw StateError('SQLite3MultipleCiphers missing. Check pubspec hooks.');
        }
        try {
          raw.execute("PRAGMA cipher = 'sqlcipher';"); // AES-256, SQLCipher format
          raw.execute("PRAGMA key = '$keyHex';");
          raw.select('SELECT count(*) FROM sqlite_master;'); // verifies the key
          // Keep SQLite's temporary sort/index files out of the filesystem.
          raw.execute('PRAGMA temp_store = MEMORY;');
        } catch (e) {
          // SqliteException.toString() embeds the failing statement, which
          // here contains the key. Never let it reach logs or stack traces.
          throw StateError(
              'Could not open the encrypted database (${e.runtimeType}).');
        }
      },
    ),
  );
}
