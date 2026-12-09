import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/application/auth_controller.dart';
import 'sections_provider.dart';

/// Temporary home. Replaced by the real home screen in Phase 3.
/// The encrypted DB only opens here, i.e. only after both auth steps pass.
class BootstrapScreen extends ConsumerWidget {
  const BootstrapScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref.watch(sectionsProvider);
    final auth = ref.read(authControllerProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Family Vault'),
        actions: [
          IconButton(
              tooltip: 'Lock now',
              icon: const Icon(Icons.lock),
              onPressed: auth.lock),
          IconButton(
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
              onPressed: auth.logout),
        ],
      ),
      body: sections.when(
        data: (list) => ListView(
          children: [
            for (final s in list)
              ListTile(title: Text(s.name), subtitle: Text(s.type)),
          ],
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('DB error: $e')),
      ),
    );
  }
}
