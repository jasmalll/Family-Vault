import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/security/file_crypto.dart';
import '../../../core/security/password_hasher.dart';
import '../../../core/security/secure_clipboard.dart';
import '../../../core/security/sensitive_memory.dart';
import '../../../core/storage/temp_cleaner.dart';
import '../data/biometric_service.dart';
import '../data/credential_store.dart';

enum AuthStage { loading, needsSetup, loggedOut, needsSecondFactor, unlocked }

final credentialStoreProvider = Provider((_) => CredentialStore());
final biometricServiceProvider = Provider((_) => BiometricService());

/// Wall clock used for lockout timestamps. Overridable so tests can simulate
/// time passing and the device clock moving backwards.
final authClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

final authControllerProvider =
    NotifierProvider<AuthController, AuthStage>(AuthController.new);

class AuthController extends Notifier<AuthStage> {
  static const _maxPinFailures = 10;
  static const _lockoutAfter = 5;
  static const _maxCooldown = Duration(minutes: 15);
  static const _genericError = 'Something went wrong. Please try again.';

  CredentialStore get _store => ref.read(credentialStoreProvider);
  BiometricService get _bio => ref.read(biometricServiceProvider);
  DateTime _now() => ref.read(authClockProvider)();

  /// Cooldown after [failures] consecutive failures: none below 5, then
  /// 30s, 60s, 120s ... capped at 15 minutes.
  static Duration cooldownFor(int failures) => failures < _lockoutAfter
      ? Duration.zero
      : Duration(
          seconds: min(30 * pow(2, min(failures - _lockoutAfter, 10)).toInt(),
              _maxCooldown.inSeconds));

  // Credential checks run one at a time: two rapid submissions can never both
  // read the same attempt counter (which would let a burst of guesses count
  // as one failure).
  Future<void> _tail = Future<void>.value();
  Future<T> _serial<T>(Future<T> Function() body) {
    final prev = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return prev.then((_) => body()).whenComplete(done.complete);
  }

  bool _bioInFlight = false;

  // Writes of the persisted signed-in flag run strictly in the order they were
  // requested, so a slow "sign out" write can never land after a later
  // "sign in" write (or the other way round).
  Future<bool> _sessionTail = Future<bool>.value(true);

  /// Returns true when the flag was written. Never throws.
  Future<bool> _persistSignedIn(bool value) {
    final next = _sessionTail.then((_) async {
      try {
        await _store.setSignedIn(value);
        return true;
      } catch (_) {
        // If a "signed in" write fails the next cold start asks for the
        // password again (safe). A failed "signed out" write was already
        // retried inside setSignedIn(false); see the 10-failure path.
        return false;
      }
    });
    _sessionTail = next;
    return next;
  }

  @override
  AuthStage build() {
    Future.microtask(_init);
    return AuthStage.loading;
  }

  Future<void> _init() async {
    // Every launch starts locked: the only stages reachable from here are
    // needsSetup, loggedOut and needsSecondFactor - NEVER unlocked.
    //
    //  * no account                         -> needsSetup
    //  * account + persisted signed-in flag -> needsSecondFactor (PIN/biometric)
    //  * account, no flag (explicit logout, forced re-login after 10 wrong
    //    PINs, or an install that predates this flag) -> loggedOut
    //  * ANY storage error / unreadable or corrupt state -> loggedOut
    try {
      if (!await _store.hasAccount()) {
        state = AuthStage.needsSetup;
        return;
      }
      var resume = await _store.isSignedIn();
      if (resume) {
        // A signed-in flag without a usable PIN record is corrupt: the lock
        // screen could never be passed, so require the password instead.
        final pin = await _store.readPin();
        if (pin == null) {
          resume = false;
        } else {
          FileCrypto.zeroize(pin.hash);
          FileCrypto.zeroize(pin.salt);
        }
      }
      state = resume ? AuthStage.needsSecondFactor : AuthStage.loggedOut;
    } catch (_) {
      state = AuthStage.loggedOut;
    }
  }

