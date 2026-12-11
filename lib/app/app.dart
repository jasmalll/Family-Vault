import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/security/auto_lock.dart';
import '../core/security/runtime_security_alert.dart';
import 'router.dart';
import 'theme.dart';
import 'theme_provider.dart';

class VaultApp extends ConsumerWidget {
  const VaultApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Family Vault',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: runtimeAlertMessengerKey,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ref.watch(themeModeProvider),
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) =>
          RuntimeSecurityAlertScope(child: AutoLockScope(child: child!)),
    );
  }
}
