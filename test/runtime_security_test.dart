import 'dart:typed_data';

import 'package:family_vault/core/security/password_hasher.dart';
import 'package:family_vault/core/security/runtime_security.dart';
import 'package:family_vault/core/security/sensitive_memory.dart';
import 'package:family_vault/features/auth/application/auth_controller.dart';
import 'package:family_vault/features/auth/data/biometric_service.dart';
import 'package:family_vault/features/auth/data/credential_store.dart';
import 'package:family_vault/features/documents/application/document_service.dart';
import 'package:family_vault/features/documents/application/documents_providers.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const _fpA =
    'AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99';
final _fpAplain = _fpA.replaceAll(':', '');
final _fpB = '12' * 32;

Map<String, Object?> _cleanNative({
  List<String> signer = const [],
  List<String> expected = const [],
}) =>
    {
      'schemaVersion': 1,
      'rootIndicators': <String>[],
      'hookingIndicators': <String>[],
      'debuggerConnected': false,
      'waitingForDebugger': false,
      'tracerPid': 0,
      'debuggableFlag': false,
      'packageName': 'com.example.family_vault',
      'expectedPackageName': 'com.example.family_vault',
      'signerSha256': signer,
      'expectedSha256': expected,
    };

RuntimeSecurityReport _parse(Map<String, Object?> m, {bool release = true}) =>
    RuntimeSecurityReport.fromNative(m, releaseMode: release);

