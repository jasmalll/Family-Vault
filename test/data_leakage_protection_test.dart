import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:family_vault/core/security/secure_clipboard.dart';
import 'package:family_vault/core/storage/temp_cleaner.dart';
import 'package:family_vault/core/storage/temp_file_cleaner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TempFileCleaner', () {
    late Directory root;
    late Directory cache;
    late Directory support;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('fv_leak_test_');
      cache = await Directory(p.join(root.path, 'cache')).create();
      support = await Directory(p.join(root.path, 'support')).create();
      TempFileCleaner.tempDirProvider = () async => cache;
      TempFileCleaner.protectedDirsProvider = () async => [support];
    });

    tearDown(() async {
      TempFileCleaner.resetForTesting();
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('sweepAll removes cache files and nested directories only', () async {
      await File(p.join(cache.path, 'a.pdf')).writeAsBytes([1, 2, 3]);
      final sub = await Directory(p.join(cache.path, 'picked', 'deep'))
          .create(recursive: true);
      await File(p.join(sub.path, 'b.jpg')).writeAsBytes([4, 5, 6]);
      final vaultDb = File(p.join(support.path, 'vault.db'));
      await vaultDb.writeAsBytes([9, 9, 9]);
      final encDir =
          await Directory(p.join(support.path, 'documents')).create();
      final enc = File(p.join(encDir.path, 'x.enc'))..writeAsBytesSync([7, 7]);

      final removed = await TempFileCleaner.sweepAll();

      expect(removed, 2);
      expect(cache.listSync(), isEmpty);
      expect(await vaultDb.readAsBytes(), [9, 9, 9]);
      expect(await enc.readAsBytes(), [7, 7]);
    });

    test('sweepAll skips an entry that contains a protected directory',
        () async {
      final nested = await Directory(p.join(cache.path, 'keep')).create();
      TempFileCleaner.protectedDirsProvider = () async => [nested];
      final inside = File(p.join(nested.path, 'vault.db'))
        ..writeAsBytesSync([1]);
      final other = File(p.join(cache.path, 'scratch.tmp'))
        ..writeAsBytesSync([2]);

      await TempFileCleaner.sweepAll();

      expect(await inside.exists(), isTrue);
      expect(await other.exists(), isFalse);
    });

    test('refuses to sweep when the temp dir is a protected dir', () async {
      TempFileCleaner.protectedDirsProvider = () async => [cache];
      final f = File(p.join(cache.path, 'important.bin'))
        ..writeAsBytesSync([1]);

      expect(await TempFileCleaner.sweepAll(), 0);
      expect(await f.exists(), isTrue);
    });

    test('sweepAll tolerates a missing temp directory', () async {
      await cache.delete(recursive: true);
      expect(await TempFileCleaner.sweepAll(), 0);
    });

    test('sweepSince only removes entries touched since the cutoff', () async {
      final f = File(p.join(cache.path, 'new.tmp'))..writeAsBytesSync([1]);

      final future = DateTime.now().add(const Duration(minutes: 5));
      expect(await TempFileCleaner.sweepSince(future), 0);
      expect(await f.exists(), isTrue);

      final past = DateTime.now().subtract(const Duration(minutes: 5));
      expect(await TempFileCleaner.sweepSince(past), 1);
      expect(await f.exists(), isFalse);
    });

    test('zeroOverwrite replaces content with zeros, same length', () async {
      final f = File(p.join(cache.path, 'secret.bin'));
      await f.writeAsBytes(List<int>.generate(200000, (i) => (i % 250) + 1));

      await TempFileCleaner.zeroOverwrite(f);

      final bytes = await f.readAsBytes();
      expect(bytes.length, 200000);
      expect(bytes.every((b) => b == 0), isTrue);
    });

    test('secureDelete removes existing files and ignores missing ones',
        () async {
      final f = File(p.join(cache.path, 'doc.pdf'))..writeAsBytesSync([1, 2]);
      expect(await TempFileCleaner.secureDelete(f), isTrue);
      expect(await f.exists(), isFalse);

      expect(await TempFileCleaner.secureDelete(f), isTrue); // already gone
      expect(
        await TempFileCleaner.secureDelete(
            File(p.join(cache.path, 'never_existed'))),
        isTrue,
      );
    });

    test('secureDelete handles empty and oversized files', () async {
      final empty = File(p.join(cache.path, 'empty'))..writeAsBytesSync([]);
      expect(await TempFileCleaner.secureDelete(empty), isTrue);

      final big = File(p.join(cache.path, 'big.bin'));
      final raf = await big.open(mode: FileMode.write);
      await raf.writeFrom(Uint8List(1024 * 1024));
      await raf.setPosition(TempFileCleaner.maxOverwriteBytes + 1);
      await raf.writeByte(1);
      await raf.close();
      expect(await big.length(), greaterThan(TempFileCleaner.maxOverwriteBytes));
      expect(await TempFileCleaner.secureDelete(big), isTrue);
      expect(await big.exists(), isFalse);
    });

    test('deleteIfTemp only deletes inside the temp dir', () async {
      final tmpFile = File(p.join(cache.path, 'picked.jpg'))
        ..writeAsBytesSync([1]);
      final original = File(p.join(root.path, 'Downloads_original.jpg'))
        ..writeAsBytesSync([2]);
      final vaultDb = File(p.join(support.path, 'vault.db'))
        ..writeAsBytesSync([3]);

      await TempFileCleaner.deleteIfTemp(tmpFile.path);
      await TempFileCleaner.deleteIfTemp(original.path);
      await TempFileCleaner.deleteIfTemp(vaultDb.path);
      await TempFileCleaner.deleteIfTemp(null);
      await TempFileCleaner.deleteIfTemp(p.join(cache.path, 'missing.jpg'));

      expect(await tmpFile.exists(), isFalse);
      expect(await original.exists(), isTrue);
      expect(await vaultDb.exists(), isTrue);
    });

    test('TempCleaner (legacy API) delegates to the secure cleaner', () async {
      final f = File(p.join(cache.path, 'x.tmp'))..writeAsBytesSync([1]);
      await TempCleaner.deleteIfTemp(f.path);
      expect(await f.exists(), isFalse);

      File(p.join(cache.path, 'y.tmp')).writeAsBytesSync([1]);
      await TempCleaner.sweepSince(
          DateTime.now().subtract(const Duration(minutes: 1)));
      expect(cache.listSync(), isEmpty);

      File(p.join(cache.path, 'z.tmp')).writeAsBytesSync([1]);
      await TempCleaner.sweepAll();
      expect(cache.listSync(), isEmpty);
    });
  });

  group('cleanup hooks without a platform', () {
    test('startup / lock / logout cleanup never throws', () async {
      // Default providers need path_provider, which has no handler in unit
      // tests. The hooks must swallow that instead of crashing start-up/lock.
      TempFileCleaner.resetForTesting();
      await TempCleaner.sweepAll();
      await TempCleaner.sweepSince(DateTime.now());
      await TempCleaner.deleteIfTemp('/does/not/exist');
      await SecureClipboard.instance.clearIfOwned();
    });
  });

  group('SecureClipboard', () {
    const channel = MethodChannel('vault/clipboard');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    late List<MethodCall> calls;
    late List<Timer> fakeTimers;
    Duration? scheduledFor;
    void Function()? scheduledCallback;

    SecureClipboard build({Duration? timeout}) => SecureClipboard(
          channel: channel,
          defaultTimeout: timeout ?? const Duration(seconds: 30),
          timerFactory: (d, cb) {
            scheduledFor = d;
            scheduledCallback = cb;
            final t = Timer(const Duration(days: 1), () {});
            fakeTimers.add(t);
            return t;
          },
        );

    setUp(() {
      calls = [];
      fakeTimers = [];
      scheduledFor = null;
      scheduledCallback = null;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      for (final t in fakeTimers) {
        t.cancel();
      }
    });

    test('copySensitive writes natively and schedules an auto-clear', () async {
      final cb = build();
      expect(await cb.copySensitive('secret-value'), isTrue);

      expect(calls.single.method, 'setSensitive');
      expect((calls.single.arguments as Map)['text'], 'secret-value');
      expect(cb.ownsClipboard, isTrue);
      expect(cb.hasPendingClear, isTrue);
      expect(scheduledFor, const Duration(seconds: 30));
    });

    test('a custom timeout is honoured', () async {
      final cb = build();
      await cb.copySensitive('x', timeout: const Duration(seconds: 45));
      expect(scheduledFor, const Duration(seconds: 45));
    });

    test('the scheduled timer clears the clipboard', () async {
      final cb = build();
      await cb.copySensitive('secret-value');
      calls.clear();

      scheduledCallback!();
      await Future<void>.delayed(Duration.zero);

      expect(calls.single.method, 'clear');
      expect(cb.ownsClipboard, isFalse);
      expect(cb.hasPendingClear, isFalse);
    });

    test('clearIfOwned (lock / logout) clears immediately and cancels the timer',
        () async {
      final cb = build();
      await cb.copySensitive('secret-value');
      calls.clear();

      await cb.clearIfOwned();

      expect(calls.single.method, 'clear');
      expect(cb.ownsClipboard, isFalse);
      expect(cb.hasPendingClear, isFalse);
    });

    test('a second copy replaces the pending timer', () async {
      final cb = build();
      await cb.copySensitive('one');
      final first = fakeTimers.single;
      await cb.copySensitive('two');

      expect(first.isActive, isFalse);
      expect(fakeTimers.length, 2);
      expect(cb.hasPendingClear, isTrue);
    });

    test('MissingPluginException is handled', () async {
      messenger.setMockMethodCallHandler(channel, null);
      final cb = build();

      expect(await cb.copySensitive('x'), isFalse);
      expect(cb.ownsClipboard, isFalse);
      expect(cb.hasPendingClear, isFalse);
      await cb.clearIfOwned(); // must not throw
    });

    test('PlatformException is handled', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'clipboard_failed');
      });
      final cb = build();

      expect(await cb.copySensitive('x'), isFalse);
      expect(cb.hasPendingClear, isFalse);
      await cb.clearIfOwned(); // must not throw
      expect(cb.ownsClipboard, isFalse);
    });

    test('dispose cancels the pending clear without touching the clipboard',
        () async {
      final cb = build();
      await cb.copySensitive('x');
      calls.clear();

      cb.dispose();

      expect(cb.hasPendingClear, isFalse);
      expect(calls, isEmpty);
    });
  });
}
