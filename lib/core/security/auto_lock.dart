import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/application/auth_controller.dart';

/// Tune these two values to taste.
class AutoLockConfig {
  /// Lock if the app was in the background at least this long.
  static const background = Duration(seconds: 30);

  /// Lock after this long without touching the screen.
  static const idle = Duration(minutes: 3);
}

/// Wrap the whole app. Locks on background timeout and on inactivity.
class AutoLockScope extends ConsumerStatefulWidget {
  const AutoLockScope({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<AutoLockScope> createState() => _AutoLockScopeState();
}

class _AutoLockScopeState extends ConsumerState<AutoLockScope>
    with WidgetsBindingObserver {
  DateTime? _leftAt;
  Timer? _idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idle?.cancel();
    super.dispose();
  }

  bool get _unlocked =>
      ref.read(authControllerProvider) == AuthStage.unlocked;

  void _resetIdle() {
    _idle?.cancel();
    if (!_unlocked) return;
    _idle = Timer(AutoLockConfig.idle,
        () => ref.read(authControllerProvider.notifier).lock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_unlocked) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      _leftAt = null;
      if (left != null &&
          DateTime.now().difference(left) >= AutoLockConfig.background) {
        ref.read(authControllerProvider.notifier).lock();
      } else {
        _resetIdle();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (_, next) {
      if (next == AuthStage.unlocked) {
        _resetIdle();
      } else {
        _idle?.cancel();
      }
    });
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _resetIdle(),
      child: widget.child,
    );
  }
}
