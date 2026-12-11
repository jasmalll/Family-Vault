import 'package:flutter/material.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../shared/section_icons.dart';
import '../../../shared/widgets/neu_surface.dart';

String docCountLabel(int n) => '$n document${n == 1 ? '' : 's'}';

class VaultSearchField extends StatelessWidget {
  const VaultSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return NeuSurface(
      radius: 28,
      padding: EdgeInsets.zero,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (_, value, _) => TextField(
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          controller: controller,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search sections, documents, tags',
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close),
                    onPressed: onClear,
                  ),
          ),
        ),
      ),
    );
  }
}

class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Semantics(
      label: docCountLabel(count),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: p.accentSoft,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined, size: 14, color: p.primary),
            const SizedBox(width: 4),
            Text(
              '$count',
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w800, color: p.primary),
            ),
          ],
        ),
      ),
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 14),
      child: Row(
        children: [
          Expanded(
              child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Used for members and custom sections. [menu] adds a more-actions button.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.section,
    required this.count,
    required this.onTap,
    this.menu,
  });

  final Section section;
  final int count;
  final VoidCallback onTap;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    return NeuSurface(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              NeuCircle(icon: sectionIcon(section.id, section.icon)),
              const Spacer(),
              if (menu != null) menu! else CountBadge(count: count),
            ],
          ),
          const Spacer(),
          Text(section.name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium),
          const SizedBox(height: 2),
          Text(docCountLabel(count),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.bodySmall?.copyWith(color: p.textMuted)),
        ],
      ),
    );
  }
}

class BillsCard extends StatelessWidget {
  const BillsCard({
    super.key,
    required this.section,
    required this.unpaidCount,
    required this.subtitle,
    required this.onTap,
    this.alert = false,
  });

  final Section section;
  final int unpaidCount;
  final String subtitle;
  final bool alert; // true when something is overdue
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final accent = alert ? scheme.error : p.primary;
    return NeuSurface(
      onTap: onTap,
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [p.primary, p.primary.withValues(alpha: 0.65)],
              ),
            ),
            child: Icon(sectionIcon(section.id, section.icon),
                color: p.onPrimary, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(section.name, style: t.titleLarge),
                const SizedBox(height: 2),
                Text(subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodySmall?.copyWith(
                        color: alert ? scheme.error : p.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (unpaidCount > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('$unpaidCount',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: accent)),
            ),
          Icon(Icons.chevron_right, color: p.textMuted),
        ],
      ),
    );
  }
}
