import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:family_vault/core/security/file_crypto.dart';
import 'package:family_vault/features/backup/backup_codec.dart';
import 'package:flutter_test/flutter_test.dart';

// Tests use a tiny iteration count so they are fast. Production uses 600,000.
const _iter = 1000;
const _pass = 'correct horse battery staple';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('fvbk_test');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Uint8List sample(int n, int seed) =>
      Uint8List.fromList(List.generate(n, (i) => (i * seed + 3) % 251));

  /// Simulates two vault documents the way the app stores them: each file is
  /// encrypted with its own key, and that key is wrapped by the device's
  /// master key.
  Future<
      ({
        Map<String, dynamic> manifest,
        List<BackupFileEntry> files,
        Map<String, Uint8List> plain,
        SecretKey oldMaster,
      })> makeVault() async {
    final oldMaster = SecretKey(FileCrypto.randomBytes(32));
    final plain = {'doc-1': sample(3000, 7), 'doc-2': sample(1500, 13)};
    final files = <BackupFileEntry>[];
    final docs = <Map<String, dynamic>>[];

    for (final entry in plain.entries) {
      final id = entry.key;
      final fileKey = FileCrypto.randomBytes(32);
      final f = File('${dir.path}/$id.enc');
      await FileCrypto.encryptBytes(
          data: entry.value,
          dest: f,
          key: SecretKey(fileKey),
          chunkSize: 1024);
      final wrapped = await KeyWrap.wrap(oldMaster, fileKey, id);
      // What the backup stores: the UNWRAPPED key (travels inside encryption).
      final unwrapped =
          await (await KeyWrap.unwrap(oldMaster, wrapped, id)).extractBytes();
      files.add(BackupFileEntry('$id.enc', f));
      docs.add({'id': id, 'title': 'Title $id', 'fileKey': base64Encode(unwrapped)});
    }
    return (
      manifest: {'format': 1, 'documents': docs},
      files: files,
      plain: plain,
      oldMaster: oldMaster,
    );
  }

  Future<File> writeBackup(
      Map<String, dynamic> manifest, List<BackupFileEntry> files) async {
    final out = File('${dir.path}/backup.fvault');
    await BackupCodec.write(
        dest: out,
        passphrase: _pass,
        manifest: manifest,
        files: files,
        iterations: _iter);
    return out;
  }

  test('round trip, re-keyed to a fresh master key (new device)', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final staging = Directory('${dir.path}/staging');

    final got = await BackupCodec.read(minIterations: _iter, 
        src: backup, passphrase: _pass, stagingDir: staging);
    expect(got.manifest['format'], 1);
    expect(got.stagedFiles.keys.toSet(), {'doc-1.enc', 'doc-2.enc'});

    // "New phone": a brand-new Keystore master key.
    final newMaster = SecretKey(FileCrypto.randomBytes(32));
    for (final d in (got.manifest['documents'] as List).cast<Map<String, dynamic>>()) {
      final id = d['id'] as String;
      final wrapped =
          await KeyWrap.wrap(newMaster, base64Decode(d['fileKey'] as String), id);
      final fileKey = await KeyWrap.unwrap(newMaster, wrapped, id);
      final bytes = await FileCrypto.decryptToBytes(
          src: got.stagedFiles['$id.enc']!, key: fileKey);
      expect(bytes, v.plain[id], reason: 'plaintext of $id survives');
      // The old device's master key can no longer open the re-wrapped key.
      await expectLater(KeyWrap.unwrap(v.oldMaster, wrapped, id), throwsA(anything));
    }
  });

  test('a wrong passphrase is rejected and nothing is left behind', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final staging = Directory('${dir.path}/staging');

    await expectLater(
      BackupCodec.read(minIterations: _iter, src: backup, passphrase: 'not the passphrase', stagingDir: staging),
      throwsA(isA<BackupException>()),
    );
    expect(await staging.exists() ? await staging.list().isEmpty : true, isTrue);
  });

  test('a tampered byte is detected', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final raw = await backup.readAsBytes();
    raw[raw.length ~/ 2] ^= 0x01;
    await backup.writeAsBytes(raw);
    final staging = Directory('${dir.path}/staging');

    await expectLater(
      BackupCodec.read(minIterations: _iter, src: backup, passphrase: _pass, stagingDir: staging),
      throwsA(isA<BackupException>()),
    );
    expect(await staging.exists() ? await staging.list().isEmpty : true, isTrue);
  });

  test('a truncated backup is detected', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final raw = await backup.readAsBytes();
    await backup.writeAsBytes(raw.sublist(0, raw.length - 500));
    final staging = Directory('${dir.path}/staging');

    await expectLater(
      BackupCodec.read(minIterations: _iter, src: backup, passphrase: _pass, stagingDir: staging),
      throwsA(isA<BackupException>()),
    );
  });

  test('a tampered header (salt) is detected', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final raw = await backup.readAsBytes();
    raw[8] ^= 0xFF; // inside the salt
    await backup.writeAsBytes(raw);

    await expectLater(
      BackupCodec.read(minIterations: _iter, 
          src: backup, passphrase: _pass, stagingDir: Directory('${dir.path}/s')),
      throwsA(isA<BackupException>()),
    );
  });

  test('a file that is not a backup is refused', () async {
    final junk = File('${dir.path}/junk.fvault');
    await junk.writeAsBytes(sample(400, 5));
    expect(await BackupCodec.looksLikeBackup(junk), isFalse);
    await expectLater(
      BackupCodec.read(minIterations: _iter, 
          src: junk, passphrase: _pass, stagingDir: Directory('${dir.path}/s')),
      throwsA(isA<BackupException>()),
    );
  });

  test('the backup never contains readable plaintext or key material', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final raw = latin1.decode(await backup.readAsBytes());
    expect(raw.contains('Title doc-1'), isFalse);
    expect(raw.contains('fileKey'), isFalse);
    expect(await BackupCodec.looksLikeBackup(backup), isTrue);
  });

  test('unsafe entry names are rejected', () {
    expect(BackupCodec.isValidEntryName('abc-123.enc'), isTrue);
    expect(BackupCodec.isValidEntryName('../evil'), isFalse);
    expect(BackupCodec.isValidEntryName('..'), isFalse);
    expect(BackupCodec.isValidEntryName('a/b'), isFalse);
    expect(BackupCodec.isValidEntryName('.hidden'), isFalse);
  });

  test('each backup uses a fresh random salt and nonce prefix', () async {
    final v = await makeVault();
    final a = await writeBackup(v.manifest, v.files);
    final aBytes = await a.readAsBytes();
    await a.delete();
    final b = await writeBackup(v.manifest, v.files);
    final bBytes = await b.readAsBytes();
    // outer header: magic(4) version(1) salt(16) iterations(4), then FVLT header
    expect(aBytes.sublist(5, 21), isNot(equals(bBytes.sublist(5, 21))));
    expect(aBytes.sublist(34, 42), isNot(equals(bBytes.sublist(34, 42))));
    expect(aBytes.sublist(60), isNot(equals(bBytes.sublist(60))));
  });

  test('a modified iteration count is rejected', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final raw = await backup.readAsBytes();
    raw[24] ^= 0x01; // low byte of the big-endian iteration count
    await backup.writeAsBytes(raw);
    await expectLater(
      BackupCodec.read(
          minIterations: _iter,
          src: backup,
          passphrase: _pass,
          stagingDir: Directory('${dir.path}/s')),
      throwsA(isA<BackupException>()),
    );
  });

  test('backups below the minimum iteration count are refused by default', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files); // _iter = 1000
    await expectLater(
      BackupCodec.read(
          src: backup,
          passphrase: _pass,
          stagingDir: Directory('${dir.path}/s')),
      throwsA(isA<BackupException>()),
    );
  });

  test('an empty passphrase is refused when writing', () async {
    final v = await makeVault();
    await expectLater(
      BackupCodec.write(
          dest: File('${dir.path}/e.fvault'),
          passphrase: '',
          manifest: v.manifest,
          files: v.files,
          iterations: _iter),
      throwsA(isA<BackupException>()),
    );
  });

  test('a wrong passphrase leaves existing local files untouched', () async {
    final v = await makeVault();
    final backup = await writeBackup(v.manifest, v.files);
    final before = await File('${dir.path}/doc-1.enc').readAsBytes();
    await expectLater(
      BackupCodec.read(
          minIterations: _iter,
          src: backup,
          passphrase: 'wrong',
          stagingDir: Directory('${dir.path}/s')),
      throwsA(isA<BackupException>()),
    );
    expect(await File('${dir.path}/doc-1.enc').readAsBytes(), before);
  });
}
