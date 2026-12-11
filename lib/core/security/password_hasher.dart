import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'file_crypto.dart';

/// PBKDF2-HMAC-SHA256 with a per-secret random salt.
/// 600k iterations follows current OWASP guidance for this algorithm.
class PasswordHasher {
  static const int defaultIterations = 600000;

  /// Production always uses [defaultIterations]. Unit tests lower this so the
  /// brute-force/lockout tests do not spend minutes in pure-Dart PBKDF2.
  @visibleForTesting
  static int debugIterations = defaultIterations;

  static Pbkdf2 get _pbkdf2 => Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: debugIterations,
        bits: 256,
      );

  static Uint8List newSalt([int length = 16]) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
  }

  /// Same output as before (the password is UTF-8 encoded, exactly as
  /// `deriveKeyFromPassword` does), so every stored hash stays valid. The
  /// temporary password byte buffer is overwritten once derivation is done.
  static Future<Uint8List> hash(String secret, Uint8List salt) async {
    final pwBytes = Uint8List.fromList(utf8.encode(secret));
    try {
      final key = await _pbkdf2.deriveKey(
        secretKey: SecretKey(pwBytes),
        nonce: salt,
      );
      return Uint8List.fromList(await key.extractBytes());
    } finally {
      FileCrypto.zeroize(pwBytes);
    }
  }

  /// Compares every byte regardless of where the first difference is. The
  /// length is not secret (always 32 for stored hashes), but it is folded into
  /// the result instead of returning early.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    var diff = a.length ^ b.length;
    final n = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < n; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
