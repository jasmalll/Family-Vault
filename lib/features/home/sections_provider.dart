import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../auth/application/auth_controller.dart';

/// Streams the sections only while the vault is unlocked. While locked it
/// never touches the database provider, so the DB cannot be re-opened.
final sectionsProvider = StreamProvider<List<Section>>((ref) async* {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return;
  final db = await ref.watch(databaseProvider.future);
  yield* db.watchSections();
});
