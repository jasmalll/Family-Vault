import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../security/key_manager.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [Sections, Documents, BillMeta])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seed();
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
        // Fails loudly if the sqlite3mc hook is missing from pubspec.yaml.
        if (raw.select('PRAGMA cipher;').isEmpty) {
          throw StateError('SQLite3MultipleCiphers missing. Check pubspec hooks.');
        }
        raw.execute("PRAGMA cipher = 'sqlcipher';"); // AES-256, SQLCipher format
        raw.execute("PRAGMA key = '$keyHex';");
        raw.select('SELECT count(*) FROM sqlite_master;'); // verifies the key
      },
    ),
  );
}
