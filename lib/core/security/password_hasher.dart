import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// PBKDF2-HMAC-SHA256 with a per-secret random salt.
/// 600k iterations follows current OWASP guidance for this algorithm.
class PasswordHasher {
  static final _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 600000,
    bits: 256,
  );

  static Uint8List newSalt([int length = 16]) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
  }

  static Future<Uint8List> hash(String secret, Uint8List salt) async {
    final key = await _pbkdf2.deriveKeyFromPassword(
      password: secret,
      nonce: salt,
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
