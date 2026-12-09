import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme_provider.dart';

/// App-bar button: choose System / Light / Dark. The choice is persisted.
class ThemeMenuButton extends ConsumerWidget {
  const ThemeMenuButton({super.key});

  static IconData _icon(ThemeMode m) => switch (m) {
        ThemeMode.system => Icons.brightness_auto_outlined,
        ThemeMode.light => Icons.light_mode_outlined,
        ThemeMode.dark => Icons.dark_mode_outlined,
      };

  static String _label(ThemeMode m) => switch (m) {
        ThemeMode.system => 'System',
        ThemeMode.light => 'Light',
        ThemeMode.dark => 'Dark',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    return PopupMenuButton<ThemeMode>(
      tooltip: 'Theme',
      icon: Icon(_icon(mode)),
      onSelected: (m) => ref.read(themeModeProvider.notifier).setMode(m),
      itemBuilder: (_) => [
        for (final m in ThemeMode.values)
          CheckedPopupMenuItem<ThemeMode>(
            value: m,
            checked: m == mode,
            child: Text(_label(m)),
          ),
      ],
    );
  }
}