  /// Same checks setup() applies; lets the Setup screen validate before it
  /// restores a backup. Returns an error message, or null if valid.
  String? validateSetupInput(String email, String password, String pin) {
    final e = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      return 'Enter a valid email.';
    }
    if (password.length < 10) return 'Password must be at least 10 characters.';
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) return 'PIN must be exactly 6 digits.';
    return null;
  }

  // ---------- one-time provisioning (NOT a public sign-up) ----------
  /// Works only while no account exists. After success it can never run again.
  Future<String?> setup(String email, String password, String pin) async {
    if (state != AuthStage.needsSetup || await _store.hasAccount()) {
      return 'Setup is not available.';
    }
    final problem = validateSetupInput(email, password, pin);
    if (problem != null) return problem;
    final e = email.trim().toLowerCase();

    try {
      final pwSalt = PasswordHasher.newSalt();
      final pinSalt = PasswordHasher.newSalt();
      await _store.saveAccount(
        email: e,
        password:
            StoredSecret(pwSalt, await PasswordHasher.hash(password, pwSalt)),
        pin: StoredSecret(pinSalt, await PasswordHasher.hash(pin, pinSalt)),
        biometricEnabled: await _bio.isAvailable(),
      );
    } catch (_) {
      return _genericError;
    }
    // saveAccount() persisted the signed-in flag together with the account.
    state = AuthStage.unlocked;
    return null;
  }

  // ---------- step 1: email + primary password ----------
  Future<String?> login(String email, String password) => _serial(() async {
        if (state != AuthStage.loggedOut) return 'Not available.';
        try {
          final wait = await _lockoutRemaining('pw');
          if (wait != null) return _tooMany(wait);

          final storedEmail = await _store.readEmail();
          final pw = await _store.readPassword();
          if (storedEmail == null || pw == null) return 'Account not found.';

          // Always hash, so timing doesn't reveal whether the email matched.
          final h = await PasswordHasher.hash(password, pw.salt);
          final ok = PasswordHasher.constantTimeEquals(h, pw.hash) &&
              email.trim().toLowerCase() == storedEmail;
          FileCrypto.zeroize(h);
          FileCrypto.zeroize(pw.hash);
          FileCrypto.zeroize(pw.salt);

          if (state != AuthStage.loggedOut) return 'Not available.';
          if (!ok) {
            await _recordFailure('pw');
            return 'Invalid email or password.';
          }
          await _store.clearFailures('pw');
          // Remember the password sign-in so a later cold start can go
          // straight to the PIN / biometric screen. Never grants unlocked.
          await _persistSignedIn(true);
          if (state != AuthStage.loggedOut) return 'Not available.';
          state = AuthStage.needsSecondFactor;
          return null;
        } catch (_) {
          return _genericError; // never expose storage exceptions
        }
      });

  // ---------- step 2: biometric or PIN ----------
  Future<bool> biometricReady() async {
    try {
      return await _store.biometricEnabled() && await _bio.isAvailable();
    } catch (_) {
      return false; // fail closed: PIN is required
    }
  }

  /// Biometrics never bypass a PIN lockout, never run twice at once, and
  /// every condition is re-checked after the system prompt returns (the user
  /// may have signed out, or the app locked, while it was open).
  Future<bool> unlockWithBiometric() async {
    if (state != AuthStage.needsSecondFactor || _bioInFlight) return false;
    _bioInFlight = true;
    try {
      if (await _lockoutRemaining('pin') != null) return false;
      if (!await biometricReady()) return false;
      if (!await _bio.authenticate()) return false;
      if (state != AuthStage.needsSecondFactor) return false;
      if (await _lockoutRemaining('pin') != null) return false;
      await _store.clearFailures('pin');
      state = AuthStage.unlocked;
      return true;
    } catch (_) {
      return false; // any error: stay locked, PIN still available
    } finally {
      _bioInFlight = false;
    }
  }

  Future<String?> unlockWithPin(String pin) => _serial(() async {
        if (state != AuthStage.needsSecondFactor) return 'Not available.';
        try {
          final wait = await _lockoutRemaining('pin');
          if (wait != null) return _tooMany(wait);

          if (!RegExp(r'^\d{6}$').hasMatch(pin)) return 'Wrong PIN.';
          final stored = await _store.readPin();
          if (stored == null) return 'Account not found.';
          final h = await PasswordHasher.hash(pin, stored.salt);
          final match = PasswordHasher.constantTimeEquals(h, stored.hash);
          FileCrypto.zeroize(h);
          FileCrypto.zeroize(stored.hash);
          FileCrypto.zeroize(stored.salt);

          // The user may have signed out / the app may have locked while the
          // (slow) hash ran; a late "correct" answer must not unlock.
          if (state != AuthStage.needsSecondFactor) return 'Not available.';

          if (match) {
            await _store.clearFailures('pin');
            state = AuthStage.unlocked;
            return null;
          }
          final n = await _recordFailure('pin');
          if (n >= _maxPinFailures) {
            // Forced sign-out must survive a restart: drop the persisted
            // signed-in flag FIRST, then reset the PIN counter. If the flag
            // cannot be cleared the counter is kept, so the persisted lockout
            // still applies after a restart and the next wrong PIN forces the
            // sign-out again.
            if (await _persistSignedIn(false)) {
              try {
                await _store.clearFailures('pin');
              } catch (_) {
                // Counter stays; sign-out below still happens.
              }
            }
            state = AuthStage.loggedOut; // must pass the password step again
            return 'Too many wrong PINs. Please sign in again.';
          }
          return 'Wrong PIN.';
        } catch (_) {
          return _genericError;
        }
      });

  // ---------- change credentials (needs the CURRENT password) ----------
  // Callers hold the serial lock.
  Future<String?> _verifyCurrentPassword(String current) async {
    final wait = await _lockoutRemaining('pw'); // same brute-force limits
    if (wait != null) return _tooMany(wait);
    final pw = await _store.readPassword();
    if (pw == null) return 'Account not found.';
    final h = await PasswordHasher.hash(current, pw.salt);
    final ok = PasswordHasher.constantTimeEquals(h, pw.hash);
    FileCrypto.zeroize(h);
    FileCrypto.zeroize(pw.hash);
    FileCrypto.zeroize(pw.salt);
    if (!ok) {
      await _recordFailure('pw');
      return 'Current password is incorrect.';
    }
    await _store.clearFailures('pw');
    return null;
  }

  Future<String?> changePassword(String current, String next) =>
      _serial(() async {
        if (state != AuthStage.unlocked) return 'Not available.';
        try {
          final err = await _verifyCurrentPassword(current);
          if (err != null) return err;
          if (state != AuthStage.unlocked) return 'Not available.';
          if (next.length < 10) {
            return 'New password must be at least 10 characters.';
          }
          if (next == current) {
            return 'Choose a password different from the current one.';
          }
          final salt = PasswordHasher.newSalt();
          await _store.savePassword(
              StoredSecret(salt, await PasswordHasher.hash(next, salt)));
          return null;
        } catch (_) {
          return _genericError;
        }
      });

  Future<String?> changePin(String currentPassword, String newPin) =>
      _serial(() async {
        if (state != AuthStage.unlocked) return 'Not available.';
        try {
          final err = await _verifyCurrentPassword(currentPassword);
          if (err != null) return err;
          if (state != AuthStage.unlocked) return 'Not available.';
          if (!RegExp(r'^\d{6}$').hasMatch(newPin)) {
            return 'PIN must be exactly 6 digits.';
          }
          final salt = PasswordHasher.newSalt();
          await _store.savePin(
              StoredSecret(salt, await PasswordHasher.hash(newPin, salt)));
          await _store.clearFailures('pin');
          return null;
        } catch (_) {
          return _genericError;
        }
      });

  // ---------- locking ----------
  /// Auto-lock / manual lock: back to the second factor only.
  void lock() {
    if (state != AuthStage.unlocked) return;
    _leaveUnlocked(AuthStage.needsSecondFactor);
  }

  /// Full sign-out: requires email + password again, now and after a restart
  /// (the persisted signed-in flag is cleared).
  void logout() {
    if (state == AuthStage.needsSetup || state == AuthStage.loading) return;
    _leaveUnlocked(AuthStage.loggedOut);
    unawaited(_persistSignedIn(false));
  }

  /// State changes FIRST (so nothing can re-open the vault while locked), then
  /// the encrypted DB provider is invalidated, which closes the database.
  void _leaveUnlocked(AuthStage next) {
    state = next;
    // Phase 6.1.4: zero decrypted buffers and drop decoded photos from RAM.
    SensitiveMemory.wipeOnLock();
    ref.invalidate(databaseProvider);
    // No decrypted cache leftovers may survive a lock.
    unawaited(TempCleaner.sweepAll());
    // Phase 6.1.5: nothing this app copied may stay on the clipboard.
    unawaited(SecureClipboard.instance.clearIfOwned());
  }

  // ---------- brute-force protection ----------
  Future<int> _recordFailure(String scope) async {
    final n = await _store.incrementFailures(scope);
    final cooldown = cooldownFor(n);
    if (cooldown > Duration.zero) {
      await _store.setLockout(scope, _now().add(cooldown));
    }
    return n;
  }

  /// Remaining lockout, or null. If the device clock was moved backwards the
  /// stored expiry can lie far in the future; the remaining time is capped to
  /// the cooldown that the current failure count actually earns (never more
  /// than 15 minutes) and the stored expiry is repaired, so a clock rollback
  /// can neither bypass nor permanently extend a lockout.
  Future<Duration?> _lockoutRemaining(String scope) async {
    final until = await _store.lockoutUntil(scope);
    if (until == null) return null;
    final now = _now();
    var left = until.difference(now);
    if (left <= Duration.zero) return null;

    final n = await _store.failures(scope);
    final earned = n >= _lockoutAfter ? cooldownFor(n) : _maxCooldown;
    final cap = earned > _maxCooldown ? _maxCooldown : earned;
    if (left > cap) {
      left = cap;
      await _store.setLockout(scope, now.add(cap));
    }
    return left;
  }

  String _tooMany(Duration d) =>
      'Too many attempts. Try again in ${d.inSeconds + 1}s.';
}
