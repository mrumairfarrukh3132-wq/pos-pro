import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    final preferences = await SharedPreferences.getInstance();
    final preferenceKey = 'pos_pro_local_sync_device_id_$branchId';
    var deviceId = preferences.getString(preferenceKey);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = _uuid.v4();
      await preferences.setString(preferenceKey, deviceId);
    }
    final device = await txn.query('devices', columns: ['id'],
      where: 'id = ? AND branch_id = ?', whereArgs: [deviceId, branchId], limit: 1);
    if (device.isEmpty) {
      await txn.insert('devices', {
        'id': deviceId,
        'branch_id': branchId,
        'device_name': 'This device',
        'device_role': 'pos',
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      });
    }

    final payload = <String, Object?>{
      'schemaVersion': 1,
      'branchId': branchId,
      'tables': tables,
    };
    final payloadJson = jsonEncode(payload);
    final changeLogTable = await txn.rawQuery("""
      SELECT 1 FROM sqlite_master
      WHERE type = 'table' AND name = 'sync_change_log' LIMIT 1
    """);
    if (utf8.encode(payloadJson).length > 128000 && changeLogTable.isNotEmpty) {
      // Trigger rows remain pending and will be sent individually by the normal
      // change-log drain, keeping each Firestore event under its size limit.
      return;
    }
    if (changeLogTable.isNotEmpty) {
      final queuedAt = DateTime.now().toUtc().toIso8601String();
      for (final entry in tables.entries) {
        final ids = entry.value
            .map((row) => row['id'])
            .whereType<String>()
            .toSet()
            .toList();
        if (ids.isEmpty) continue;
        final placeholders = List.filled(ids.length, '?').join(',');
        await txn.update(
          'sync_change_log',
          {'synced_at': queuedAt},
          where: 'branch_id = ? AND table_name = ? AND record_id IN ($placeholders) AND synced_at IS NULL',
          whereArgs: [branchId, entry.key, ...ids],
        );
      }
    }
    await txn.insert('sync_outbox', {
      'id': _uuid.v4(),
      'device_id': deviceId,
      'event_uuid': _uuid.v4(),
      'aggregate_type': aggregateType,
      'aggregate_id': aggregateId,
      'payload_json': payloadJson,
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
