import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';

class KitchenDepartment {
  const KitchenDepartment({required this.id, required this.name});
  final String id;
  final String name;
}

class KitchenDepartmentRepository {
  KitchenDepartmentRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    final rows = await database.raw.query('branches', columns: ['id'], limit: 1);
    if (rows.isEmpty) throw StateError('Restaurant profile is not initialized.');
    return rows.first['id']! as String;
  }

  Future<List<KitchenDepartment>> load() async {
    final branch = await branchId();
    final rows = await database.raw.query(
      'kitchen_departments',
      where: 'branch_id = ?',
      whereArgs: [branch],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map((row) => KitchenDepartment(
      id: row['id']! as String,
      name: row['name']! as String,
    )).toList();
  }

  Future<void> save({String? id, required String name}) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Department name is required.');
    final branch = await branchId();
    final duplicate = await database.raw.query(
      'kitchen_departments',
      columns: ['id'],
      where: 'branch_id = ? AND name = ? COLLATE NOCASE AND id != ?',
      whereArgs: [branch, clean, id ?? ''],
      limit: 1,
    );
    if (duplicate.isNotEmpty) throw ArgumentError('This department already exists.');
    if (id == null) {
      await database.raw.insert('kitchen_departments', {
        'id': _uuid.v4(), 'branch_id': branch, 'name': clean,
      });
    } else {
      final changed = await database.raw.update(
        'kitchen_departments', {'name': clean},
        where: 'id = ? AND branch_id = ?', whereArgs: [id, branch],
      );
      if (changed != 1) throw StateError('Department was not found.');
    }
  }
}
