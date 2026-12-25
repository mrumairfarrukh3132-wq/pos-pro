import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';

class KitchenDepartment {
  const KitchenDepartment({required this.id, required this.name, this.printerProfileId, this.printerName});\n  final String id;\n  final String name;\n  final String? printerProfileId;\n  final String? printerName;\n}\n\nclass KitchenPrinterOption {\n  const KitchenPrinterOption({required this.id, required this.name});\n  final String id;\n  final String name;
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
    final rows = await database.raw.rawQuery('''\n      SELECT d.id, d.name, d.printer_profile_id, p.name AS printer_name\n      FROM kitchen_departments d\n      LEFT JOIN printer_profiles p ON p.id = d.printer_profile_id\n      WHERE d.branch_id = ?\n      ORDER BY d.name COLLATE NOCASE\n    ''', [branch]);
    return rows.map((row) => KitchenDepartment(
      id: row['id']! as String,
      name: row['name']! as String,\n      printerProfileId: row['printer_profile_id'] as String?,\n      printerName: row['printer_name'] as String?,\n    )).toList();
  }

  Future<List<KitchenPrinterOption>> loadPrinters() async {
    final branch = await branchId();
    final rows = await database.raw.query(
      'printer_profiles',
      columns: ['id', 'name'],
      where: 'branch_id = ? AND is_active = 1 AND document_type IN (?, ?)',
      whereArgs: [branch, 'kot', 'both'],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map((row) => KitchenPrinterOption(
      id: row['id']! as String,
      name: row['name']! as String,
    )).toList();
  }

  Future<void> assignPrinter(String departmentId, String? printerProfileId) async {
    final branch = await branchId();
    if (printerProfileId != null) {
      final matches = await database.raw.query(
        'printer_profiles', columns: ['id'],
        where: 'id = ? AND branch_id = ? AND is_active = 1 AND document_type IN (?, ?)',
        whereArgs: [printerProfileId, branch, 'kot', 'both'], limit: 1,
      );
      if (matches.isEmpty) throw ArgumentError('Choose an active KOT printer.');
    }
    await database.raw.update(
      'kitchen_departments', {'printer_profile_id': printerProfileId},
      where: 'id = ? AND branch_id = ?', whereArgs: [departmentId, branch],
    );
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
