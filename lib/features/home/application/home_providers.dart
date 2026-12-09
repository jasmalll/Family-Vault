import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/database/search_hit.dart';
import '../../../core/database/section_types.dart';
import '../../auth/application/auth_controller.dart';

// All providers below refuse to touch the database unless the vault is
// unlocked, so the DB can never be re-opened while locked.

final documentCountsProvider = StreamProvider<Map<String, int>>((ref) async* {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return;
  final db = await ref.watch(databaseProvider.future);
  yield* db.watchDocumentCounts();
});

final categoryCountsProvider =
    StreamProvider.family<Map<String, int>, String>((ref, sectionId) async* {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return;
  final db = await ref.watch(databaseProvider.future);
  yield* db.watchCategoryCounts(sectionId);
});

final searchResultsProvider =
    FutureProvider.autoDispose.family<List<SearchHit>, String>((ref, query) async {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return const [];
  final db = await ref.watch(databaseProvider.future);
  return db.search(query);
});

/// Write operations for custom sections.
class SectionActions {
  SectionActions(this._ref);
  final Ref _ref;

  Future<void> add(String name, String icon) async {
    final db = await _ref.read(databaseProvider.future);
    await db.addCustomSection(name: name, icon: icon);
  }

  Future<void> edit(String id, String name, String icon) async {
    final db = await _ref.read(databaseProvider.future);
    await db.updateCustomSection(id, name: name, icon: icon);
  }

  Future<SectionDeleteResult> delete(String id) async {
    final db = await _ref.read(databaseProvider.future);
    return db.deleteCustomSection(id);
  }
}

final sectionActionsProvider =
    Provider<SectionActions>((ref) => SectionActions(ref));
