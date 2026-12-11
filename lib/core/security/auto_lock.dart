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

/// Decides, on return to the foreground, whether the background time was long
/// enough to lock. Uses the wall clock AND a monotonic stopwatch, and fails
/// closed: a wall clock that moved backwards (negative elapsed time) locks
/// instead of silently extending the unlocked window.
bool shouldLockAfterBackground({
  required Duration wallElapsed,
  required Duration monotonicElapsed,
  Duration threshold = AutoLockConfig.background,
}) {
  if (wallElapsed.isNegative) return true;
  return wallElapsed >= threshold || monotonicElapsed >= threshold;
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
  Stopwatch? _leftWatch;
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
      _leftWatch = null;
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _leftAt ??= DateTime.now();
      _leftWatch ??= Stopwatch()..start();
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      final watch = _leftWatch;
      _leftAt = null;
      _leftWatch = null;
      if (left != null &&
          shouldLockAfterBackground(
            wallElapsed: DateTime.now().difference(left),
            monotonicElapsed: watch?.elapsed ?? Duration.zero,
          )) {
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
        _leftWatch = null;
        _suspensionLimit = Timer(AutoLockConfig.maxSuspension, () {
          // Never stay unlocked forever behind a stuck picker.
          ref.read(authControllerProvider.notifier).lock();
        });
      } else {
        _leftAt = null;
        _leftWatch = null;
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
