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

  /// Safety net: a suspension (picker/camera) can never last longer than this.
  static const maxSuspension = Duration(minutes: 10);
}

/// Lets a feature pause auto-lock while it hands control to another activity
/// (file picker, camera). Counted, so overlapping uses are safe.
class AutoLockSuspender extends Notifier<int> {
  @override
  int build() => 0;

  void acquire() => state = state + 1;
  void release() => state = state > 0 ? state - 1 : 0;
}

final autoLockSuspenderProvider =
    NotifierProvider<AutoLockSuspender, int>(AutoLockSuspender.new);

/// Runs [body] with background auto-lock suspended, and ALWAYS restores it.
Future<T> withAutoLockSuspended<T>(
  WidgetRef ref,
  Future<T> Function() body,
) async {
  final suspender = ref.read(autoLockSuspenderProvider.notifier);
  suspender.acquire();
  try {
    return await body();
  } finally {
    suspender.release();
  }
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
  Timer? _suspensionLimit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idle?.cancel();
    _suspensionLimit?.cancel();
    super.dispose();
  }

  bool get _unlocked =>
      ref.read(authControllerProvider) == AuthStage.unlocked;

  bool get _suspended => ref.read(autoLockSuspenderProvider) > 0;

  void _resetIdle() {
    _idle?.cancel();
    if (!_unlocked || _suspended) return;
    _idle = Timer(AutoLockConfig.idle,
        () => ref.read(authControllerProvider.notifier).lock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_unlocked) return;
    if (_suspended) {
      // Picker/camera is open: do not start the background timer.
      _leftAt = null;
      return;
    }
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
    ref.listen<int>(autoLockSuspenderProvider, (_, count) {
      _suspensionLimit?.cancel();
      if (count > 0) {
        _idle?.cancel();
        _leftAt = null;
        _suspensionLimit = Timer(AutoLockConfig.maxSuspension, () {
          // Never stay unlocked forever behind a stuck picker.
          ref.read(authControllerProvider.notifier).lock();
        });
      } else {
        _leftAt = null;
        _resetIdle();
      }
    });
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
