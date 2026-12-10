import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class StoredSecret {
  const StoredSecret(this.salt, this.hash);
  final Uint8List salt;
  final Uint8List hash;
}

/// Everything lives in Keystore-backed secure storage. Only salted hashes are
/// stored, never the password or PIN.
class CredentialStore {
  CredentialStore([FlutterSecureStorage? s])
      : _s = s ?? const FlutterSecureStorage();

  final FlutterSecureStorage _s;

  static const _email = 'auth.email';
  static const _pwSalt = 'auth.pw_salt';
  static const _pwHash = 'auth.pw_hash';
  static const _pinSalt = 'auth.pin_salt';
  static const _pinHash = 'auth.pin_hash';
  static const _bio = 'auth.biometric_enabled';

  Future<bool> hasAccount() async => (await _s.read(key: _email)) != null;
  Future<String?> readEmail() => _s.read(key: _email);

  Future<StoredSecret?> readPassword() => _read(_pwSalt, _pwHash);
  Future<StoredSecret?> readPin() => _read(_pinSalt, _pinHash);

  Future<StoredSecret?> _read(String saltKey, String hashKey) async {
    final salt = await _s.read(key: saltKey);
    final hash = await _s.read(key: hashKey);
    if (salt == null || hash == null) return null;
    return StoredSecret(base64Decode(salt), base64Decode(hash));
  }

  /// Email is written LAST, so a half-finished write never counts as an account.
  Future<void> saveAccount({
    required String email,
    required StoredSecret password,
    required StoredSecret pin,
    required bool biometricEnabled,
  }) async {
    await _s.write(key: _pwSalt, value: base64Encode(password.salt));
    await _s.write(key: _pwHash, value: base64Encode(password.hash));
    await _s.write(key: _pinSalt, value: base64Encode(pin.salt));
    await _s.write(key: _pinHash, value: base64Encode(pin.hash));
    await _s.write(key: _bio, value: biometricEnabled ? '1' : '0');
    await _s.write(key: _email, value: email);
  }

  Future<void> savePassword(StoredSecret secret) async {
    await _s.write(key: _pwSalt, value: base64Encode(secret.salt));
    await _s.write(key: _pwHash, value: base64Encode(secret.hash));
  }

  Future<void> savePin(StoredSecret secret) async {
    await _s.write(key: _pinSalt, value: base64Encode(secret.salt));
    await _s.write(key: _pinHash, value: base64Encode(secret.hash));
  }

  Future<bool> biometricEnabled() async => (await _s.read(key: _bio)) == '1';

  // ---- brute-force counters, one set per scope ('pw' or 'pin') ----
  Future<int> failures(String scope) async =>
      int.tryParse(await _s.read(key: 'auth.fails.$scope') ?? '') ?? 0;

  Future<int> incrementFailures(String scope) async {
    final n = (await failures(scope)) + 1;
    await _s.write(key: 'auth.fails.$scope', value: '$n');
    return n;
  }

  Future<DateTime?> lockoutUntil(String scope) async {
    final ms = int.tryParse(await _s.read(key: 'auth.until.$scope') ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> setLockout(String scope, DateTime until) => _s.write(
      key: 'auth.until.$scope', value: '${until.millisecondsSinceEpoch}');

  Future<void> clearFailures(String scope) async {
    await _s.delete(key: 'auth.fails.$scope');
    await _s.delete(key: 'auth.until.$scope');
  }
}
