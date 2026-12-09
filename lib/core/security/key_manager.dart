import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Owns the two random 256-bit keys. Nothing is hardcoded; both are generated
/// on first run and stored in Android Keystore-backed secure storage.
///  - database key: unlocks the encrypted database
///  - master key:   wraps per-file keys (used from Phase 4)
class KeyManager {
  KeyManager([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _dbKeyName = 'vault.db_key.v1';
  static const _masterKeyName = 'vault.master_key.v1';

  /// Hex string (safe to embed in a PRAGMA key statement).
  Future<String> databaseKeyHex() async {
    final bytes = await _getOrCreate(_dbKeyName);
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<SecretKey> masterKey() async =>
      SecretKey(await _getOrCreate(_masterKeyName));

  Future<Uint8List> _getOrCreate(String name) async {
    final existing = await _storage.read(key: name);
    if (existing != null) return base64Decode(existing);

    final rng = Random.secure();
    final bytes = Uint8List.fromList(List.generate(32, (_) => rng.nextInt(256)));
    await _storage.write(key: name, value: base64Encode(bytes));
    return bytes;
  }
}
