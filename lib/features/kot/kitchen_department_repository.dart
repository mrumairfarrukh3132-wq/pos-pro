import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';

class KitchenDepartment {
  const KitchenDepartment({
    required this.id,
    required this.name,
    this.printerProfileId,
    this.printerName,
  });

  final String id;
  final String name;
  final String? printerProfileId;
  final String? printerName;
}

class KitchenPrinterOption {
  const KitchenPrinterOption({required this.id, required this.name});

  final String id;
  final String name;
}

class KitchenDepartmentRepository {
  KitchenDepartmentRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    return ActiveBranch.resolve(database);
  }

  Future<List<KitchenDepartment>> load() async {
    final branch = await branchId();
    final rows = await database.raw.rawQuery('''
      SELECT d.id, d.name, d.printer_profile_id, p.name AS printer_name
      FROM kitchen_departments d
      LEFT JOIN printer_profiles p ON p.id = d.printer_profile_id AND p.branch_id = d.branch_id AND p.is_active = 1
      WHERE d.branch_id = ?
      ORDER BY d.name COLLATE NOCASE
    ''', [branch]);
    return rows.map((row) => KitchenDepartment(
      id: row['id']! as String,
      name: row['name']! as String,
      printerProfileId: row['printer_profile_id'] as String?,
      printerName: row['printer_name'] as String?,
    )).toList();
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
        'printer_profiles',
        columns: ['id'],
        where: 'id = ? AND branch_id = ? AND is_active = 1 AND document_type IN (?, ?)',
        whereArgs: [printerProfileId, branch, 'kot', 'both'],
        limit: 1,
      );
      if (matches.isEmpty) throw ArgumentError('Choose an active KOT printer.');
    }
    final changed = await database.raw.update(
      'kitchen_departments',
      {'printer_profile_id': printerProfileId},
      where: 'id = ? AND branch_id = ?',
      whereArgs: [departmentId, branch],
    );
    if (changed != 1) throw StateError('Kitchen department was not found in the active branch.');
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
      final existing = await database.raw.query('kitchen_departments',
        columns: ['name'], where: 'id = ? AND branch_id = ?', whereArgs: [id, branch], limit: 1);
      if (existing.isEmpty) throw StateError('KOT station was not found.');
      final oldName = existing.first['name']! as String;
      final changed = await database.raw.update(
        'kitchen_departments',
        {'name': clean},
        where: 'id = ? AND branch_id = ?',
        whereArgs: [id, branch],
      );
      if (changed != 1) throw StateError('KOT station was not found.');
      await database.raw.update('categories', {'name': clean},
        where: 'branch_id = ? AND name = ? COLLATE NOCASE',
        whereArgs: [branch, oldName]);
    }
  }
}
