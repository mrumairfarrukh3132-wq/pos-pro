import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

class SyncOutbox {
  static const _uuid = Uuid();

  static Future<void> enqueue(
    Transaction txn, {
    required String branchId,
    required String aggregateType,
    required String aggregateId,
    required Map<String, List<Map<String, Object?>>> tables,
  }) async {
    if (branchId.trim().isEmpty || aggregateType.trim().isEmpty ||
        aggregateId.trim().isEmpty || tables.isEmpty) {
      throw ArgumentError('Sync snapshot identity/data missing hai.');
    }
    final settings = await txn.query(
      'app_settings',
      columns: ['setting_value'],
      where: 'branch_id = ? AND setting_key = ?',
      whereArgs: [branchId, 'pos_pro_local_sync_device_id'],
      limit: 1,
    );
    late final String deviceId;
    if (settings.isNotEmpty) {
      deviceId = settings.first['setting_value']! as String;
      final device = await txn.query('devices', columns: ['id'], where: 'id = ? AND branch_id = ?', whereArgs: [deviceId, branchId], limit: 1);
      if (device.isEmpty) {
        await txn.insert('devices', {
          'id': deviceId, 'branch_id': branchId, 'device_name': 'This device',
          'device_role': 'pos', 'last_seen_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
    } else {
      deviceId = _uuid.v4();
      await txn.insert('devices', {
        'id': deviceId,
        'branch_id': branchId,
        'device_name': 'This device',
        'device_role': 'pos',
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      });
      await txn.insert('app_settings', {
        'id': _uuid.v4(),
        'branch_id': branchId,
        'setting_key': 'pos_pro_local_sync_device_id',
        'setting_value': deviceId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
    final payload = <String, Object?>{
      'schemaVersion': 1,
      'branchId': branchId,
      'tables': tables,
    };
    await txn.insert('sync_outbox', {
      'id': _uuid.v4(),
      'device_id': deviceId,
      'event_uuid': _uuid.v4(),
      'aggregate_type': aggregateType,
      'aggregate_id': aggregateId,
      'payload_json': jsonEncode(payload),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'retry_count': 0,
    });
  }

  static Future<List<Map<String, Object?>>> rows(
    Transaction txn,
    String table, {
    required String where,
    required List<Object?> whereArgs,
  }) => txn.query(table, where: where, whereArgs: whereArgs);
}
