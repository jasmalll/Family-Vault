import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import '../../core/security/file_crypto.dart';

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

class BackupFileEntry {
  const BackupFileEntry(this.name, this.file);
  final String name; // flat name inside the backup, e.g. "<id>.enc"
  final File file;
}

class BackupContents {
  const BackupContents(this.manifest, this.stagedFiles);
  final Map<String, dynamic> manifest;
  final Map<String, File> stagedFiles;
}

/// Portable encrypted backup container (".fvault"). Pure Dart: no Flutter,
/// no database, no Keystore, so it works on any device.
///
///   outer header (25 bytes, plaintext): "FVBK" | version | 16-byte salt | PBKDF2 iterations (u32 BE)
///   then a FileCrypto stream (chunked AES-256-GCM, key = PBKDF2-SHA256(passphrase, salt))
///   whose plaintext is a sequence of entries:
///       type (1) | nameLength (u16) | name | size (u64) | bytes     type 1 = manifest.json, 2 = file
///       0                                                          end marker
///
/// Every chunk is authenticated and the last one is flagged, so a wrong
/// passphrase, a modified byte or a truncated file all fail. Nothing is ever
/// written to disk in plaintext: files inside the backup are already
/// encrypted with their own keys (which travel inside the encrypted manifest).
class BackupCodec {
  static const defaultIterations = 600000;
  static const maxIterations = 5000000;

