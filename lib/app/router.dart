import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/application/auth_controller.dart';
import '../features/auth/presentation/lock_screen.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/auth/presentation/setup_screen.dart';
import '../features/bills/presentation/bills_screen.dart';
import '../features/documents/presentation/document_viewer_screen.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/sections/presentation/section_screen.dart';
import '../features/settings/presentation/settings_screen.dart';

const _authRoutes = ['/splash', '/setup', '/login', '/lock'];

final _rootNavigatorKey = GlobalKey<NavigatorState>();

/// The router follows the auth stage. Protected routes are unreachable unless
/// the stage is `unlocked`. There is no public sign-up route; /setup only
/// exists while the device has no account.
final routerProvider = Provider<GoRouter>((ref) {
  final stage = ValueNotifier<AuthStage>(ref.read(authControllerProvider));
  ref.listen<AuthStage>(authControllerProvider, (_, next) {
    stage.value = next;
    if (next != AuthStage.unlocked) {
      // Close any open dialog, menu or sheet so nothing stays on screen
      // above the lock screen. Page routes are left to the redirect below.
      _rootNavigatorKey.currentState?.popUntil((r) => r is! PopupRoute);
    }
  });
  ref.onDispose(stage.dispose);

  return GoRouter(
    navigatorKey: _rootNavigatorKey,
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
      GoRoute(
        path: '/',
        builder: (_, _) => const HomeScreen(),
        routes: [
          GoRoute(
            path: 'section/:id',
            builder: (_, state) =>
                SectionScreen(sectionId: state.pathParameters['id']!),
          ),
          GoRoute(path: 'bills', builder: (_, _) => const BillsScreen()),
          GoRoute(path: 'settings', builder: (_, _) => const SettingsScreen()),
          GoRoute(
            path: 'doc/:id',
            builder: (_, state) =>
                DocumentViewerScreen(documentId: state.pathParameters['id']!),
          ),
        ],
      ),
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
