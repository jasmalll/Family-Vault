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
}

