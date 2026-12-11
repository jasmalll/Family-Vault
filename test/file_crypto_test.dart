import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:family_vault/core/security/file_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late SecretKey key;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('fvlt_test');
    key = SecretKey(FileCrypto.randomBytes(32));
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Uint8List sample(int n) =>
      Uint8List.fromList(List.generate(n, (i) => (i * 7) % 251));

  Future<File> encrypt(Uint8List data, {int chunk = 1024}) async {
    final f = File('${dir.path}/doc.enc');
    await FileCrypto.encryptBytes(
        data: data, dest: f, key: key, chunkSize: chunk);
    return f;
  }

  test('round trip over several chunks', () async {
    final data = sample(5000);
    final f = await encrypt(data);
    expect(await FileCrypto.decryptToBytes(src: f, key: key), data);
  });

  test('round trip when size is an exact multiple of the chunk size', () async {
    final data = sample(2048);
    final f = await encrypt(data);
    expect(await FileCrypto.decryptToBytes(src: f, key: key), data);
  });

  test('ciphertext does not contain the plaintext', () async {
    final data = Uint8List.fromList(List.filled(3000, 65));
    final f = await encrypt(data);
    final raw = await f.readAsBytes();
    expect(raw.where((b) => b == 65).length, lessThan(100));
  });

  test('a tampered byte is detected', () async {
    final f = await encrypt(sample(3000));
    final raw = await f.readAsBytes();
    raw[100] ^= 0xFF;
    await f.writeAsBytes(raw);
    await expectLater(
        FileCrypto.decryptToBytes(src: f, key: key), throwsA(anything));
  });

  test('truncation at a chunk boundary is detected', () async {
    final f = await encrypt(sample(3000));
    final raw = await f.readAsBytes();
    await f.writeAsBytes(raw.sublist(0, raw.length - (952 + 16))); // drop the final 952-byte chunk + tag
    await expectLater(
        FileCrypto.decryptToBytes(src: f, key: key), throwsA(anything));
  });

  test('the wrong key is rejected', () async {
    final f = await encrypt(sample(1500));
    final other = SecretKey(FileCrypto.randomBytes(32));
    await expectLater(
        FileCrypto.decryptToBytes(src: f, key: other), throwsA(anything));
  });

  test('an empty file is refused and no output file is left', () async {
    final f = File('${dir.path}/empty.enc');
    await expectLater(
      FileCrypto.encryptBytes(data: Uint8List(0), dest: f, key: key),
      throwsA(isA<FormatException>()),
    );
    expect(await f.exists(), isFalse);
  });

  test('wrapped file keys round trip and are bound to the document id', () async {
    final master = SecretKey(FileCrypto.randomBytes(32));
    final fileKey = FileCrypto.randomBytes(32);
    final wrapped = await KeyWrap.wrap(master, fileKey, 'doc-1');
    final back = await KeyWrap.unwrap(master, wrapped, 'doc-1');
    expect(await back.extractBytes(), fileKey);
    await expectLater(
        KeyWrap.unwrap(master, wrapped, 'doc-2'), throwsA(anything));
  });

  // ---------------------------------------------------------------- Phase 6.1.2

  group('nonce / IV uniqueness', () {
    test('identical plaintext never produces the same ciphertext or prefix', () async {
      final data = sample(2500);
      final prefixes = <String>{};
      final bodies = <String>{};
      for (var i = 0; i < 50; i++) {
        final f = File('${dir.path}/n$i.enc');
        final r = await FileCrypto.encryptBytes(
            data: data, dest: f, key: key, chunkSize: 1024);
        prefixes.add(r.noncePrefix.join(','));
        bodies.add((await f.readAsBytes()).sublist(17).join(','));
      }
      expect(prefixes.length, 50);
      expect(bodies.length, 50);
    });

    test('randomBytes returns the requested length and distinct values', () {
      final seen = <String>{};
      for (var i = 0; i < 100; i++) {
        final b = FileCrypto.randomBytes(32);
        expect(b.length, 32);
        seen.add(b.join(','));
      }
      expect(seen.length, 100);
    });

    test('wrapping the same key twice uses a fresh nonce', () async {
      final master = SecretKey(FileCrypto.randomBytes(32));
      final fk = FileCrypto.randomBytes(32);
      final a = base64Decode(await KeyWrap.wrap(master, fk, 'd'));
      final b = base64Decode(await KeyWrap.wrap(master, fk, 'd'));
      expect(a.sublist(0, 12), isNot(equals(b.sublist(0, 12))));
      expect(a, isNot(equals(b)));
    });
  });

  group('AES-256-GCM format enforcement', () {
    test('keys that are not 256-bit are refused', () async {
      final weak = SecretKey(FileCrypto.randomBytes(16));
      await expectLater(
        FileCrypto.encryptBytes(
            data: sample(100), dest: File('${dir.path}/w.enc'), key: weak),
        throwsA(isA<ArgumentError>()),
      );
      final f = await encrypt(sample(100));
      await expectLater(
          FileCrypto.decryptToBytes(src: f, key: weak),
          throwsA(isA<ArgumentError>()));
    });

    test('the file carries a 16-byte tag per chunk', () async {
      final f = await encrypt(sample(3000)); // 1024 + 1024 + 952
      expect((await f.length()), 17 + 3000 + 3 * 16);
    });

    test('invalid chunk sizes are refused', () async {
      for (final bad in [0, -1, 17 * 1024 * 1024]) {
        await expectLater(
          FileCrypto.encryptBytes(
              data: sample(10),
              dest: File('${dir.path}/c.enc'),
              key: key,
              chunkSize: bad),
          throwsA(isA<ArgumentError>()),
        );
      }
    });
  });

  group('tamper rejection', () {
    Future<void> expectRejected(File f) => expectLater(
        FileCrypto.decryptToBytes(src: f, key: key), throwsA(anything));

    Future<File> tampered(int index, {int mask = 0x01}) async {
      final f = await encrypt(sample(3000));
      final raw = await f.readAsBytes();
      raw[index] ^= mask;
      await f.writeAsBytes(raw);
      return f;
    }

    test('magic, version, chunk size and nonce prefix are all authenticated', () async {
      for (final i in [0, 4, 5, 8, 9, 16]) {
        await expectRejected(await tampered(i));
      }
    });

    test('a flipped ciphertext bit in the first, middle and last chunk is rejected', () async {
      for (final i in [17, 17 + 1040 + 5, 17 + 2 * 1040 + 5]) {
        await expectRejected(await tampered(i));
      }
    });

    test('a flipped authentication tag bit is rejected', () async {
      final len = 17 + 3000 + 3 * 16;
      for (final i in [17 + 1024, len - 1]) {
        await expectRejected(await tampered(i));
      }
    });

    test('reordered chunks are rejected', () async {
      final f = await encrypt(sample(3000));
      final raw = await f.readAsBytes();
      final c0 = raw.sublist(17, 17 + 1040);
      final c1 = raw.sublist(17 + 1040, 17 + 2080);
      final swapped = Uint8List.fromList(
          [...raw.sublist(0, 17), ...c1, ...c0, ...raw.sublist(17 + 2080)]);
      await f.writeAsBytes(swapped);
      await expectRejected(f);
    });

    test('appended bytes are rejected', () async {
      final f = await encrypt(sample(3000));
      final raw = await f.readAsBytes();
      await f.writeAsBytes([...raw, 1, 2, 3]);
      await expectRejected(f);
    });

    test('decryptToBytes never returns partial plaintext for a damaged file', () async {
      final f = await tampered(17 + 2 * 1040 + 5); // damage only the last chunk
      Uint8List? result;
      try {
        result = await FileCrypto.decryptToBytes(src: f, key: key);
      } catch (_) {}
      expect(result, isNull);
    });
  });

  group('KeyWrap tamper rejection', () {
    test('a flipped nonce, ciphertext or tag byte is rejected', () async {
      final master = SecretKey(FileCrypto.randomBytes(32));
      final wrapped = await KeyWrap.wrap(master, FileCrypto.randomBytes(32), 'doc');
      for (final i in [0, 11, 12, 43, 44, 59]) {
        final raw = base64Decode(wrapped);
        raw[i] ^= 0x01;
        await expectLater(
            KeyWrap.unwrap(master, base64Encode(raw), 'doc'), throwsA(anything));
      }
    });

    test('truncated or extended wrapped keys and a wrong master are rejected', () async {
      final master = SecretKey(FileCrypto.randomBytes(32));
      final raw = base64Decode(
          await KeyWrap.wrap(master, FileCrypto.randomBytes(32), 'doc'));
      await expectLater(
          KeyWrap.unwrap(master, base64Encode(raw.sublist(0, 59)), 'doc'),
          throwsA(isA<FormatException>()));
      await expectLater(
          KeyWrap.unwrap(master, base64Encode([...raw, 0]), 'doc'),
          throwsA(isA<FormatException>()));
      await expectLater(
          KeyWrap.unwrap(SecretKey(FileCrypto.randomBytes(32)), base64Encode(raw), 'doc'),
          throwsA(anything));
    });

    test('keys of the wrong size are refused when wrapping', () async {
      final master = SecretKey(FileCrypto.randomBytes(32));
      await expectLater(
          KeyWrap.wrap(master, FileCrypto.randomBytes(16), 'doc'),
          throwsA(isA<ArgumentError>()));
      await expectLater(
          KeyWrap.wrap(SecretKey(FileCrypto.randomBytes(16)),
              FileCrypto.randomBytes(32), 'doc'),
          throwsA(isA<ArgumentError>()));
    });
  });
}

