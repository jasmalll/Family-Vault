import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/security/password_hasher.dart';
import '../data/biometric_service.dart';
import '../data/credential_store.dart';

enum AuthStage { loading, needsSetup, loggedOut, needsSecondFactor, unlocked }

final credentialStoreProvider = Provider((_) => CredentialStore());
final biometricServiceProvider = Provider((_) => BiometricService());

final authControllerProvider =
    NotifierProvider<AuthController, AuthStage>(AuthController.new);

class AuthController extends Notifier<AuthStage> {
  static const _maxPinFailures = 10;

  CredentialStore get _store => ref.read(credentialStoreProvider);
  BiometricService get _bio => ref.read(biometricServiceProvider);

  @override
  AuthStage build() {
    Future.microtask(_init);
    return AuthStage.loading;
  }

  Future<void> _init() async {
    state = await _store.hasAccount()
        ? AuthStage.loggedOut
        : AuthStage.needsSetup;
  }

  // ---------- one-time provisioning (NOT a public sign-up) ----------
  /// Works only while no account exists. After success it can never run again.
  Future<String?> setup(String email, String password, String pin) async {
    if (state != AuthStage.needsSetup || await _store.hasAccount()) {
      return 'Setup is not available.';
    }
    final e = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      return 'Enter a valid email.';
    }
    if (password.length < 10) return 'Password must be at least 10 characters.';
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) return 'PIN must be exactly 6 digits.';

    final pwSalt = PasswordHasher.newSalt();
    final pinSalt = PasswordHasher.newSalt();
    await _store.saveAccount(
      email: e,
      password: StoredSecret(pwSalt, await PasswordHasher.hash(password, pwSalt)),
      pin: StoredSecret(pinSalt, await PasswordHasher.hash(pin, pinSalt)),
      biometricEnabled: await _bio.isAvailable(),
    );
    state = AuthStage.unlocked;
    return null;
  }

  // ---------- step 1: email + primary password ----------
  Future<String?> login(String email, String password) async {
    if (state != AuthStage.loggedOut) return 'Not available.';
    final wait = await _lockoutRemaining('pw');
    if (wait != null) return _tooMany(wait);

    final storedEmail = await _store.readEmail();
    final pw = await _store.readPassword();
    if (storedEmail == null || pw == null) return 'Account not found.';

    // Always hash, so timing doesn't reveal whether the email matched.
    final h = await PasswordHasher.hash(password, pw.salt);
    final ok = PasswordHasher.constantTimeEquals(h, pw.hash) &&
        email.trim().toLowerCase() == storedEmail;

    if (!ok) {
      await _recordFailure('pw');
      return 'Invalid email or password.';
    }
    await _store.clearFailures('pw');
    state = AuthStage.needsSecondFactor;
    return null;
  }

  // ---------- step 2: biometric or PIN ----------
  Future<bool> biometricReady() async =>
      await _store.biometricEnabled() && await _bio.isAvailable();

  Future<bool> unlockWithBiometric() async {
    if (state != AuthStage.needsSecondFactor) return false;
    if (await _bio.authenticate()) {
      state = AuthStage.unlocked;
      return true;
    }
    return false;
  }

  Future<String?> unlockWithPin(String pin) async {
    if (state != AuthStage.needsSecondFactor) return 'Not available.';
    final wait = await _lockoutRemaining('pin');
    if (wait != null) return _tooMany(wait);

    final stored = await _store.readPin();
    if (stored == null) return 'Account not found.';
    final h = await PasswordHasher.hash(pin, stored.salt);

    if (PasswordHasher.constantTimeEquals(h, stored.hash)) {
      await _store.clearFailures('pin');
      state = AuthStage.unlocked;
      return null;
    }
    final n = await _recordFailure('pin');
    if (n >= _maxPinFailures) {
      await _store.clearFailures('pin');
      state = AuthStage.loggedOut; // must pass the password step again
      return 'Too many wrong PINs. Please sign in again.';
    }
    return 'Wrong PIN.';
  }

  // ---------- locking ----------
  /// Auto-lock / manual lock: back to the second factor only.
  void lock() {
    if (state != AuthStage.unlocked) return;
    _leaveUnlocked(AuthStage.needsSecondFactor);
  }

  /// Full sign-out: requires email + password again.
  void logout() {
    if (state == AuthStage.needsSetup || state == AuthStage.loading) return;
    _leaveUnlocked(AuthStage.loggedOut);
  }

  /// State changes FIRST (so nothing can re-open the vault while locked), then
  /// the encrypted DB provider is invalidated, which closes the database.
  void _leaveUnlocked(AuthStage next) {
    state = next;
    ref.invalidate(databaseProvider);
  }

  // ---------- brute-force protection ----------
  Future<int> _recordFailure(String scope) async {
    final n = await _store.incrementFailures(scope);
    if (n >= 5) {
      final secs = min(30 * pow(2, n - 5).toInt(), 900); // 30s ... 15min cap
      await _store.setLockout(scope, DateTime.now().add(Duration(seconds: secs)));
    }
    return n;
  }

  Future<Duration?> _lockoutRemaining(String scope) async {
    final until = await _store.lockoutUntil(scope);
    if (until == null) return null;
    final left = until.difference(DateTime.now());
    return left.isNegative ? null : left;
  }

  String _tooMany(Duration d) =>
      'Too many attempts. Try again in ${d.inSeconds + 1}s.';
}
