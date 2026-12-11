import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'file_crypto.dart';
import 'password_hasher.dart';

/// Raised when a stored key is unreadable or the secure store misbehaves.
/// Deliberately carries no key material and never falls back to anything
/// weaker: the caller must treat it as "vault unavailable".
class KeyStoreException implements Exception {
  const KeyStoreException(this.message);
  final String message;
  @override
  String toString() => 'KeyStoreException: $message';
}

/// Owns the two random 256-bit keys. Nothing is hardcoded; both are generated
/// on first run (Random.secure()) and stored in Android Keystore-backed secure
/// storage.
///  - database key: unlocks the encrypted database
///  - master key:   wraps per-file keys (used from Phase 4)
class KeyManager {
  KeyManager([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _dbKeyName = 'vault.db_key.v1';
  static const _masterKeyName = 'vault.master_key.v1';

  /// Hex string (safe to embed in a PRAGMA key statement). A Dart String
  /// cannot be wiped, so callers should keep it only as long as needed.
  Future<String> databaseKeyHex() async {
    final bytes = await _getOrCreate(_dbKeyName);
    try {
      return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    } finally {
      FileCrypto.zeroize(bytes);
    }
  }

  Future<SecretKey> masterKey() async =>
      SecretKey(await _getOrCreate(_masterKeyName));

  Future<Uint8List> _getOrCreate(String name) async {
    final String? existing;
    try {
      existing = await _storage.read(key: name);
    } catch (_) {
      // Do not echo the platform error (it can include storage details).
      throw const KeyStoreException('Secure key storage could not be read.');
    }

    if (existing != null) {
      // An existing key is NEVER silently replaced: that would orphan all
      // encrypted data. A malformed value is reported instead.
      final Uint8List bytes;
      try {
        bytes = Uint8List.fromList(base64Decode(existing));
      } catch (_) {
        throw const KeyStoreException('A stored key is corrupt.');
      }
      if (bytes.length != FileCrypto.keyLength) {
        FileCrypto.zeroize(bytes);
        throw const KeyStoreException('A stored key has an invalid length.');
      }
      return bytes;
    }

    final bytes = FileCrypto.randomBytes(FileCrypto.keyLength); // Random.secure()
    try {
      await _storage.write(key: name, value: base64Encode(bytes));
      // Read back: never use a key that was not durably stored, or data
      // encrypted with it could become unrecoverable.
      final check = await _storage.read(key: name);
      if (check == null ||
          !PasswordHasher.constantTimeEquals(base64Decode(check), bytes)) {
        throw const KeyStoreException('A new key could not be stored.');
      }
    } on KeyStoreException {
      FileCrypto.zeroize(bytes);
      rethrow;
    } catch (_) {
      FileCrypto.zeroize(bytes);
      throw const KeyStoreException('A new key could not be stored.');
    }
    return bytes;
  }
}
