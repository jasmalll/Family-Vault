import 'package:flutter/material.dart';

import '../../app/palette.dart';

/// Soft raised surface: dual shadows (highlight top-left, shadow bottom-right)
/// plus a hairline border. Tuned separately for light and dark mode.
class NeuSurface extends StatelessWidget {
  const NeuSurface({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.onLongPress,
    this.color,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final shape = BorderRadius.circular(radius);
    return Container(
      decoration: BoxDecoration(
        color: color ?? p.card,
        borderRadius: shape,
        border: Border.all(color: p.border),
        boxShadow: [
          BoxShadow(color: p.shadow, blurRadius: 14, offset: const Offset(5, 5)),
          BoxShadow(
              color: p.highlight, blurRadius: 14, offset: const Offset(-5, -5)),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Round raised badge used for avatars and icon holders.
class NeuCircle extends StatelessWidget {
  const NeuCircle({super.key, required this.icon, this.size = 52, this.color});

  final IconData icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: p.card,
        border: Border.all(color: p.border),
        boxShadow: [
          BoxShadow(color: p.shadow, blurRadius: 8, offset: const Offset(3, 3)),
          BoxShadow(
              color: p.highlight, blurRadius: 8, offset: const Offset(-3, -3)),
        ],
      ),
      child: Icon(icon, size: size * 0.5, color: color ?? p.primary),
    );
  }
}
