import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';
import 'sync_transport.dart';

class SyncRepository {
  SyncRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<List<Map<String, Object?>>> branches(String businessId) => database.raw.query(
    'branches', where: 'business_id=?', whereArgs: [businessId], orderBy: 'name COLLATE NOCASE');

  Future<void> createBranch({required String businessId, required String name, required String code}) async {
    final cleanName = name.trim();
    final cleanCode = code.trim().toUpperCase();
    if (cleanName.isEmpty || cleanCode.isEmpty) throw ArgumentError('Branch name aur code dono zaroori hain.');
    final duplicate = await database.raw.query('branches', where: 'business_id=? AND code=?', whereArgs: [businessId, cleanCode], limit: 1);
    if (duplicate.isNotEmpty) throw StateError('Ye branch code pehle se mojood hai.');
    final id = _uuid.v4();
    await database.transaction((txn) async {
      await txn.insert('branches', {'id': id, 'business_id': businessId, 'name': cleanName, 'code': cleanCode, 'is_active': 1});
      await txn.insert('cash_drawers', {'id': _uuid.v4(), 'branch_id': id, 'name': 'Main Cash Drawer', 'is_active': 1});
    });
  }

  Future<Map<String, Object?>> registerDevice({required String branchId, required String name, required String role}) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Device name zaroori hai.');
    if (!['owner', 'pos', 'kitchen', 'display'].contains(role)) throw ArgumentError('Invalid device role.');
    final existing = await database.raw.query('devices', where: 'branch_id=? AND device_name=?', whereArgs: [branchId, clean], limit: 1);
    if (existing.isNotEmpty) {
      final id = existing.first['id']! as String;
      await database.raw.update('devices', {'device_role': role, 'last_seen_at': DateTime.now().toUtc().toIso8601String()}, where: 'id=?', whereArgs: [id]);
      return (await database.raw.query('devices', where: 'id=?', whereArgs: [id])).first;
    }
    final row = <String, Object?>{'id': _uuid.v4(), 'branch_id': branchId, 'device_name': clean, 'device_role': role, 'last_seen_at': DateTime.now().toUtc().toIso8601String()};
    await database.raw.insert('devices', row);
    return row;
  }

  Future<List<Map<String, Object?>>> devices(String branchId) => database.raw.query('devices', where: 'branch_id=?', whereArgs: [branchId], orderBy: 'device_name COLLATE NOCASE');

  Future<void> removeDevice(String branchId, String deviceId) async {
    final pending = await database.raw.rawQuery('SELECT COUNT(*) AS n FROM sync_outbox WHERE device_id=? AND synced_at IS NULL', [deviceId]);
    if ((pending.first['n'] as int) > 0) throw StateError('Is device ke pending sync events pehle sync karein.');
    final count = await database.raw.delete('devices', where: 'id=? AND branch_id=?', whereArgs: [deviceId, branchId]);
    if (count == 0) throw StateError('Device nahi mila.');
  }

  Future<void> enqueue({required String deviceId, required String aggregateType, required String aggregateId, required Map<String, Object?> payload}) async {
    final type = aggregateType.trim();
    if (type.isEmpty || aggregateId.trim().isEmpty) throw ArgumentError('Sync record incomplete hai.');
    await database.raw.insert('sync_outbox', {'id': _uuid.v4(), 'device_id': deviceId, 'event_uuid': _uuid.v4(), 'aggregate_type': type, 'aggregate_id': aggregateId, 'payload_json': jsonEncode(payload), 'created_at': DateTime.now().toUtc().toIso8601String(), 'retry_count': 0});
  }

  Future<List<Map<String, Object?>>> pending(String deviceId, {int limit = 100}) => database.raw.query('sync_outbox', where: 'device_id=? AND synced_at IS NULL', whereArgs: [deviceId], orderBy: 'created_at', limit: limit.clamp(1, 500));

  Future<void> markSynced(Iterable<String> eventIds) async {
    final ids = eventIds.toList();
    if (ids.isEmpty) return;
    await database.transaction((txn) async {
      final now = DateTime.now().toUtc().toIso8601String();
      for (final id in ids) {
        await txn.update('sync_outbox', {'synced_at': now}, where: 'event_uuid=? AND synced_at IS NULL', whereArgs: [id]);
      }
    });
  }

  Future<bool> receiveEvent({required String eventUuid, required String sourceDeviceId, required String aggregateType, required String aggregateId, required String localPayload, required String remotePayload}) async {
    if (eventUuid.trim().isEmpty || sourceDeviceId.trim().isEmpty) throw ArgumentError('Sync event identity missing hai.');
    return database.transaction((txn) async {
      final seen = await txn.query('sync_inbox', where: 'event_uuid=?', whereArgs: [eventUuid], limit: 1);
      if (seen.isNotEmpty) return false;
      if (localPayload != remotePayload) {
        await txn.insert('sync_conflicts', {'id': _uuid.v4(), 'event_uuid': eventUuid, 'aggregate_type': aggregateType, 'aggregate_id': aggregateId, 'local_payload': localPayload, 'remote_payload': remotePayload, 'status': 'open'});
      }
      await txn.insert('sync_inbox', {'id': _uuid.v4(), 'event_uuid': eventUuid, 'source_device_id': sourceDeviceId, 'received_at': DateTime.now().toUtc().toIso8601String(), 'result': localPayload == remotePayload ? 'duplicate_data' : 'conflict'});
      return true;
    });
  }

  Future<List<String>> acceptTransportEvents(
    String sourceDeviceId,
    String branchId,
    List<Map<String, Object?>> events,
  ) async {
    if (sourceDeviceId.trim().isEmpty || branchId.trim().isEmpty) {
      throw ArgumentError('Source device aur branch dono zaroori hain.');
    }
    final accepted = <String>[];
    await database.transaction((txn) async {
      final source = await txn.query(
        'devices',
        columns: ['id'],
        where: 'id = ? AND branch_id = ?',
        whereArgs: [sourceDeviceId, branchId],
        limit: 1,
      );
      if (source.isEmpty) {
        final elsewhere = await txn.query(
          'devices',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [sourceDeviceId],
          limit: 1,
        );
        if (elsewhere.isNotEmpty) {
          throw StateError('Source device is registered to a different branch.');
        }
        // The authenticated pairing token proves access to this branch host.
        // First contact safely enrolls the sender using its stable device ID.
        await txn.insert('devices', {
          'id': sourceDeviceId,
          'branch_id': branchId,
          'device_name': 'Paired device ${sourceDeviceId.substring(0, 8)}',
          'device_role': 'pos',
          'last_seen_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
      final batchIds = <String>{};
      for (final event in events) {
        final eventUuid = event['eventUuid'];
        final aggregateType = event['aggregateType'];
        final aggregateId = event['aggregateId'];
        final payloadJson = event['payloadJson'];
        final createdAt = event['createdAt'];
        if (eventUuid is! String || eventUuid.trim().isEmpty ||
            aggregateType is! String || aggregateType.trim().isEmpty ||
            aggregateId is! String || aggregateId.trim().isEmpty ||
            payloadJson is! String || payloadJson.length > 128 * 1024 ||
            createdAt is! String || DateTime.tryParse(createdAt) == null) {
          throw const FormatException('Sync event fields are invalid.');
        }
        if (!batchIds.add(eventUuid)) {
          throw const FormatException('A sync batch cannot contain duplicate event IDs.');
        }
        final payload = jsonDecode(payloadJson);
        if (payload is! Map<String, dynamic>) {
          throw const FormatException('Sync event payload must be a JSON object.');
        }
        final seen = await txn.query(
          'sync_inbox',
          where: 'event_uuid = ?',
          whereArgs: [eventUuid],
          limit: 1,
        );
        if (seen.isNotEmpty) {
          // A transport receipt is not a business-level acknowledgement.
          // Keep the sender's outbox pending until a domain handler applies it.
          if (seen.first['result'] == 'applied') accepted.add(eventUuid);
          continue;
        }
        await txn.insert('sync_inbox', {
          'id': _uuid.v4(),
          'event_uuid': eventUuid,
          'source_device_id': sourceDeviceId,
          'received_at': DateTime.now().toUtc().toIso8601String(),
          'result': 'pending_domain_apply',
        });
        // Do not acknowledge this event yet. The current build deliberately
        // retains it for later application rather than risking silent data loss.
      }
    });
    return accepted;
  }

  Future<List<String>> pushPendingBatch({
    required String branchId,
    required String deviceId,
    required Uri serverUri,
    required String pairingToken,
    int limit = 100,
  }) async {
    final deviceRows = await database.raw.query(
      'devices',
      where: 'id = ? AND branch_id = ?',
      whereArgs: [deviceId, branchId],
      limit: 1,
    );
    if (deviceRows.isEmpty) {
      throw StateError('Selected device is not registered in this branch.');
    }

    final rows = await pending(deviceId, limit: limit);
    if (rows.isEmpty) return const <String>[];

    final events = rows.map((row) => <String, Object?>{
      'eventUuid': row['event_uuid'],
      'aggregateType': row['aggregate_type'],
      'aggregateId': row['aggregate_id'],
      'payloadJson': row['payload_json'],
      'createdAt': row['created_at'],
    }).toList(growable: false);

    final accepted = await const SyncTransportClient().push(
      serverUri: serverUri,
      token: pairingToken,
      branchId: branchId,
      deviceId: deviceId,
      events: events,
    );
    final sentIds = rows.map((row) => row['event_uuid']! as String).toSet();
    if (accepted.any((id) => !sentIds.contains(id))) {
      throw const FormatException('Sync server ne unknown event IDs accept kiye.');
    }
    await markSynced(accepted);
    if (accepted.isNotEmpty) {
      await database.raw.update(
        'devices',
        {'last_seen_at': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND branch_id = ?',
        whereArgs: [deviceId, branchId],
      );
    }
    return accepted;
  }

  Future<List<Map<String, Object?>>> conflicts() => database.raw.query('sync_conflicts', where: 'status=?', whereArgs: ['open'], orderBy: 'rowid DESC');

  Future<void> resolveConflict(String conflictId, {required bool useRemote}) async {
    final rows = await database.raw.query('sync_conflicts', where: 'id=? AND status=?', whereArgs: [conflictId, 'open'], limit: 1);
    if (rows.isEmpty) throw StateError('Open conflict nahi mila.');
    await database.raw.update('sync_conflicts', {'status': useRemote ? 'resolved_remote' : 'resolved_local', 'resolved_at': DateTime.now().toUtc().toIso8601String()}, where: 'id=?', whereArgs: [conflictId]);
  }

  Future<Map<String, int>> summary(String branchId) async {
    final devices = await database.raw.rawQuery('SELECT COUNT(*) AS n FROM devices WHERE branch_id=?', [branchId]);
    final pending = await database.raw.rawQuery('SELECT COUNT(*) AS n FROM sync_outbox o JOIN devices d ON d.id=o.device_id WHERE d.branch_id=? AND o.synced_at IS NULL', [branchId]);
    final conflicts = await database.raw.rawQuery("SELECT COUNT(*) AS n FROM sync_conflicts WHERE status='open'");
    return {'devices': devices.first['n']! as int, 'pending': pending.first['n']! as int, 'conflicts': conflicts.first['n']! as int};
  }
}