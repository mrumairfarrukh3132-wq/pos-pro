import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pos_database.dart';

final posDatabaseProvider = FutureProvider<PosDatabase>((ref) async {
  final database = await PosDatabase.open();
  ref.onDispose(() => database.close());
  return database;
});
