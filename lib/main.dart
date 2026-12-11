import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/theme_provider.dart';
import 'core/security/secure_clipboard.dart';
import 'core/security/secure_screen.dart';
import 'core/storage/temp_cleaner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterCryptography.enable(); // native crypto: keeps PBKDF2 fast
  await SecureScreen.enable();
  // Phase 6.1.5: drop any sensitive clip a previous process left behind.
  await SecureClipboard.instance.clearIfOwned();
  // Cold start: remove any plaintext left in the cache by a crash or kill.
  await TempCleaner.sweepAll();
  final savedTheme = await ThemeStore().read();
  runApp(
    ProviderScope(
      overrides: [initialThemeModeProvider.overrideWithValue(savedTheme)],
      child: const VaultApp(),
    ),
  );
}
