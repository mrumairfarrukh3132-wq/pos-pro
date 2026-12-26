import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';

class DiningHall {
  const DiningHall(this.id, this.name);
  final String id;
  final String name;
}

class DiningTable {
  const DiningTable({
    required this.id,
    required this.hallId,
    required this.name,
    required this.capacity,
    required this.shape,
    required this.status,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.rotation,
  });
  final String id, hallId, name, shape, status;
  final int capacity;
  final double x, y, width, height, rotation;
}

class TablesData {
  const TablesData(this.branchId, this.halls, this.tables);
  final String branchId;
  final List<DiningHall> halls;
  final List<DiningTable> tables;
}

class TableLayoutGeometry {
  static bool overlaps({
    required double x,
    required double y,
    required double width,
    required double height,
    required double otherX,
    required double otherY,
    required double otherWidth,
    required double otherHeight,
    double gap = 8,
  }) {
    return x < otherX + otherWidth + gap &&
        x + width + gap > otherX &&
        y < otherY + otherHeight + gap &&
        y + height + gap > otherY;
  }
}

class TablesRepository {
  TablesRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();
  static const statuses = ['free', 'occupied', 'reserved', 'cleaning'];
  static const double canvasWidth = 1000;
  static const double canvasHeight = 700;

  Future<TablesData> load() async {
    final db = database.raw;
    final branches = await db.query('branches', limit: 1);
    if (branches.isEmpty) throw StateError('Restaurant profile is not initialized.');
    final branchId = branches.first['id']! as String;
    final halls = await db.query(
      'halls',
      where: 'branch_id = ?',
      whereArgs: [branchId],
      orderBy: 'sort_order,name',
    );
    final rows = await db.rawQuery('''
      SELECT t.id,t.hall_id,t.name,t.capacity,t.shape,t.status,
             t.x,t.y,t.width,t.height,t.rotation
      FROM dining_tables t JOIN halls h ON h.id=t.hall_id
      WHERE h.branch_id=? ORDER BY h.sort_order,t.name
    ''', [branchId]);
    final tables = <DiningTable>[];
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final storedX = (r['x'] as num?)?.toDouble() ?? 0;
      final storedY = (r['y'] as num?)?.toDouble() ?? 0;
      // Give legacy tables a usable non-overlapping starting arrangement.
      final useDefault = storedX == 0 && storedY == 0;
      final x = useDefault ? 24 + (i % 5) * 180.0 : storedX;
      final y = useDefault ? 24 + (i ~/ 5) * 120.0 : storedY;
      if (useDefault) {
        await db.update(
          'dining_tables',
          {'x': x, 'y': y},
          where: 'id = ?',
          whereArgs: [r['id']],
        );
      }
      tables.add(DiningTable(
        id: r['id']! as String,
        hallId: r['hall_id']! as String,
        name: r['name']! as String,
        capacity: r['capacity']! as int,
        shape: r['shape']! as String,
        status: r['status']! as String,
        x: x,
        y: y,
        width: (r['width'] as num?)?.toDouble() ?? 140,
        height: (r['height'] as num?)?.toDouble() ?? 90,
        rotation: (r['rotation'] as num?)?.toDouble() ?? 0,
      ));
    }
    return TablesData(
      branchId,
      halls.map((r) => DiningHall(r['id']! as String, r['name']! as String)).toList(),
      tables,
    );
  }

  Future<void> addHall(String branchId, String name) async {
    final n = name.trim();
    if (n.isEmpty) throw ArgumentError('Hall name is required.');
    final found = await database.raw.query(
      'halls',
      where: 'branch_id=? AND lower(name)=lower(?)',
      whereArgs: [branchId, n],
      limit: 1,
    );
    if (found.isNotEmpty) throw ArgumentError('Hall already exists.');
    await database.raw.insert('halls', {
      'id': _uuid.v4(),
      'branch_id': branchId,
      'name': n,
      'sort_order': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> saveTable({
    String? id,
    required String hallId,
    required String name,
    required int capacity,
    required String shape,
    required String status,
  }) async {
    final n = name.trim();
    if (n.isEmpty) throw ArgumentError('Table name is required.');
    if (capacity < 1 || capacity > 100) throw ArgumentError('Capacity must be 1 to 100.');
    if (!['rectangle', 'square', 'round'].contains(shape) || !statuses.contains(status)) {
      throw ArgumentError('Invalid table settings.');
    }
    final db = database.raw;
    final duplicate = await db.query(
      'dining_tables',
      where: 'hall_id=? AND lower(name)=lower(?) AND id != ?',
      whereArgs: [hallId, n, id ?? ''],
      limit: 1,
    );
    if (duplicate.isNotEmpty) throw ArgumentError('Table name already exists in this hall.');
    final values = {'name': n, 'capacity': capacity, 'shape': shape, 'status': status};
    if (id == null) {
      final count = await db.query('dining_tables', where: 'hall_id=?', whereArgs: [hallId]);
      final index = count.length;
      await db.insert('dining_tables', {
        'id': _uuid.v4(),
        'hall_id': hallId,
        'x': 24 + (index % 5) * 180.0,
        'y': 24 + (index ~/ 5) * 120.0,
        ...values,
      });
    } else {
      await db.update('dining_tables', values, where: 'id=?', whereArgs: [id]);
    }
  }

  Future<void> updateLayout({
    required String tableId,
    required String hallId,
    required double x,
    required double y,
    required double width,
    required double height,
    required double rotation,
  }) async {
    if (![x, y, width, height, rotation].every((v) => v.isFinite)) {
      throw ArgumentError('Table layout values must be finite.');
    }
    if (width < 80 || width > 260 || height < 60 || height > 220) {
      throw ArgumentError('Table size is outside the supported range.');
    }
    if (x < 0 || y < 0 || x + width > canvasWidth || y + height > canvasHeight) {
      throw ArgumentError('Table ko floor boundary ke andar rakhein.');
    }
    final rows = await database.raw.query(
      'dining_tables',
      where: 'hall_id=? AND id != ?',
      whereArgs: [hallId, tableId],
    );
    for (final row in rows) {
      final otherX = (row['x'] as num).toDouble();
      final otherY = (row['y'] as num).toDouble();
      if (TableLayoutGeometry.overlaps(
        x: x, y: y, width: width, height: height,
        otherX: otherX, otherY: otherY,
        otherWidth: (row['width'] as num).toDouble(),
        otherHeight: (row['height'] as num).toDouble(),
      )) {
        throw StateError('Tables overlap nahi kar sakte. Doosri jagah choose karein.');
      }
    }
    final changed = await database.raw.update(
      'dining_tables',
      {'x': x, 'y': y, 'width': width, 'height': height, 'rotation': rotation % 360},
      where: 'id=? AND hall_id=?',
      whereArgs: [tableId, hallId],
    );
    if (changed == 0) throw StateError('Table nahi mila.');
  }

  Future<void> updateStatus(String id, String status) async {
    if (!statuses.contains(status)) throw ArgumentError('Invalid status.');
    await database.raw.update('dining_tables', {'status': status}, where: 'id=?', whereArgs: [id]);
  }
}
