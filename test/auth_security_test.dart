import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:family_vault/core/security/auto_lock.dart';
import 'package:family_vault/core/security/password_hasher.dart';
import 'package:family_vault/features/auth/application/auth_controller.dart';
import 'package:family_vault/features/auth/data/biometric_service.dart';
import 'package:family_vault/features/auth/data/credential_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for the Keystore-backed storage (read/write/delete).
class _MemStorage implements FlutterSecureStorage {
  final map = <String, String>{};
  bool failReads = false;

  @override
  dynamic noSuchMethod(Invocation i) {
    final key = i.namedArguments[#key] as String?;
    if (i.memberName == #read) {
      if (failReads) return Future<String?>.error(StateError('keystore down'));
      return Future<String?>.value(map[key]);
    }
    if (i.memberName == #write) {
      map[key!] = i.namedArguments[#value] as String;
      return Future<void>.value();
    }
    if (i.memberName == #delete) {
      map.remove(key);
      return Future<void>.value();
    }
    return super.noSuchMethod(i);
  }
}

class _FakeBio implements BiometricService {
  bool available = true;
  bool result = true;
  int calls = 0;
  Completer<bool>? gate;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate() async {
    calls++;
    if (gate != null) return gate!.future;
    return result;
  }
}

class _Clock {
  DateTime now = DateTime(2026, 12, 11, 12);
}

const _email = 'owner@example.com';
const _password = 'a-long-password-1';
const _pin = '123456';
const _wrongPin = '654321';

ProviderContainer _boot(_MemStorage s, _FakeBio bio, _Clock clock) {
  final c = ProviderContainer(overrides: [
    credentialStoreProvider.overrideWithValue(CredentialStore(s)),
    biometricServiceProvider.overrideWithValue(bio),
    authClockProvider.overrideWithValue(() => clock.now),
  ]);
  addTearDown(c.dispose);
  c.read(authControllerProvider); // build + start _init
  return c;
}

AuthController _auth(ProviderContainer c) =>
    c.read(authControllerProvider.notifier);
AuthStage _stage(ProviderContainer c) => c.read(authControllerProvider);

/// Fresh install -> setup -> locked at the PIN screen.
Future<ProviderContainer> _provisionedAtLock(
    _MemStorage s, _FakeBio bio, _Clock clock) async {
  final c = _boot(s, bio, clock);
  await pumpEventQueue();
  expect(_stage(c), AuthStage.needsSetup);
  expect(await _auth(c).setup(_email, _password, _pin), isNull);
  expect(_stage(c), AuthStage.unlocked);
  _auth(c).lock();
  expect(_stage(c), AuthStage.needsSecondFactor);
  return c;
}

/// Simulated app restart: new container, same secure storage.
Future<ProviderContainer> _restartToLock(
    _MemStorage s, _FakeBio bio, _Clock clock) async {
  final c = _boot(s, bio, clock);
  await pumpEventQueue();
  expect(_stage(c), AuthStage.loggedOut, reason: 'restart is never unlocked');
  expect(await _auth(c).login(_email, _password), isNull);
  expect(_stage(c), AuthStage.needsSecondFactor);
  return c;
}

void main() {
  setUpAll(() => PasswordHasher.debugIterations = 1000);
  tearDownAll(() => PasswordHasher.debugIterations = PasswordHasher.defaultIterations);

  group('PIN hashing', () {
    test('production work factor is PBKDF2 600k', () {
      expect(PasswordHasher.defaultIterations, 600000);
    });

    test('salts are unique 16-byte random values and change the hash', () async {
      final a = PasswordHasher.newSalt();
      final b = PasswordHasher.newSalt();
      expect(a.length, 16);
      expect(a, isNot(equals(b)));
      final ha = await PasswordHasher.hash(_pin, a);
      final hb = await PasswordHasher.hash(_pin, b);
      expect(PasswordHasher.constantTimeEquals(ha, hb), isFalse);
    });

    test('derivation is unchanged, so existing stored hashes still verify',
        () async {
      final salt = PasswordHasher.newSalt();
      final ref = await Pbkdf2(
              macAlgorithm: Hmac.sha256(), iterations: 1000, bits: 256)
          .deriveKeyFromPassword(password: _pin, nonce: salt);
      final expected = await ref.extractBytes();
      final actual = await PasswordHasher.hash(_pin, salt);
      expect(PasswordHasher.constantTimeEquals(actual, expected), isTrue);
    });

    test('constantTimeEquals compares content and length', () {
      expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(PasswordHasher.constantTimeEquals([1, 2, 3], [9, 2, 3]), isFalse);
      expect(PasswordHasher.constantTimeEquals([1, 2, 3], [1, 2, 9]), isFalse);
      expect(PasswordHasher.constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
      expect(PasswordHasher.constantTimeEquals([], []), isTrue);
    });

    test('no plaintext PIN or password reaches storage', () async {
      final s = _MemStorage();
      await _provisionedAtLock(s, _FakeBio(), _Clock());
      for (final v in s.map.values) {
        expect(v.contains(_pin), isFalse);
        expect(v.contains(_password), isFalse);
      }
    });
  });

  group('PIN verification and lockout', () {
    test('valid PIN unlocks; invalid PIN fails and is counted', () async {
      final s = _MemStorage();
      final c = await _provisionedAtLock(s, _FakeBio(), _Clock());
      expect(await _auth(c).unlockWithPin(_wrongPin), 'Wrong PIN.');
      expect(_stage(c), AuthStage.needsSecondFactor);
      expect(await CredentialStore(s).failures('pin'), 1);
      expect(await _auth(c).unlockWithPin(_pin), isNull);
      expect(_stage(c), AuthStage.unlocked);
    });

    test('success resets failed attempts and lockout state', () async {
      final s = _MemStorage();
      final c = await _provisionedAtLock(s, _FakeBio(), _Clock());
      for (var i = 0; i < 3; i++) {
        await _auth(c).unlockWithPin(_wrongPin);
      }
      expect(await CredentialStore(s).failures('pin'), 3);
      expect(await _auth(c).unlockWithPin(_pin), isNull);
      expect(await CredentialStore(s).failures('pin'), 0);
      expect(await CredentialStore(s).lockoutUntil('pin'), isNull);
    });

    test('lockout starts at the threshold, blocks even the right PIN, and '
        'survives an app restart', () async {
      final s = _MemStorage();
      final clock = _Clock();
      final bio = _FakeBio();
      var c = await _provisionedAtLock(s, bio, clock);
      for (var i = 0; i < 4; i++) {
        expect(await _auth(c).unlockWithPin(_wrongPin), 'Wrong PIN.');
      }
      expect(await CredentialStore(s).lockoutUntil('pin'), isNull);
      expect(await _auth(c).unlockWithPin(_wrongPin), 'Wrong PIN.'); // 5th
      expect(await CredentialStore(s).lockoutUntil('pin'), isNotNull);
      expect(await _auth(c).unlockWithPin(_pin), startsWith('Too many attempts'));

      c = await _restartToLock(s, bio, clock); // force-close + relaunch
      expect(await _auth(c).unlockWithPin(_pin), startsWith('Too many attempts'));
      expect(_stage(c), AuthStage.needsSecondFactor);

      clock.now = clock.now.add(const Duration(seconds: 31));
      expect(await _auth(c).unlockWithPin(_pin), isNull);
      expect(_stage(c), AuthStage.unlocked);
    });

    test('cooldowns are progressive and capped at 15 minutes', () {
      expect(AuthController.cooldownFor(4), Duration.zero);
      expect(AuthController.cooldownFor(5), const Duration(seconds: 30));
      expect(AuthController.cooldownFor(6), const Duration(seconds: 60));
      expect(AuthController.cooldownFor(7), const Duration(seconds: 120));
      expect(AuthController.cooldownFor(50), const Duration(minutes: 15));
    });

    test('rapid concurrent submissions cannot bypass the counter', () async {
      final s = _MemStorage();
      final c = await _provisionedAtLock(s, _FakeBio(), _Clock());
      final results = await Future.wait([
        for (var i = 0; i < 6; i++) _auth(c).unlockWithPin(_wrongPin),
      ]);
      expect(results.where((r) => r == 'Wrong PIN.').length, 5);
      expect(results.where((r) => r!.startsWith('Too many attempts')).length, 1);
      expect(await CredentialStore(s).failures('pin'), 5);
    });

    test('device clock rollback cannot create a permanent lockout', () async {
      final s = _MemStorage();
      final clock = _Clock();
      final c = await _provisionedAtLock(s, _FakeBio(), clock);
      for (var i = 0; i < 5; i++) {
        await _auth(c).unlockWithPin(_wrongPin);
      }
      final rolledBack = clock.now.subtract(const Duration(days: 30));
      clock.now = rolledBack;
      expect(await _auth(c).unlockWithPin(_pin), startsWith('Too many attempts'));
      final until = await CredentialStore(s).lockoutUntil('pin');
      expect(until!.difference(rolledBack) <= const Duration(seconds: 30), isTrue);

      clock.now = rolledBack.add(const Duration(seconds: 31));
      expect(await _auth(c).unlockWithPin(_pin), isNull);
    });

    test('10 wrong PINs force a fresh password sign-in', () async {
      final s = _MemStorage();
      final clock = _Clock();
      final c = await _provisionedAtLock(s, _FakeBio(), clock);
      String? last;
      for (var i = 0; i < 10; i++) {
        clock.now = clock.now.add(const Duration(hours: 1));
        last = await _auth(c).unlockWithPin(_wrongPin);
      }
      expect(last, contains('sign in again'));
      expect(_stage(c), AuthStage.loggedOut);
    });
  });

  group('biometrics', () {
    test('cannot bypass an active PIN lockout', () async {
      final s = _MemStorage();
      final clock = _Clock();
      final bio = _FakeBio();
      final c = await _provisionedAtLock(s, bio, clock);
      for (var i = 0; i < 5; i++) {
        await _auth(c).unlockWithPin(_wrongPin);
      }
      expect(await _auth(c).unlockWithBiometric(), isFalse);
      expect(bio.calls, 0, reason: 'prompt must not even open');
      expect(_stage(c), AuthStage.needsSecondFactor);

      clock.now = clock.now.add(const Duration(seconds: 31));
      expect(await _auth(c).unlockWithBiometric(), isTrue);
      expect(_stage(c), AuthStage.unlocked);
      expect(await CredentialStore(s).failures('pin'), 0);
    });

    test('unavailable or failed biometrics fail closed', () async {
      final s = _MemStorage();
      final bio = _FakeBio();
      final c = await _provisionedAtLock(s, bio, _Clock());
      bio.available = false; // hardware removed / enrolment wiped
      expect(await _auth(c).biometricReady(), isFalse);
      expect(await _auth(c).unlockWithBiometric(), isFalse);
      expect(bio.calls, 0);
      bio.available = true;
      bio.result = false; // cancelled / not recognised
      expect(await _auth(c).unlockWithBiometric(), isFalse);
      expect(_stage(c), AuthStage.needsSecondFactor);
    });

    test('a biometric success that lands after sign-out does not unlock',
        () async {
      final bio = _FakeBio()..gate = Completer<bool>();
      final c = await _provisionedAtLock(_MemStorage(), bio, _Clock());
      final pending = _auth(c).unlockWithBiometric();
      await pumpEventQueue();
      _auth(c).logout();
      bio.gate!.complete(true);
      expect(await pending, isFalse);
      expect(_stage(c), AuthStage.loggedOut);
    });
  });

  group('session', () {
    test('lock() and logout() leave the unlocked stage', () async {
      final s = _MemStorage();
      final c = _boot(s, _FakeBio(), _Clock());
      await pumpEventQueue();
      await _auth(c).setup(_email, _password, _pin);
      expect(_stage(c), AuthStage.unlocked);
      _auth(c).lock();
      expect(_stage(c), AuthStage.needsSecondFactor);
      _auth(c).lock(); // no-op while already locked
      expect(_stage(c), AuthStage.needsSecondFactor);
      expect(await _auth(c).unlockWithPin(_pin), isNull);
      _auth(c).logout();
      expect(_stage(c), AuthStage.loggedOut);
    });

    test('credential changes are refused while locked', () async {
      final c = await _provisionedAtLock(_MemStorage(), _FakeBio(), _Clock());
      expect(await _auth(c).changePin(_password, '111111'), 'Not available.');
      expect(await _auth(c).changePassword(_password, 'another-long-pw'),
          'Not available.');
    });

    test('background timeout decision (monotonic + wall clock, fails closed)', () {
      bool lock(int wall, int mono) => shouldLockAfterBackground(
          wallElapsed: Duration(seconds: wall),
          monotonicElapsed: Duration(seconds: mono));
      expect(lock(5, 5), isFalse);
      expect(lock(29, 29), isFalse);
      expect(lock(30, 30), isTrue);
      expect(lock(5, 45), isTrue, reason: 'wall clock moved forward/frozen');
      expect(lock(-3600, 5), isTrue, reason: 'wall clock rolled back');
    });
  });

  group('storage format and error hygiene', () {
    test('legacy two-key PIN still verifies; changing the PIN upgrades it',
        () async {
      final s = _MemStorage();
      final clock = _Clock();
      final store = CredentialStore(s);
      // Build the exact layout older versions wrote.
      final pwSalt = PasswordHasher.newSalt();
      final pinSalt = PasswordHasher.newSalt();
      await store.saveAccount(
        email: _email,
        password: StoredSecret(pwSalt, await PasswordHasher.hash(_password, pwSalt)),
        pin: StoredSecret(pinSalt, await PasswordHasher.hash(_pin, pinSalt)),
        biometricEnabled: false,
      );
      expect(s.map.containsKey('auth.pin_v2'), isFalse);

      var c = await _restartToLock(s, _FakeBio(), clock);
      expect(await _auth(c).unlockWithPin(_pin), isNull);

      expect(await _auth(c).changePin(_password, '246810'), isNull);
      expect(s.map.containsKey('auth.pin_v2'), isTrue);
      expect(s.map.containsKey('auth.pin_salt'), isFalse);
      expect(s.map.containsKey('auth.pin_hash'), isFalse);

      c = await _restartToLock(s, _FakeBio(), clock);
      expect(await _auth(c).unlockWithPin(_pin), 'Wrong PIN.');
      expect(await _auth(c).unlockWithPin('246810'), isNull);
    });

    test('a malformed combined PIN record fails closed', () async {
      final s = _MemStorage();
      final c = await _provisionedAtLock(s, _FakeBio(), _Clock());
      s.map['auth.pin_v2'] = 'garbage';
      expect(await _auth(c).unlockWithPin(_pin), 'Account not found.');
      expect(_stage(c), AuthStage.needsSecondFactor);
    });

    test('storage failures never leak internals and never unlock', () async {
      final s = _MemStorage();
      final c = await _provisionedAtLock(s, _FakeBio(), _Clock());
      s.failReads = true;
      final err = await _auth(c).unlockWithPin(_pin);
      expect(err, isNotNull);
      expect(err!.contains('keystore'), isFalse);
      expect(err.contains('StateError'), isFalse);
      expect(_stage(c), AuthStage.needsSecondFactor);
      expect(await _auth(c).unlockWithBiometric(), isFalse);
    });
  });
}
