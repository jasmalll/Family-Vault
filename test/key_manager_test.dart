import 'dart:convert';

import 'package:family_vault/core/security/key_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal in-memory stand-in for the Keystore-backed storage.
class _MemStorage implements FlutterSecureStorage {
  final map = <String, String>{};
  bool failReads = false;
  bool dropWrites = false;

  @override
  dynamic noSuchMethod(Invocation i) {
    final key = i.namedArguments[#key] as String?;
    if (i.memberName == #read) {
      if (failReads) return Future<String?>.error(StateError('keystore down'));
      return Future<String?>.value(map[key]);
    }
    if (i.memberName == #write) {
      if (!dropWrites) map[key!] = i.namedArguments[#value] as String;
      return Future<void>.value();
    }
    return super.noSuchMethod(i);
  }
}

void main() {
  test('keys are 256-bit, random per install and stable across calls', () async {
    final s = _MemStorage();
    final km = KeyManager(s);
    final hex = await km.databaseKeyHex();
    expect(hex, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(await KeyManager(s).databaseKeyHex(), hex);
    final master = await (await km.masterKey()).extractBytes();
    expect(master.length, 32);
    expect(await (await KeyManager(s).masterKey()).extractBytes(), master);
    expect(await KeyManager(_MemStorage()).databaseKeyHex(), isNot(hex));
    for (final v in s.map.values) {
      expect(base64Decode(v).length, 32);
    }
  });

  test('a corrupt or wrong-length stored key is reported, never replaced', () async {
    final s = _MemStorage()..map['vault.db_key.v1'] = 'not base64 !!';
    await expectLater(
        KeyManager(s).databaseKeyHex(), throwsA(isA<KeyStoreException>()));
    s.map['vault.db_key.v1'] = base64Encode(List.filled(16, 1));
    await expectLater(
        KeyManager(s).databaseKeyHex(), throwsA(isA<KeyStoreException>()));
    expect(s.map['vault.db_key.v1'], base64Encode(List.filled(16, 1)));
  });

  test('storage failures surface as KeyStoreException without secrets', () async {
    final s = _MemStorage()..failReads = true;
    try {
      await KeyManager(s).masterKey();
      fail('expected an exception');
    } on KeyStoreException catch (e) {
      expect(e.toString(), isNot(contains('keystore down')));
    }
  });

  test('a key that could not be stored is not handed out', () async {
    final s = _MemStorage()..dropWrites = true;
    await expectLater(
        KeyManager(s).masterKey(), throwsA(isA<KeyStoreException>()));
  });
}
