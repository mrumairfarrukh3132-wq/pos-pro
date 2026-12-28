import 'package:shared_preferences/shared_preferences.dart';

import 'pos_database.dart';

/// Resolves the branch selected in restaurant settings for repository screens.
class ActiveBranch {
  static const _preferenceKey = 'pos_pro_active_branch_id';

  static Future<String> resolve(PosDatabase database) async {
    final preferences = await SharedPreferences.getInstance();
    final selectedId = preferences.getString(_preferenceKey);
    if (selectedId != null && selectedId.isNotEmpty) {
      final selected = await database.raw.query(
        'branches',
        columns: ['id'],
        where: 'id = ? AND is_active = 1',
        whereArgs: [selectedId],
        limit: 1,
      );
      if (selected.isNotEmpty) return selected.first['id']! as String;
    }

    final branches = await database.raw.query(
      'branches',
      columns: ['id'],
      where: 'is_active = 1',
      orderBy: 'name COLLATE NOCASE',
      limit: 1,
    );
    if (branches.isEmpty) {
      throw StateError('Restaurant profile has no active branch.');
    }
    final branchId = branches.first['id']! as String;
    await preferences.setString(_preferenceKey, branchId);
    return branchId;
  }
}
