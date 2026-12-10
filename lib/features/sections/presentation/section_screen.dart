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
import '../../bills/presentation/bills_screen.dart';
import '../../documents/application/documents_providers.dart';
import '../../documents/presentation/document_actions.dart';
import '../../documents/presentation/document_card.dart';
import '../../home/presentation/home_widgets.dart';
import '../../home/sections_provider.dart';
import 'section_dialogs.dart';

/// Documents of one member / custom section with category filters.
class SectionScreen extends ConsumerStatefulWidget {
  const SectionScreen({super.key, required this.sectionId});
  final String sectionId;

  @override
  ConsumerState<SectionScreen> createState() => _SectionScreenState();
}

class _SectionScreenState extends ConsumerState<SectionScreen> {
  DocCategory? _filter; // null = All

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(sectionsProvider);
    final section =
        async.value?.where((s) => s.id == widget.sectionId).firstOrNull;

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

    if (section.type == SectionType.bills) return const BillsScreen();

    final isCustom = section.type == SectionType.custom;
    final isBills = section.type == SectionType.bills;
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
                  final deleted =
                      await confirmDeleteSection(context, ref, section);
                  if (deleted && context.mounted && context.canPop()) {
                    context.pop();
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                    value: 'edit', child: Text('Rename / change icon')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
        ],
      ),
      body: isBills
          ? const EmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'Bills',
              message: 'Add bills with amounts, due dates and paid status. '
                  'The bills tracker arrives in a later phase.',
            )
          : _DocumentsBody(
              section: section,
              filter: _filter,
              onFilter: (c) => setState(() => _filter = c),
            ),
      floatingActionButton: isBills
          ? null
          : FloatingActionButton.extended(
              onPressed: () => startAddDocument(
                context,
                ref,
                sectionId: section.id,
                presetCategory: _filter,
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add document'),
            ),
    );
  }
}

class _DocumentsBody extends ConsumerWidget {
  const _DocumentsBody({
    required this.section,
    required this.filter,
    required this.onFilter,
  });

  final Section section;
  final DocCategory? filter;
  final ValueChanged<DocCategory?> onFilter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = AppPalette.of(context);
    final docsAsync = ref.watch(sectionDocumentsProvider(section.id));
    final all = docsAsync.value ?? const <Document>[];

    final counts = <String, int>{};
    for (final d in all) {
      counts[d.category] = (counts[d.category] ?? 0) + 1;
    }
    final shown =
        filter == null ? all : all.where((d) => d.category == filter!.key).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
      children: [
        NeuSurface(
          child: Row(
            children: [
              NeuCircle(icon: sectionIcon(section.id, section.icon), size: 60),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(section.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge),
                    Text(docCountLabel(all.length),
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
        const SizedBox(height: 18),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text('All (${all.length})'),
                selected: filter == null,
                onSelected: (_) => onFilter(null),
              ),
              for (final c in DocCategory.values) ...[
                const SizedBox(width: 8),
                ChoiceChip(
                  avatar: Icon(c.icon, size: 18),
                  label: Text('${c.label} (${counts[c.key] ?? 0})'),
                  selected: filter == c,
                  onSelected: (_) => onFilter(filter == c ? null : c),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (docsAsync.isLoading && all.isEmpty)
          const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (shown.isEmpty)
          SizedBox(
            height: 280,
            child: EmptyState(
              icon: filter?.icon ?? Icons.upload_file_outlined,
              title: filter == null
                  ? 'No documents yet'
                  : 'No ${filter!.label} documents',
              message: 'Tap "Add document" to take a photo, pick an image '
                  'or import a PDF. Everything is encrypted on this device.',
            ),
          )
        else
          for (final d in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: DocumentCard(doc: d),
            ),
      ],
    );
  }
}