// ---- minimal in-memory auth harness (mirrors auth_security_test.dart) ----
class _MemStorage implements FlutterSecureStorage {
  final map = <String, String>{};
  @override
  dynamic noSuchMethod(Invocation i) {
    final key = i.namedArguments[#key] as String?;
    if (i.memberName == #read) return Future<String?>.value(map[key]);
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

class _Bio implements BiometricService {
  @override
  Future<bool> isAvailable() async => false;
  @override
  Future<bool> authenticate() async => false;
}

class _FakeImageCache extends ImageCache {
  int clears = 0;
  int liveClears = 0;
  @override
  void clear() {
    clears++;
    super.clear();
  }

  @override
  void clearLiveImages() {
    liveClears++;
    super.clearLiveImages();
  }
}

class _FakeDocService extends DocumentService {
  _FakeDocService(super.ref, this.bytes);
  final Uint8List bytes;
  @override
  Future<Uint8List> decryptDocument({
    required String id,
    required String encPath,
    required String wrappedKey,
  }) async =>
      bytes;
}

Future<ProviderContainer> _unlocked({List<Override> extra = const []}) async {
  final c = ProviderContainer(overrides: [
    credentialStoreProvider.overrideWithValue(CredentialStore(_MemStorage())),
    biometricServiceProvider.overrideWithValue(_Bio()),
    ...extra,
  ]);
  addTearDown(c.dispose);
  c.read(authControllerProvider);
  await pumpEventQueue();
  expect(
    await c
        .read(authControllerProvider.notifier)
        .setup('owner@example.com', 'a-long-password-1', '123456'),
    isNull,
  );
  expect(c.read(authControllerProvider), AuthStage.unlocked);
  return c;
}

bool _allZero(Uint8List b) => b.every((x) => x == 0);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => PasswordHasher.debugIterations = 1000);
  tearDownAll(
      () => PasswordHasher.debugIterations = PasswordHasher.defaultIterations);
  tearDown(() => SensitiveMemory.debugImageCache = null);

  group('SigningFingerprint', () {
    test('normalises colons, case and whitespace', () {
      expect(SigningFingerprint.normalize(_fpA), _fpAplain);
      expect(SigningFingerprint.normalize(' ${_fpAplain.toLowerCase()} \n'),
          _fpAplain);
      expect(SigningFingerprint.normalize('not-a-fingerprint'), isNull);
      expect(SigningFingerprint.normalize('AA:BB'), isNull);
      expect(SigningFingerprint.normalize(null), isNull);
    });

    test('exact match', () {
      expect(
          SigningFingerprint.evaluate(
              runtime: [_fpAplain], expected: [_fpAplain]),
          SignatureStatus.match);
    });

    test('match ignores case and colon formatting on either side', () {
      expect(
          SigningFingerprint.evaluate(
              runtime: [_fpAplain], expected: [_fpA.toLowerCase()]),
          SignatureStatus.match);
      expect(
          SigningFingerprint.evaluate(
              runtime: [_fpA.toLowerCase()], expected: [_fpAplain]),
          SignatureStatus.match);
    });

    test('mismatch is flagged when a fingerprint is configured', () {
      expect(
          SigningFingerprint.evaluate(
              runtime: [_fpAplain], expected: [_fpB]),
          SignatureStatus.mismatch);
    });

    test('unconfigured expected value is "unpinned", never a mismatch', () {
      expect(SigningFingerprint.evaluate(runtime: [_fpAplain], expected: []),
          SignatureStatus.unpinned);
      expect(
          SigningFingerprint.evaluate(runtime: [_fpAplain], expected: ['', ' ']),
          SignatureStatus.unpinned);
      expect(SigningFingerprint.evaluate(runtime: [], expected: []),
          SignatureStatus.unpinned);
    });

    test('configured but unreadable runtime certificate is unverifiable', () {
      expect(SigningFingerprint.evaluate(runtime: [], expected: [_fpB]),
          SignatureStatus.unverifiable);
      expect(
          SigningFingerprint.evaluate(
              runtime: [_fpAplain], expected: ['garbage']),
          SignatureStatus.unverifiable);
    });

    test('several expected values (key rotation): any match passes', () {
      expect(
          SigningFingerprint.evaluate(
              runtime: [_fpAplain], expected: [_fpB, _fpAplain]),
          SignatureStatus.match);
    });
  });

  group('RuntimeSecurityReport', () {
    test('clean, pinned device: no risk, no alert', () {
      final r = _parse(_cleanNative(signer: [_fpAplain], expected: [_fpA]));
      expect(r.rooted, isFalse);
      expect(r.fridaDetected, isFalse);
      expect(r.debuggerAttached, isFalse);
      expect(r.tampered, isFalse);
      expect(r.debuggableBuild, isFalse);
      expect(r.signatureStatus, SignatureStatus.match);
      expect(r.risk, RuntimeRisk.none);
      expect(r.shouldAlert, isFalse);
      expect(r.warnings, isEmpty);
    });

    test('unpinned signature is recorded but never blocks or alerts', () {
      final r = _parse(_cleanNative(signer: [_fpAplain]));
      expect(r.signatureStatus, SignatureStatus.unpinned);
      expect(r.tampered, isFalse);
      expect(r.warnings, contains('unpinned_signature'));
      expect(r.risk, RuntimeRisk.info);
      expect(r.shouldAlert, isFalse);
      expect(r.alertMessage, isNull);
    });

    test('rooted device: warning level, alert only in release', () {
      final m = _cleanNative()
        ..['rootIndicators'] = ['su_binary', 'magisk_artifacts'];
      final rel = _parse(m);
      expect(rel.rooted, isTrue);
      expect(rel.rootIndicators, ['su_binary', 'magisk_artifacts']);
      expect(rel.risk, RuntimeRisk.warning);
      expect(rel.warnings, contains('rooted_device'));
      expect(rel.shouldAlert, isTrue);
      expect(rel.alertMessage, contains('rooted'));
      final dbg = _parse(m, release: false);
      expect(dbg.rooted, isTrue);
      expect(dbg.shouldAlert, isFalse);
    });

    test('Frida detection is critical', () {
      final r = _parse(_cleanNative()
        ..['hookingIndicators'] = ['maps:frida', 'thread:gum-js-loop']);
      expect(r.fridaDetected, isTrue);
      expect(r.hookingDetected, isTrue);
      expect(r.risk, RuntimeRisk.critical);
      expect(r.warnings, contains('frida_detected'));
      expect(r.shouldAlert, isTrue);
    });

    test('Xposed/LSPosed is hooking but not Frida', () {
      final r = _parse(_cleanNative()..['hookingIndicators'] = ['maps:lsposed']);
      expect(r.fridaDetected, isFalse);
      expect(r.hookingDetected, isTrue);
      expect(r.warnings, contains('hooking_framework_detected'));
      expect(r.risk, RuntimeRisk.critical);
    });

    test('debugger attached: critical in release, ignored in debug builds', () {
      for (final key in ['debuggerConnected', 'waitingForDebugger']) {
        final m = _cleanNative()..[key] = true;
        expect(_parse(m).debuggerAttached, isTrue, reason: key);
        expect(_parse(m).risk, RuntimeRisk.critical, reason: key);
      }
      final tracer = _cleanNative()..['tracerPid'] = 4242;
      expect(_parse(tracer).debuggerAttached, isTrue);
      expect(_parse(tracer).shouldAlert, isTrue);

      final dbg = _parse(tracer, release: false);
      expect(dbg.debuggerAttached, isTrue); // still recorded
      expect(dbg.warnings, contains('debugger_attached'));
      expect(dbg.risk, isNot(RuntimeRisk.critical));
      expect(dbg.shouldAlert, isFalse);
    });

    test('debuggable flag matters in release only', () {
      final m = _cleanNative()..['debuggableFlag'] = true;
      expect(_parse(m).debuggableBuild, isTrue);
      expect(_parse(m).risk, RuntimeRisk.critical);
      expect(_parse(m, release: false).shouldAlert, isFalse);
    });

    test('signature mismatch is tampering', () {
      final r = _parse(_cleanNative(signer: [_fpAplain], expected: [_fpB]));
      expect(r.signatureStatus, SignatureStatus.mismatch);
      expect(r.tampered, isTrue);
      expect(r.risk, RuntimeRisk.critical);
      expect(r.warnings, contains('signature_mismatch'));
      expect(r.alertMessage, contains('does not match'));
      expect(r.shouldAlert, isTrue);
      expect(_parse(_cleanNative(signer: [_fpAplain], expected: [_fpB]),
              release: false)
          .shouldAlert, isFalse);
    });

    test('package name mismatch is tampering', () {
      final r = _parse(_cleanNative()..['packageName'] = 'evil.repack');
      expect(r.packageNameMismatch, isTrue);
      expect(r.tampered, isTrue);
      expect(r.warnings, contains('package_name_mismatch'));
    });

    test('pinned but unreadable certificate warns without claiming tampering',
        () {
      final r = _parse(_cleanNative(expected: [_fpB]));
      expect(r.signatureStatus, SignatureStatus.unverifiable);
      expect(r.tampered, isFalse);
      expect(r.risk, RuntimeRisk.warning);
    });

    test('malformed native data never throws and never invents findings', () {
      final r = RuntimeSecurityReport.fromNative({
        'rootIndicators': 'su',
        'hookingIndicators': [1, null, '/data/local/tmp/frida-server'],
        'debuggerConnected': 'yes',
        'tracerPid': 'x',
        'signerSha256': 5,
        'expectedSha256': null,
      }, releaseMode: true);
      expect(r.rooted, isFalse);
      expect(r.hookingDetected, isFalse); // free text / paths are rejected
      expect(r.debuggerAttached, isFalse);
      expect(r.signatureStatus, SignatureStatus.unpinned);
    });

    test('non-map reply -> unavailable (fail-safe, not a threat)', () {
      for (final bad in [null, 'x', 42, <Object?>[]]) {
        final r = RuntimeSecurityReport.fromNative(bad, releaseMode: true);
        expect(r.nativeChecked, isFalse);
        expect(r.warnings, ['native_check_unavailable']);
        expect(r.risk, RuntimeRisk.info);
        expect(r.shouldAlert, isFalse);
      }
    });

    test('toString and alert text never contain fingerprints or indicators', () {
      final r = _parse(_cleanNative(signer: [_fpAplain], expected: [_fpB])
        ..['hookingIndicators'] = ['maps:frida']);
      expect(r.toString(), isNot(contains(_fpAplain)));
      expect(r.toString(), isNot(contains('maps:frida')));
      expect(r.alertMessage, isNot(contains(_fpAplain)));
    });
  });

  group('RuntimeSecurityService fail-safe', () {
    const channel = MethodChannel(RuntimeSecurityService.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('returns the parsed native report', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'check');
        return _cleanNative()..['rootIndicators'] = ['su_binary'];
      });
      final r = await RuntimeSecurityService(releaseMode: true).check();
      expect(r.nativeChecked, isTrue);
      expect(r.rooted, isTrue);
    });

    test('PlatformException -> unavailable report, no throw', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'check_failed');
      });
      final r = await RuntimeSecurityService(releaseMode: true).check();
      expect(r.nativeChecked, isFalse);
      expect(r.shouldAlert, isFalse);
      expect(r.tampered, isFalse);
    });

    test('MissingPluginException (no native handler) -> unavailable', () async {
      messenger.setMockMethodCallHandler(channel, null);
      final r = await RuntimeSecurityService(releaseMode: true).check();
      expect(r.nativeChecked, isFalse);
      expect(r.warnings, ['native_check_unavailable']);
    });

    test('garbage reply -> unavailable', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => 'nope');
      final r = await RuntimeSecurityService(releaseMode: true).check();
      expect(r.nativeChecked, isFalse);
    });
  });

  group('Sensitive memory cleanup', () {
    test('discard zeroes and untracks a buffer', () {
      final b = Uint8List.fromList([1, 2, 3, 4]);
      SensitiveMemory.track(b);
      expect(SensitiveMemory.trackedCount, greaterThanOrEqualTo(1));
      SensitiveMemory.discard(b);
      expect(_allZero(b), isTrue);
      SensitiveMemory.discard(b); // idempotent
      SensitiveMemory.discard(null);
    });

    test('clearImageCache clears the cache and live images', () {
      final cache = _FakeImageCache();
      SensitiveMemory.debugImageCache = cache;
      SensitiveMemory.clearImageCache();
      expect(cache.clears, 1);
      expect(cache.liveClears, 1);
    });

    test('lock zeroes tracked buffers and clears the image cache', () async {
      final cache = _FakeImageCache();
      SensitiveMemory.debugImageCache = cache;
      final c = await _unlocked();
      final doc = SensitiveMemory.track(Uint8List.fromList(List.filled(64, 7)));
      final thumb = SensitiveMemory.track(Uint8List.fromList(List.filled(16, 9)));
      c.read(authControllerProvider.notifier).lock();
      expect(c.read(authControllerProvider), AuthStage.needsSecondFactor);
      expect(_allZero(doc), isTrue);
      expect(_allZero(thumb), isTrue);
      expect(cache.clears, greaterThanOrEqualTo(1));
      expect(cache.liveClears, greaterThanOrEqualTo(1));
    });

    test('logout zeroes tracked buffers and clears the image cache', () async {
      final cache = _FakeImageCache();
      SensitiveMemory.debugImageCache = cache;
      final c = await _unlocked();
      final doc = SensitiveMemory.track(Uint8List.fromList(List.filled(64, 7)));
      c.read(authControllerProvider.notifier).logout();
      expect(c.read(authControllerProvider), AuthStage.loggedOut);
      expect(_allZero(doc), isTrue);
      expect(cache.clears, greaterThanOrEqualTo(1));
    });

    test('decrypted document bytes are zeroed when the vault locks', () async {
      final plain = Uint8List.fromList(List.filled(128, 0x5A));
      final c = await _unlocked(extra: [
        documentServiceProvider
            .overrideWith((ref) => _FakeDocService(ref, plain)),
      ]);
      const key = (id: 'd1', encPath: 'x.enc', wrappedKey: 'k');
      final sub = c.listen(documentBytesProvider(key), (_, _) {});
      final loaded = await c.read(documentBytesProvider(key).future);
      expect(identical(loaded, plain), isTrue);
      expect(plain.any((b) => b != 0), isTrue, reason: 'plaintext while open');

      c.read(authControllerProvider.notifier).lock();
      await pumpEventQueue();
      expect(_allZero(plain), isTrue, reason: 'zeroed once the vault locked');
      sub.close();
    });

    test('decrypted document bytes are zeroed when the viewer closes',
        () async {
      final plain = Uint8List.fromList(List.filled(128, 0x5A));
      final c = await _unlocked(extra: [
        documentServiceProvider
            .overrideWith((ref) => _FakeDocService(ref, plain)),
      ]);
      const key = (id: 'd2', encPath: 'x.enc', wrappedKey: 'k');
      final sub = c.listen(documentBytesProvider(key), (_, _) {});
      await c.read(documentBytesProvider(key).future);
      expect(plain.any((b) => b != 0), isTrue);

      sub.close(); // viewer left the screen -> autoDispose
      await pumpEventQueue();
      expect(_allZero(plain), isTrue);
    });
  });
}
