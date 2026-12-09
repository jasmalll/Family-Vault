import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/doc_category.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../home/sections_provider.dart';

/// Phase 3 shell for one category. Phase 4 replaces the empty state with the
/// real document list, import button and viewer.
class CategoryScreen extends ConsumerWidget {
  const CategoryScreen({
    super.key,
    required this.sectionId,
    required this.categoryKey,
  });

  final String sectionId;
  final String categoryKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final category = DocCategory.fromKey(categoryKey);
    final sectionName = ref
        .watch(sectionsProvider)
        .value
        ?.where((s) => s.id == sectionId)
        .firstOrNull
        ?.name;

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(category.label),
            if (sectionName != null)
              Text(sectionName, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      body: EmptyState(
        icon: category.icon,
        title: 'No ${category.label} documents',
        message: 'Import and viewing arrive in Phase 4.',
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document import arrives in Phase 4.')),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Add document'),
      ),
    );
  }
}
