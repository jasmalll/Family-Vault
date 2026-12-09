import 'package:flutter/services.dart';

/// Toggles Android FLAG_SECURE (see MainActivity.kt).
///
/// FLAG_SECURE only exists on Android. On other platforms (iOS, desktop) the
/// channel has no handler, so the call is treated as a no-op instead of
/// crashing app start-up.
class SecureScreen {
  static const _channel = MethodChannel('vault/secure_screen');

  static Future<void> enable() => _invoke('enable');
  static Future<void> disable() => _invoke('disable');

  static Future<void> _invoke(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Platform without FLAG_SECURE support.
    }
  }
}
