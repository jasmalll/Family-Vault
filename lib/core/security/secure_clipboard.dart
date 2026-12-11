import 'dart:async';

import 'package:flutter/services.dart';

/// Phase 6.1.5 - clipboard leakage protection.
///
/// The app itself never copies vault data today (no `Clipboard.setData`, no
/// `SelectableText`). This helper is the ONLY sanctioned way to put sensitive
/// text on the clipboard, so a future "copy" feature cannot leak by accident:
///
///  * Android 13+ (API 33): the clip is flagged `EXTRA_IS_SENSITIVE`, so the
///    system clipboard overlay and clipboard history hide the content.
///  * The clip is cleared automatically after [defaultTimeout].
///  * It is cleared immediately on vault lock / sign-out ([clearIfOwned]) and on
///    app start (a previous process may have been killed with a clip pending).
///
/// Only a clip THIS app put there is ever cleared, so whatever the user copied
/// elsewhere is left alone. All native errors are swallowed: clipboard hygiene
/// must never break locking or start-up. Nothing is logged.
typedef ClearTimerFactory = Timer Function(
    Duration duration, void Function() callback);

class SecureClipboard {
  SecureClipboard({
    MethodChannel? channel,
    ClearTimerFactory? timerFactory,
    this.defaultTimeout = const Duration(seconds: 30),
  })  : _channel = channel ?? const MethodChannel('vault/clipboard'),
        _timerFactory = timerFactory ?? Timer.new;

  /// Shared instance used by the app.
  static final SecureClipboard instance = SecureClipboard();

  final MethodChannel _channel;
  final ClearTimerFactory _timerFactory;
  final Duration defaultTimeout;

  Timer? _timer;
  bool _owned = false;

  /// True while a clip written by this helper may still be on the clipboard.
  bool get ownsClipboard => _owned;

  /// True while an auto-clear is scheduled.
  bool get hasPendingClear => _timer?.isActive ?? false;

  /// Copies [text] flagged as sensitive and schedules an automatic clear.
  /// Returns false if the platform could not do it (nothing is left behind).
  Future<bool> copySensitive(String text, {Duration? timeout}) async {
    _timer?.cancel();
    _timer = null;
    try {
      await _channel.invokeMethod<void>('setSensitive', {'text': text});
    } on MissingPluginException {
      return false; // platform without the native handler
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
    _owned = true;
    _timer = _timerFactory(timeout ?? defaultTimeout, () {
      _timer = null;
      unawaited(clearIfOwned());
    });
    return true;
  }

  /// Clears the clipboard if (and only if) this app put something there.
  /// Safe to call at any time, any number of times; never throws.
  Future<void> clearIfOwned() async {
    _timer?.cancel();
    _timer = null;
    // Do not short-circuit on `_owned`: after a process restart the flag is
    // lost, and the native side recognises its own clip by label.
    try {
      await _channel.invokeMethod<void>('clear');
    } on MissingPluginException {
      // nothing to clear on this platform
    } on PlatformException {
      // clipboard unavailable; nothing more we can do
    } catch (_) {}
    _owned = false;
  }

  /// Cancels the pending auto-clear without touching the clipboard.
  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
