import 'package:local_auth/local_auth.dart';

/// Biometric only. Device PIN/pattern fallback is disabled on purpose, so the
/// app's own PIN is the only secondary factor.
class BiometricService {
  final _auth = LocalAuthentication();

  Future<bool> isAvailable() async {
    try {
      if (!await _auth.canCheckBiometrics) return false;
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticate() async {
    try {
      return await _auth.authenticate(
        localizedReason: 'Unlock Family Vault',
        biometricOnly: true,
      );
    } catch (_) {
      return false; // cancelled, locked out, or not enrolled
    }
  }
}
