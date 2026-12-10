import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../auth/application/auth_controller.dart';

final billsProvider = StreamProvider<List<Bill>>((ref) async* {
  if (ref.watch(authControllerProvider) != AuthStage.unlocked) return;
  final db = await ref.watch(databaseProvider.future);
  yield* db.watchBills();
});
