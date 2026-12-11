import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/application/auth_controller.dart';
import 'runtime_security.dart';

final runtimeSecurityServiceProvider =
    Provider<RuntimeSecurityService>((_) => RuntimeSecurityService());

/// Latest runtime report. Re-evaluated on every lock / unlock / sign-in
/// transition, so a hook attached after launch is noticed the next time the vault
/// changes state. The native call is a few file reads and is safe to repeat.
final runtimeSecurityProvider = FutureProvider<RuntimeSecurityReport>((ref) {
  ref.watch(authControllerProvider);
  return ref.read(runtimeSecurityServiceProvider).check();
});

/// Lets the notice be shown without touching any screen's layout.
final runtimeAlertMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Shows ONE dismissible, floating snackbar per distinct finding per session, in
/// release builds only. It never blocks input, locks, exits or deletes anything.
class RuntimeSecurityAlertScope extends ConsumerStatefulWidget {
  const RuntimeSecurityAlertScope({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<RuntimeSecurityAlertScope> createState() =>
      _RuntimeSecurityAlertScopeState();
}

class _RuntimeSecurityAlertScopeState
    extends ConsumerState<RuntimeSecurityAlertScope> {
  String? _shownKey;

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<RuntimeSecurityReport>>(runtimeSecurityProvider,
        (_, next) {
      final report = next.value;
      final message = report?.alertMessage;
      if (report == null || message == null) return;
      if (report.alertKey == _shownKey) return;
      final messenger = runtimeAlertMessengerKey.currentState;
      if (messenger == null) return;
      _shownKey = report.alertKey;
      messenger.showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 12),
        showCloseIcon: true,
      ));
    });
    return widget.child;
  }
}
