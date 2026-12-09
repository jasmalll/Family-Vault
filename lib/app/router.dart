import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/application/auth_controller.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/auth/presentation/lock_screen.dart';
import '../features/auth/presentation/setup_screen.dart';
import '../features/home/bootstrap_screen.dart';

const _authRoutes = ['/splash', '/setup', '/login', '/lock'];

/// The router follows the auth stage. Protected routes are unreachable unless
/// the stage is `unlocked`. There is no public sign-up route; /setup only
/// exists while the device has no account.
final routerProvider = Provider<GoRouter>((ref) {
  final stage = ValueNotifier<AuthStage>(ref.read(authControllerProvider));
  ref.listen<AuthStage>(authControllerProvider, (_, next) => stage.value = next);
  ref.onDispose(stage.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: stage,
    redirect: (context, state) {
      final loc = state.matchedLocation;
      if (stage.value == AuthStage.unlocked) {
        return _authRoutes.contains(loc) ? '/' : null;
      }
      final target = switch (stage.value) {
        AuthStage.loading => '/splash',
        AuthStage.needsSetup => '/setup',
        AuthStage.loggedOut => '/login',
        AuthStage.needsSecondFactor => '/lock',
        AuthStage.unlocked => '/',
      };
      return loc == target ? null : target;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const BootstrapScreen()),
      GoRoute(
        path: '/splash',
        builder: (_, _) =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      GoRoute(path: '/setup', builder: (_, _) => const SetupScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/lock', builder: (_, _) => const LockScreen()),
    ],
  );
});
