import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';

class DiningHall {
  const DiningHall(this.id, this.name, this.tableCount);
  final String id;
  final String name;
  final int tableCount;
}

class TablesData {
  const TablesData(this.branchId, this.halls);
  final String branchId;
  final List<DiningHall> halls;
}

class TablesRepository {
  TablesRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<TablesData> load() async {
    final db = database.raw;
    final branchId = await ActiveBranch.resolve(database);
    final rows = await db.query(
      'halls',
      columns: ['id', 'name', 'table_count'],
      where: 'branch_id = ?',
      whereArgs: [branchId],
      orderBy: 'sort_order,name',
    );
    return TablesData(branchId, rows.map((row) => DiningHall(
      row['id']! as String,
      row['name']! as String,
      (row['table_count'] as int?) ?? 0,
    )).toList());
  }

  Future<void> addHall(String branchId, String name, int tableCount) async {
    if (await ActiveBranch.resolve(database) != branchId) {
      throw StateError('Hall action does not match the active branch.');
    }
    final n = name.trim();
    _validate(n, tableCount);
    await database.transaction((txn) async {
      final found = await txn.query('halls',
        where: 'branch_id=? AND lower(name)=lower(?)',
        whereArgs: [branchId, n], limit: 1);
      if (found.isNotEmpty) throw ArgumentError('Hall already exists.');
      final id = _uuid.v4();
      await txn.insert('halls', {
        'id': id, 'branch_id': branchId, 'name': n,
        'table_count': tableCount,
        'sort_order': DateTime.now().millisecondsSinceEpoch,
      });
      await _syncTableSlots(txn, id, tableCount);
    });
  }

  Future<void> updateHall({
    required String hallId,
    required String branchId,
    required String name,
    required int tableCount,
  }) async {
    if (await ActiveBranch.resolve(database) != branchId) {
      throw StateError('Hall action does not match the active branch.');
    }
    final n = name.trim();
    _validate(n, tableCount);
    await database.transaction((txn) async {
      final duplicate = await txn.query('halls',
        where: 'branch_id=? AND lower(name)=lower(?) AND id!=?',
        whereArgs: [branchId, n, hallId], limit: 1);
      if (duplicate.isNotEmpty) throw ArgumentError('Hall name already exists.');
      final changed = await txn.update('halls',
        {'name': n, 'table_count': tableCount},
        where: 'id=? AND branch_id=?', whereArgs: [hallId, branchId]);
      if (changed == 0) throw StateError('Hall nahi mila.');
      await _syncTableSlots(txn, hallId, tableCount);
    });
  }

  void _validate(String name, int count) {
    if (name.isEmpty) throw ArgumentError('Hall name is required.');
    if (count < 0 || count > 500) {
      throw ArgumentError('Tables ki tadaad 0 se 500 ke darmiyan honi chahiye.');
    }
  }

  Future<void> _syncTableSlots(Transaction txn, String hallId, int requestedCount) async {
    final rows = await txn.query('dining_tables',
      where: 'hall_id=?', whereArgs: [hallId], orderBy: 'rowid ASC');
    if (requestedCount < rows.length) {
      final removedRows = rows.skip(requestedCount).toList();
      if (removedRows.any((row) => row['status'] != 'free')) {
        throw StateError('Table count kam karne se pehle extra tables ko free karein.');
      }
      final removed = removedRows.map((row) => row['id'] as String).toList();
      if (removed.isNotEmpty) {
        final marks = List.filled(removed.length, '?').join(',');
        final openOrders = await txn.rawQuery(
          "SELECT id FROM orders WHERE status='open' AND table_id IN ($marks) LIMIT 1",
          removed);
        if (openOrders.isNotEmpty) {
          throw StateError('Table count kam nahi ho sakti: extra tables par pending orders mojood hain.');
        }
      }
    }
    for (var index = 0; index < requestedCount; index++) {
      if (index < rows.length) {
        await txn.update('dining_tables', {'is_active': 1},
          where: 'id=?', whereArgs: [rows[index]['id']]);
      } else {
        await txn.insert('dining_tables', {
          'id': _uuid.v4(),
          'hall_id': hallId,
          'name': 'Table ${index + 1}',
          'capacity': 4,
          'shape': 'rectangle',
          'x': 0, 'y': 0, 'width': 100, 'height': 70, 'rotation': 0,
          'status': 'free',
          'is_active': 1,
        });
      }
    }
    if (requestedCount < rows.length) {
      final removedIds = rows.skip(requestedCount).map((row) => row['id'] as String).toList();
      if (removedIds.isNotEmpty) {
        final marks = List.filled(removedIds.length, '?').join(',');
        await txn.update('dining_tables', {'is_active': 0},
          where: 'id IN ($marks)', whereArgs: removedIds);
      }
    }
  }

  Future<List<Map<String, Object?>>> availableTables(String branchId) async {
    return database.raw.rawQuery('''
      SELECT t.id, t.name, h.name AS hall_name, t.capacity
      FROM dining_tables t JOIN halls h ON h.id = t.hall_id
      WHERE h.branch_id = ? AND t.is_active = 1 AND t.status != 'cleaning'
      ORDER BY h.sort_order, t.name
    ''', [branchId]);
  }
}
