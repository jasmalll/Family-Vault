import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/theme_provider.dart';
import 'core/security/secure_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterCryptography.enable(); // native crypto: keeps PBKDF2 fast
  await SecureScreen.enable();
  final savedTheme = await ThemeStore().read();
  runApp(
    ProviderScope(
      overrides: [initialThemeModeProvider.overrideWithValue(savedTheme)],
      child: const VaultApp(),
    ),
  );
}
