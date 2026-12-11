import 'dart:convert';
import 'dart:math';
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

  // Persisted "signed in with email + password" session flag. '1' means the
  // next cold start may go straight to the PIN / biometric lock screen. Any
  // other state (missing, '0', unreadable, unknown value) means the next cold
  // start must show the email + password screen. It is NEVER an unlocked flag.
  static const _signedIn = 'auth.signed_in';

  // Phase 6.1.3: when a PIN/password is CHANGED, salt and hash are written as
  // ONE value (so a crash can never leave a new salt next to an old hash).
  // Reads prefer these keys and fall back to the legacy two-key layout, so
  // existing installs keep working untouched.
  static const _pwCombined = 'auth.pw_v2';
  static const _pinCombined = 'auth.pin_v2';

  Future<bool> hasAccount() async => (await _s.read(key: _email)) != null;
  Future<String?> readEmail() => _s.read(key: _email);

  Future<StoredSecret?> readPassword() => _read(_pwCombined, _pwSalt, _pwHash);
  Future<StoredSecret?> readPin() => _read(_pinCombined, _pinSalt, _pinHash);

  Future<StoredSecret?> _read(
      String combinedKey, String saltKey, String hashKey) async {
    final combined = await _s.read(key: combinedKey);
    if (combined != null) {
      // Present but malformed: fail closed, never fall back to an older value.
      try {
        final parts = combined.split('.');
        if (parts.length != 2) return null;
        return StoredSecret(base64Decode(parts[0]), base64Decode(parts[1]));
      } catch (_) {
        return null;
      }
    }
    final salt = await _s.read(key: saltKey);
    final hash = await _s.read(key: hashKey);
    if (salt == null || hash == null) return null;
    return StoredSecret(base64Decode(salt), base64Decode(hash));
  }

  /// True only when the persisted flag is exactly '1'. A missing flag (installs
  /// that predate this feature), '0', or any unexpected value is false, so the
  /// caller falls back to the email + password screen. Storage read errors
  /// propagate; the caller treats them as "not signed in".
  Future<bool> isSignedIn() async => (await _s.read(key: _signedIn)) == '1';

  /// Records / clears the signed-in session flag. Clearing is written as '0'
  /// (one write, no delete race) and falls back to delete if the write fails;
  /// it throws only if both fail.
  Future<void> setSignedIn(bool value) async {
    if (value) {
      await _s.write(key: _signedIn, value: '1');
      return;
    }
    try {
      await _s.write(key: _signedIn, value: '0');
    } catch (_) {
      await _s.delete(key: _signedIn);
    }
  }

  /// Email is written LAST, so a half-finished write never counts as an account.
  /// The account is created already signed in (setup is a password-equivalent
  /// authentication); the flag is written before the email for the same reason.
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
    await _s.write(key: _signedIn, value: '1');
    await _s.write(key: _email, value: email);
  }

  String _combine(StoredSecret s) =>
      '${base64Encode(s.salt)}.${base64Encode(s.hash)}';

  Future<void> savePassword(StoredSecret secret) async {
    await _s.write(key: _pwCombined, value: _combine(secret));
    await _s.delete(key: _pwSalt);
    await _s.delete(key: _pwHash);
  }

  Future<void> savePin(StoredSecret secret) async {
    await _s.write(key: _pinCombined, value: _combine(secret));
    await _s.delete(key: _pinSalt);
    await _s.delete(key: _pinHash);
  }

  Future<bool> biometricEnabled() async => (await _s.read(key: _bio)) == '1';

  // ---- brute-force counters, one set per scope ('pw' or 'pin') ----
  Future<int> failures(String scope) async => max(
      0, int.tryParse(await _s.read(key: 'auth.fails.$scope') ?? '') ?? 0);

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
