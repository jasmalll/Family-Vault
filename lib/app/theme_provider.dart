import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists the theme choice in the already-installed secure storage (no new
/// packages). It lives outside the encrypted DB on purpose: the theme must be
/// known BEFORE login, while the DB only opens after unlock.
class ThemeStore {
  ThemeStore([FlutterSecureStorage? s]) : _s = s ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;
  static const _key = 'pref.theme_mode';

  Future<ThemeMode> read() async {
    try {
      return switch (await _s.read(key: _key)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      return ThemeMode.system;
    }
  }

  Future<void> write(ThemeMode mode) async {
    try {
      await _s.write(key: _key, value: mode.name);
    } catch (_) {
      // Preference only; failing to save must never break the app.
    }
  }
}

/// Overridden in main() with the saved value, so the first frame already
/// uses the right theme (no flash).
final initialThemeModeProvider = Provider<ThemeMode>((_) => ThemeMode.system);

final themeStoreProvider = Provider<ThemeStore>((_) => ThemeStore());

final themeModeProvider =
    NotifierProvider<ThemeModeController, ThemeMode>(ThemeModeController.new);

class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ref.read(initialThemeModeProvider);

  Future<void> setMode(ThemeMode mode) async {
    state = mode;
    await ref.read(themeStoreProvider).write(mode);
  }
}
