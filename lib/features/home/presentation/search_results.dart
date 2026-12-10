import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/palette.dart';
import '../../../core/database/search_hit.dart';
import '../../../core/database/section_types.dart';
import '../../../shared/models/doc_category.dart';
import '../../../shared/section_icons.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../application/home_providers.dart';
import 'home_widgets.dart';

class SearchResultsView extends ConsumerWidget {
  const SearchResultsView({super.key, required this.query});
  final String query;

  static String _typeLabel(String type) => switch (type) {
        SectionType.member => 'Family member',
        SectionType.bills => 'Bills',
        _ => 'Custom section',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    return ref.watch(searchResultsProvider(query)).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => EmptyState(
            icon: Icons.error_outline,
            title: 'Search failed',
            message: '$e',
          ),
          data: (hits) {
            if (hits.isEmpty) {
              return EmptyState(
                icon: Icons.search_off,
                title: 'No matches',
                message: 'Nothing found for "$query". Try a section name, '
                    'document title or tag.',
              );
            }
            final sections =
                hits.where((h) => h.kind == SearchHitKind.section).toList();
            final docs =
                hits.where((h) => h.kind == SearchHitKind.document).toList();
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                if (sections.isNotEmpty) ...[
                  const SectionHeading('Sections'),
                  for (final h in sections)
                    _tile(
                      context,
                      icon: sectionIcon(h.sectionId, h.sectionIcon),
                      title: h.title,
                      subtitle: _typeLabel(h.sectionType),
                      color: p.textMuted,
                      onTap: () => context.push('/section/${h.sectionId}'),
                    ),
                ],
                if (docs.isNotEmpty) ...[
                  const SectionHeading('Documents'),
                  for (final h in docs)
                    _tile(
                      context,
                      icon: Icons.description_outlined,
                      title: h.title,
                      subtitle:
                          '${h.sectionName} · ${DocCategory.fromKey(h.category ?? '').label}',
                      color: p.textMuted,
                      onTap: () => context.push(
                        h.documentId != null
                            ? '/doc/${h.documentId}'
                            : '/section/${h.sectionId}',
                      ),
                    ),
                ],
              ],
            );
          },
        );
  }

  Widget _tile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: NeuSurface(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        onTap: onTap,
        child: Row(
          children: [
            NeuCircle(icon: icon, size: 42),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: color)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
