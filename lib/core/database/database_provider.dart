import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../security/key_manager.dart';
import 'app_database.dart';

final keyManagerProvider = Provider<KeyManager>((_) => KeyManager());

final databaseProvider = FutureProvider<AppDatabase>((ref) async {
  final db = await openAppDatabase(ref.read(keyManagerProvider));
  ref.onDispose(db.close);
  return db;
});
