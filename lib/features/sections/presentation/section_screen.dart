import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/section_types.dart';
import '../../../shared/models/doc_category.dart';
import '../../../shared/section_icons.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../../home/application/home_providers.dart';
import '../../home/presentation/home_widgets.dart';
import '../../home/sections_provider.dart';
import 'section_dialogs.dart';

/// Phase 3 shell: shows the categories and an empty state.
/// Phase 4 plugs document import / lists / viewer into this screen.
class SectionScreen extends ConsumerWidget {
  const SectionScreen({super.key, required this.sectionId});
  final String sectionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(sectionsProvider);
    final section = async.value?.where((s) => s.id == sectionId).firstOrNull;

    if (section == null) {
      return Scaffold(
        appBar: AppBar(scrolledUnderElevation: 0),
        body: async.isLoading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyState(
                icon: Icons.folder_off_outlined,
                title: 'Section not found',
                message: 'It may have been deleted.',
              ),
      );
    }

    final isCustom = section.type == SectionType.custom;
    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: Text(section.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (isCustom)
            PopupMenuButton<String>(
              tooltip: 'Section options',
              onSelected: (v) async {
                if (v == 'edit') {
                  await showEditSectionDialog(context, ref, section);
                } else if (v == 'delete') {
                  final deleted = await confirmDeleteSection(context, ref, section);
                  if (deleted && context.mounted && context.canPop()) {
                    context.pop();
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Rename / change icon')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
        ],
      ),
      body: section.type == SectionType.bills
          ? const EmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'Bills',
              message: 'Add bills with amounts, due dates and paid status. '
                  'The bills tracker arrives in a later phase.',
            )
          : _CategoryBody(section: section),
      floatingActionButton: section.type == SectionType.bills
          ? null
          : FloatingActionButton.extended(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                    content: Text('Document import arrives in Phase 4.')),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add document'),
            ),
    );
  }
}

class _CategoryBody extends ConsumerWidget {
  const _CategoryBody({required this.section});
  final Section section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    final counts = ref.watch(categoryCountsProvider(section.id)).value ?? const {};
    final total = counts.values.fold<int>(0, (a, b) => a + b);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
      children: [
        NeuSurface(
          child: Row(
            children: [
              NeuCircle(
                  icon: sectionIcon(section.id, section.icon), size: 60),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(section.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge),
                    Text(docCountLabel(total),
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(color: p.textMuted)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const SectionHeading('Categories'),
        GridView(
          shrinkWrap: true,
          clipBehavior: Clip.none,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 18,
            crossAxisSpacing: 18,
            mainAxisExtent: 124,
          ),
          children: [
            for (final c in DocCategory.values)
              NeuSurface(
                onTap: () =>
                    context.push('/section/${section.id}/category/${c.key}'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(c.icon, color: p.primary, size: 28),
                    const Spacer(),
                    Text(c.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall),
                    Text(docCountLabel(counts[c.key] ?? 0),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: p.textMuted)),
                  ],
                ),
              ),
          ],
        ),
        if (total == 0) ...[
          const SizedBox(height: 28),
          const SizedBox(
            height: 240,
            child: EmptyState(
              icon: Icons.upload_file_outlined,
              title: 'No documents yet',
              message: 'Documents you import will be encrypted and filed '
                  'here by category.',
            ),
          ),
        ],
      ],
    );
  }
}