  /// Backups declaring fewer PBKDF2 iterations than this are refused on read,
  /// so a crafted file cannot push the user into a trivially weak KDF.
  /// Every backup this app has ever written uses [defaultIterations].
  static const minAcceptedIterations = 100000;
  static const maxManifestBytes = 64 * 1024 * 1024;
  static const _magic = [0x46, 0x56, 0x42, 0x4B]; // "FVBK"
  static const _version = 1;
  static const _outerLength = 4 + 1 + 16 + 4;
  static final _nameRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,139}$');

  static bool isValidEntryName(String name) => _nameRe.hasMatch(name);

  static Future<bool> looksLikeBackup(File f) async {
    try {
      final raf = await f.open();
      try {
        final head = await raf.read(5);
        if (head.length < 5) return false;
        for (var i = 0; i < 4; i++) {
          if (head[i] != _magic[i]) return false;
        }
        return head[4] == _version;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  // PBKDF2 runs in a background isolate so the UI never freezes.
  // Returns the raw key bytes so the caller can wipe them when done.
  static Future<Uint8List> _derive(
      String passphrase, Uint8List salt, int iterations) async {
    final bytes =
        await Isolate.run(() => _deriveBytes(passphrase, salt, iterations));
    return bytes;
  }

  static Future<Uint8List> _deriveBytes(
      String passphrase, Uint8List salt, int iterations) async {
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    ).deriveKeyFromPassword(password: passphrase, nonce: salt);
    return Uint8List.fromList(await key.extractBytes());
  }

  static Uint8List _entryHeader(int type, String name, int size) {
    final nameBytes = utf8.encode(name);
    final b = Uint8List(1 + 2 + nameBytes.length + 8);
    final bd = ByteData.sublistView(b);
    b[0] = type;
    bd.setUint16(1, nameBytes.length, Endian.big);
    b.setRange(3, 3 + nameBytes.length, nameBytes);
    bd.setUint64(3 + nameBytes.length, size, Endian.big);
    return b;
  }

  static Stream<List<int>> _inner(
      Uint8List manifest, List<BackupFileEntry> files) async* {
    yield _entryHeader(1, 'manifest.json', manifest.length);
    yield manifest;
    for (final f in files) {
      final length = await f.file.length();
      yield _entryHeader(2, f.name, length);
      var sent = 0;
      await for (final chunk in f.file.openRead()) {
        sent += chunk.length;
        yield chunk;
      }
      if (sent != length) {
        throw BackupException('A file changed during backup: ${f.name}');
      }
    }
    yield const [0];
  }

  /// Writes [dest]. [iterations] is only lowered by tests.
  static Future<void> write({
    required File dest,
    required String passphrase,
    required Map<String, dynamic> manifest,
    required List<BackupFileEntry> files,
    int iterations = defaultIterations,
  }) async {
    for (final f in files) {
      if (!isValidEntryName(f.name)) {
        throw BackupException('Invalid file name in backup: ${f.name}');
      }
    }
    if (passphrase.isEmpty) {
      throw const BackupException('A backup passphrase is required.');
    }
    if (iterations < 1 || iterations > maxIterations) {
      throw const BackupException('Invalid key derivation settings.');
    }
    final salt = FileCrypto.randomBytes(16); // unique per backup, Random.secure()
    final keyBytes = await _derive(passphrase, salt, iterations);

    final outer = Uint8List(_outerLength);
    outer.setRange(0, 4, _magic);
    outer[4] = _version;
    outer.setRange(5, 21, salt);
    ByteData.sublistView(outer).setUint32(21, iterations, Endian.big);

    final manifestBytes = Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
    try {
      await FileCrypto.encryptStream(
        source: _inner(manifestBytes, files),
        dest: dest,
        key: SecretKey(keyBytes),
        leading: outer,
      );
    } on FileSystemException catch (e) {
      throw BackupException('Could not write the backup: ${e.message}');
    } finally {
      FileCrypto.zeroize(keyBytes);
      FileCrypto.zeroize(manifestBytes);
    }
  }

  /// Fully verifies and unpacks [src] into [stagingDir] (encrypted files only).
  /// Throws [BackupException] on a wrong passphrase, tampering or truncation,
  /// and removes anything it staged. The live vault is never touched here.
  static Future<BackupContents> read({
    required File src,
    required String passphrase,
    required Directory stagingDir,
    int minIterations = minAcceptedIterations,
  }) async {
    final Uint8List head;
    try {
      final raf = await src.open();
      try {
        head = await raf.read(_outerLength);
      } finally {
        await raf.close();
      }
    } on FileSystemException catch (e) {
      throw BackupException('Could not read the backup: ${e.message}');
    }
    var ok = head.length == _outerLength;
    for (var i = 0; ok && i < 4; i++) {
      if (head[i] != _magic[i]) ok = false;
    }
    if (!ok || head[4] != _version) {
      throw const BackupException('This is not a Family Vault backup file.');
    }
    final salt = Uint8List.fromList(head.sublist(5, 21));
    final iterations = ByteData.sublistView(head).getUint32(21, Endian.big);
    if (iterations < minIterations || iterations > maxIterations) {
      throw const BackupException('This backup file is damaged.');
    }

    final keyBytes = await _derive(passphrase, salt, iterations);
    await _wipe(stagingDir);
    await stagingDir.create(recursive: true);

    final reader = _Reader(FileCrypto.decryptChunks(
        src: src, key: SecretKey(keyBytes), offset: _outerLength));
    Map<String, dynamic>? manifest;
    final staged = <String, File>{};
    try {
      while (true) {
        final type = (await reader.readExact(1))[0];
        if (type == 0) break;
        final nameLen =
            ByteData.sublistView(await reader.readExact(2)).getUint16(0);
        final name = utf8.decode(await reader.readExact(nameLen));
        final size =
            ByteData.sublistView(await reader.readExact(8)).getUint64(0);

        if (type == 1) {
          if (name != 'manifest.json' ||
              manifest != null ||
              size > maxManifestBytes) {
            throw const FormatException('Bad manifest entry.');
          }
          final bytes = await reader.readExact(size);
          manifest = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        } else if (type == 2) {
          if (!isValidEntryName(name) || staged.containsKey(name)) {
            throw const FormatException('Bad file entry.');
          }
          final file = File(p.join(stagingDir.path, name));
          final sink = file.openWrite();
          try {
            await reader.copyTo(sink, size);
            await sink.flush();
          } finally {
            await sink.close();
          }
          staged[name] = file;
        } else {
          throw const FormatException('Unknown entry type.');
        }
      }
      if (await reader.hasMore()) {
        throw const FormatException('Unexpected data after the end.');
      }
      if (manifest == null) throw const FormatException('Missing manifest.');
      return BackupContents(manifest, staged);
    } on FileSystemException catch (e) {
      await _wipe(stagingDir);
      throw BackupException('Could not read or write files: ${e.message}');
    } catch (_) {
      // AES-GCM cannot tell a wrong passphrase from a modified file.
      await _wipe(stagingDir);
      throw const BackupException(
          'Wrong passphrase, or the backup file is damaged.');
    } finally {
      await reader.close();
      FileCrypto.zeroize(keyBytes);
    }
  }

  static Future<void> _wipe(Directory d) async {
    try {
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }
}

/// Pull-based byte reader over a stream of chunks.
class _Reader {
  _Reader(Stream<Uint8List> stream) : _it = StreamIterator(stream);

  final StreamIterator<Uint8List> _it;
  Uint8List _buf = Uint8List(0);
  int _pos = 0;

  Future<bool> _ensure() async {
    while (_pos >= _buf.length) {
      if (!await _it.moveNext()) return false;
      _buf = _it.current;
      _pos = 0;
    }
    return true;
  }

  Future<Uint8List> readExact(int n) async {
    final out = BytesBuilder(copy: false);
    var need = n;
    while (need > 0) {
      if (!await _ensure()) {
        throw const FormatException('Unexpected end of backup.');
      }
      final take = min(need, _buf.length - _pos);
      out.add(Uint8List.sublistView(_buf, _pos, _pos + take));
      _pos += take;
      need -= take;
    }
    return out.takeBytes();
  }

  Future<void> copyTo(IOSink sink, int n) async {
    var need = n;
    while (need > 0) {
      if (!await _ensure()) {
        throw const FormatException('Unexpected end of backup.');
      }
      final take = min(need, _buf.length - _pos);
      sink.add(Uint8List.sublistView(_buf, _pos, _pos + take));
      _pos += take;
      need -= take;
    }
  }

  Future<bool> hasMore() => _ensure();

  Future<void> close() async {
    try {
      await _it.cancel();
    } catch (_) {}
  }
}
