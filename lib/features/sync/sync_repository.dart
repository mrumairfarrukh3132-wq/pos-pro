import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/database/pos_database.dart';
import 'sync_transport.dart';

class SyncRepository {
  SyncRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();
  static const _domainTables = <String>{
    'businesses', 'branches', 'app_settings', 'categories', 'menu_items', 'item_variants', 'modifier_groups', 'modifiers', 'item_prices', 'halls', 'orders', 'order_items', 'order_item_modifiers', 'bills', 'bill_items',
    'bill_adjustments', 'bill_orders', 'payments', 'kot_tickets', 'kot_items',
    'ingredients', 'stock_movements', 'purchase_orders', 'purchase_lines',
    'suppliers', 'expenses', 'expense_categories', 'recipes', 'recipe_lines',
    'order_takers', 'kitchen_departments', 'printer_profiles', 'cash_drawers', 'refunds',
    'customers', 'loyalty_transactions', 'dining_tables',
  };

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

  /// Returns the stable local device ID also used by SyncOutbox.
  Future<String> localDeviceId(String branchId, {String name = 'This device'}) async {
    final preferences = await SharedPreferences.getInstance();
    final key = 'pos_pro_local_sync_device_id_$branchId';
    var id = preferences.getString(key);
    if (id == null || id.isEmpty) {
      id = _uuid.v4();
      await preferences.setString(key, id);
    }
    final rows = await database.raw.query('devices',
      where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId], limit: 1);
    if (rows.isEmpty) {
      await database.raw.insert('devices', {
        'id': id,
        'branch_id': branchId,
        'device_name': name,
        'device_role': 'pos',
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
    return id;
  }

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

  Future<List<Map<String, Object?>>> pending(String deviceId, {int limit = 100}) => database.raw.query('sync_outbox', where: 'device_id=? AND synced_at IS NULL', whereArgs: [deviceId], orderBy: 'created_at, rowid', limit: limit.clamp(1, 500));

  /// Converts SQLite trigger records into durable outbox events. Each event
  /// carries the exact row image at mutation time, so hard deletes are retained.
  Future<int> enqueueLoggedChanges({
    required String deviceId,
    required String branchId,
    int limit = 100,
  }) async {
    return database.transaction((txn) async {
      final changes = await txn.query(
        'sync_change_log',
        where: 'branch_id = ? AND synced_at IS NULL',
        whereArgs: [branchId],
        orderBy: 'created_at, rowid',
        limit: limit.clamp(1, 250),
      );
      final now = DateTime.now().toUtc().toIso8601String();
      for (final change in changes) {
        final table = change['table_name']! as String;
        if (!_domainTables.contains(table)) {
          throw FormatException('Sync table is not allowed: $table');
        }
        final row = jsonDecode(change['payload_json']! as String);
        if (row is! Map<String, dynamic> || row['id'] is! String) {
          throw const FormatException('Local sync change row is invalid.');
        }
        final operation = change['operation'] as String;
        final payload = <String, Object?>{
          'schemaVersion': 1,
          'branchId': branchId,
          'tables': operation == 'upsert'
              ? <String, Object?>{table: <Object?>[row]}
              : <String, Object?>{},
          if (operation == 'delete')
            'deletions': <Object?>[
              <String, Object?>{'table': table, 'row': row},
            ],
        };
        await txn.insert('sync_outbox', {
          'id': _uuid.v4(),
          'device_id': deviceId,
          'event_uuid': _uuid.v4(),
          'aggregate_type': table,
          'aggregate_id': row['id'],
          'payload_json': jsonEncode(payload),
          'created_at': now,
          'retry_count': 0,
        });
        await txn.update('sync_change_log', {'synced_at': now},
          where: 'id = ?', whereArgs: [change['id']]);
      }
      return changes.length;
    });
  }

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

  Future<List<String>> acceptTransportEvents(
    String sourceDeviceId,
    String branchId,
    List<Map<String, Object?>> events,
  ) async {
    if (sourceDeviceId.trim().isEmpty || branchId.trim().isEmpty) {
      throw ArgumentError('Source device aur branch dono zaroori hain.');
    }
    await database.transaction((txn) async {
      final source = await txn.query(
        'devices', columns: ['id'],
        where: 'id = ? AND branch_id = ?', whereArgs: [sourceDeviceId, branchId], limit: 1,
      );
      if (source.isEmpty) {
        final elsewhere = await txn.query('devices', columns: ['id'], where: 'id = ?', whereArgs: [sourceDeviceId], limit: 1);
        if (elsewhere.isNotEmpty) throw StateError('Source device is registered to a different branch.');
        await txn.insert('devices', {
          'id': sourceDeviceId, 'branch_id': branchId,
          'device_name': 'Paired device ${sourceDeviceId.substring(0, sourceDeviceId.length < 8 ? sourceDeviceId.length : 8)}',
          'device_role': 'pos', 'last_seen_at': DateTime.now().toUtc().toIso8601String(),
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
        if (!batchIds.add(eventUuid)) throw const FormatException('A sync batch cannot contain duplicate event IDs.');
        final payload = jsonDecode(payloadJson);
        if (payload is! Map<String, dynamic>) throw const FormatException('Sync event payload must be a JSON object.');
        if (payload['branchId'] != branchId) throw const FormatException('Sync payload branch does not match the paired branch.');
        final existing = await txn.query('sync_inbox', where: 'event_uuid = ?', whereArgs: [eventUuid], limit: 1);
        if (existing.isEmpty) {
          await txn.insert('sync_inbox', {
            'id': _uuid.v4(), 'event_uuid': eventUuid, 'source_device_id': sourceDeviceId,
            'received_at': DateTime.now().toUtc().toIso8601String(),
            'result': 'pending_domain_apply', 'payload_json': payloadJson,
            'aggregate_type': aggregateType, 'aggregate_id': aggregateId,
          });
        }
      }
    });
    final applied = await applyPendingEvents(branchId);
    final batchIds = events.map((e) => e['eventUuid']).whereType<String>().toList();
    final accepted = <String>{...applied};
    for (final id in batchIds) {
      final rows = await database.raw.query('sync_inbox', columns: ['result'],
        where: 'event_uuid = ?', whereArgs: [id], limit: 1);
      if (rows.isNotEmpty && rows.first['result'] == 'applied') accepted.add(id);
    }
    return accepted.toList();
  }

  Future<List<String>> applyPendingEvents(String branchId) async {
    final applied = <String>[];
    var madeProgress = false;
    do {
      madeProgress = false;
      final pendingRows = await database.raw.query(
        'sync_inbox',
        where: 'result = ? AND payload_json IS NOT NULL',
        whereArgs: ['pending_domain_apply'],
        orderBy: 'received_at, rowid',
      );
      for (final event in pendingRows) {
        final eventId = event['event_uuid']! as String;
        final payload = jsonDecode(event['payload_json']! as String);
        if (payload is! Map<String, dynamic>) {
          throw const FormatException('Stored sync payload is invalid.');
        }
        if (payload['branchId'] != branchId) continue;
        try {
          await database.transaction((txn) async {
            await _setApplyingRemote(txn, true);
            final conflict = await _applySnapshot(
              txn, branchId, payload, allowOverwrite: false,
            );
            await _setApplyingRemote(txn, false);
            if (conflict != null) {
              await txn.insert('sync_conflicts', {
                'id': _uuid.v4(),
                'event_uuid': eventId,
                'aggregate_type': event['aggregate_type'] ?? 'unknown',
                'aggregate_id': event['aggregate_id'] ?? eventId,
                'local_payload': jsonEncode(conflict['local']),
                'remote_payload': jsonEncode(payload),
                'status': 'open',
              });
              await txn.update(
                'sync_inbox',
                {'result': 'conflict'},
                where: 'event_uuid = ?',
                whereArgs: [eventId],
              );
            } else {
              await txn.update(
                'sync_inbox',
                {'result': 'applied'},
                where: 'event_uuid = ?',
                whereArgs: [eventId],
              );
              applied.add(eventId);
            }
          });
          madeProgress = true;
        } on StateError {
          // Retry after later events in this batch provide the missing parent.
          continue;
        }
      }
    } while (madeProgress);
    return applied;
  }

  Future<Map<String, Object?>?> _applySnapshot(
    Transaction txn,
    String branchId,
    Map<String, dynamic> payload, {
    required bool allowOverwrite,
  }) async {
    if (payload['schemaVersion'] != 1 || payload['branchId'] != branchId ||
        payload['tables'] is! Map ||
        (payload['deletions'] != null && payload['deletions'] is! List)) {
      throw const FormatException('Sync snapshot version/branch invalid hai.');
    }
    final tables = Map<String, dynamic>.from(payload['tables'] as Map);
    final rawDeletions = (payload['deletions'] as List?) ?? const [];
    final prepared = <String, List<Map<String, Object?>>>{};
    for (final entry in tables.entries) {
      if (!_domainTables.contains(entry.key) || entry.value is! List) {
        throw FormatException('Sync snapshot table not allowed: ${entry.key}');
      }
      final rows = <Map<String, Object?>>[];
      for (final raw in entry.value as List) {
        if (raw is! Map || raw['id'] is! String || (raw['id'] as String).isEmpty) {
          throw FormatException('Invalid row in ${entry.key}.');
        }
        final row = Map<String, Object?>.from(raw);
        if (row['branch_id'] != null && row['branch_id'] != branchId) {
          throw const FormatException('Cross-branch sync row rejected.');
        }
        rows.add(row);
      }
      prepared[entry.key] = rows;
    }

    // Every row must resolve to the same branch through its parent chain.
    for (final entry in prepared.entries) {
      for (final row in entry.value) {
        if (!await _belongsToBranch(txn, entry.key, row, branchId, prepared)) {
          throw StateError('Sync row branch ownership could not be verified: ${entry.key}.');
        }
      }
    }

    final deletions = <Map<String, Object?>>[];
    for (final raw in rawDeletions) {
      if (raw is! Map || raw['table'] is! String || raw['row'] is! Map) {
        throw const FormatException('Invalid sync deletion record.');
      }
      final table = raw['table'] as String;
      final row = Map<String, Object?>.from(raw['row'] as Map);
      if (!_domainTables.contains(table) || row['id'] is! String) {
        throw const FormatException('Sync deletion table/ID is not allowed.');
      }
      if (row['branch_id'] != null && row['branch_id'] != branchId) {
        throw const FormatException('Cross-branch sync deletion rejected.');
      }
      deletions.add({'table': table, 'row': row});
    }

    // Preflight all rows before writing anything: conflicts never partially apply a batch.
    for (final entry in prepared.entries) {
      for (final row in entry.value) {
        final local = await txn.query(entry.key, where: 'id = ?', whereArgs: [row['id']], limit: 1);
        if (local.isNotEmpty && !_sameRow(local.first, row) && !allowOverwrite) {
          return {'local': local.first, 'remote': row, 'table': entry.key};
        }
      }
    }

    for (final deletion in deletions) {
      final table = deletion['table']! as String;
      final row = deletion['row']! as Map<String, Object?>;
      final local = await txn.query(table, where: 'id = ?', whereArgs: [row['id']], limit: 1);
      if (local.isEmpty) continue;
      if (!await _belongsToBranch(txn, table, local.first, branchId, prepared)) {
        throw const FormatException('Cross-branch sync deletion rejected.');
      }
      if (!allowOverwrite && !_sameRow(local.first, row)) {
        return {'local': local.first, 'remote': {'deletion': deletion}, 'table': table};
      }
    }

    for (final entry in prepared.entries) {
      for (final original in entry.value) {
        final row = await _nullMissingOptionalForeignKeys(txn, entry.key, original);
        final local = await txn.query(entry.key, columns: ['id'], where: 'id = ?', whereArgs: [row['id']], limit: 1);
        if (local.isEmpty) {
          await txn.insert(entry.key, row, conflictAlgorithm: ConflictAlgorithm.abort);
        } else if (allowOverwrite) {
          row.remove('id');
          await txn.update(entry.key, row, where: 'id = ?', whereArgs: [original['id']]);
        }
      }
    }
    for (final deletion in deletions) {
      final table = deletion['table']! as String;
      final row = deletion['row']! as Map<String, Object?>;
      await txn.delete(table, where: 'id = ?', whereArgs: [row['id']]);
    }
    return null;
  }

  Future<bool> _belongsToBranch(
    Transaction txn,
    String table,
    Map<String, Object?> row,
    String branchId,
    Map<String, List<Map<String, Object?>>> prepared,
  ) async {
    if (row['branch_id'] != null) return row['branch_id'] == branchId;

    Future<Map<String, Object?>?> find(String parentTable, Object? id) async {
      if (id is! String || id.isEmpty) return null;
      for (final candidate in prepared[parentTable] ?? const <Map<String, Object?>>[]) {
        if (candidate['id'] == id) return candidate;
      }
      final rows = await txn.query(parentTable, where: 'id = ?', whereArgs: [id], limit: 1);
      return rows.isEmpty ? null : rows.first;
    }

    switch (table) {
      case 'branches':
        return row['id'] == branchId;
      case 'businesses':
        final branchRows = await txn.query('branches', columns: ['id'],
          where: 'id = ? AND business_id = ?', whereArgs: [branchId, row['id']], limit: 1);
        return branchRows.isNotEmpty;
      case 'app_settings':
      case 'categories':
      case 'menu_items':
      case 'halls':
      case 'order_takers':
      case 'customers':
      case 'kitchen_departments':
      case 'printer_profiles':
      case 'ingredients':
      case 'suppliers':
      case 'purchase_orders':
      case 'expense_categories':
      case 'expenses':
      case 'orders':
      case 'cash_drawers':
      case 'bills':
        return row['branch_id'] == branchId;
      case 'item_variants':
      case 'modifier_groups':
      case 'item_prices':
        final item = await find('menu_items', row['item_id']);
        return item?['branch_id'] == branchId;
      case 'modifiers':
        final group = await find('modifier_groups', row['group_id']);
        if (group == null) return false;
        final item = await find('menu_items', group['item_id']);
        return item?['branch_id'] == branchId;
      case 'refunds':
        final bill = await find('bills', row['bill_id']);
        return bill?['branch_id'] == branchId;
      case 'dining_tables':
        final hall = await find('halls', row['hall_id']);
        return hall?['branch_id'] == branchId;
      case 'order_items':
        final order = await find('orders', row['order_id']);
        return order?['branch_id'] == branchId;
      case 'order_item_modifiers':
        final item = await find('order_items', row['order_item_id']);
        if (item == null) return false;
        final order = await find('orders', item['order_id']);
        return order?['branch_id'] == branchId;
      case 'bill_orders':
        final bill = await find('bills', row['bill_id']);
        final order = await find('orders', row['order_id']);
        return bill?['branch_id'] == branchId && order?['branch_id'] == branchId;
      case 'bill_items':
      case 'bill_adjustments':
      case 'payments':
        final bill = await find('bills', row['bill_id']);
        return bill?['branch_id'] == branchId;
      case 'kot_tickets':
        final order = await find('orders', row['order_id']);
        return order?['branch_id'] == branchId;
      case 'kot_items':
        final ticket = await find('kot_tickets', row['kot_ticket_id']);
        if (ticket == null) return false;
        final order = await find('orders', ticket['order_id']);
        return order?['branch_id'] == branchId;
      case 'stock_movements':
        final ingredient = await find('ingredients', row['ingredient_id']);
        return ingredient?['branch_id'] == branchId;
      case 'purchase_lines':
        final purchase = await find('purchase_orders', row['purchase_order_id']);
        return purchase?['branch_id'] == branchId;
      case 'recipes':
        final item = await find('menu_items', row['menu_item_id']);
        return item?['branch_id'] == branchId;
      case 'recipe_lines':
        final recipe = await find('recipes', row['recipe_id']);
        if (recipe == null) return false;
        final item = await find('menu_items', recipe['menu_item_id']);
        return item?['branch_id'] == branchId;
      case 'loyalty_transactions':
        final customer = await find('customers', row['customer_id']);
        return customer?['branch_id'] == branchId;
      default:
        return false;
    }
  }

  bool _sameRow(Map<String, Object?> local, Map<String, Object?> remote) {
    for (final entry in remote.entries) {
      if (local[entry.key] != entry.value) return false;
    }
    return true;
  }

  Future<Map<String, Object?>> _nullMissingOptionalForeignKeys(
    Transaction txn,
    String table,
    Map<String, Object?> source,
  ) async {
    final row = Map<String, Object?>.from(source);
    final foreignKeys = await txn.rawQuery('PRAGMA foreign_key_list("$table")');
    final columns = await txn.rawQuery('PRAGMA table_info("$table")');
    for (final fk in foreignKeys) {
      final column = fk['from'] as String;
      final value = row[column];
      if (value == null) continue;
      final targetTable = fk['table'] as String;
      final targetColumn = fk['to'] as String;
      final found = await txn.query(targetTable, columns: [targetColumn],
        where: '$targetColumn = ?', whereArgs: [value], limit: 1);
      if (found.isNotEmpty) continue;
      final columnInfo = columns.firstWhere((c) => c['name'] == column);
      if ((columnInfo['notnull'] as int) == 0 &&
          const {'users', 'shifts'}.contains(targetTable)) {
        // Staff identities and cash shifts are installation-local by design.
        row[column] = null;
      } else {
        // Keep the event pending until its synced parent arrives; never
        // silently detach menu, order, inventory or billing relationships.
        throw StateError('Sync dependency missing: $table.$column references $targetTable.');
      }
    }
    return row;
  }

  Future<void> _setApplyingRemote(Transaction txn, bool enabled) async {
    await txn.execute('''CREATE TABLE IF NOT EXISTS sync_control (
      id INTEGER PRIMARY KEY CHECK(id = 1),
      applying_remote INTEGER NOT NULL DEFAULT 0
    )''');
    await txn.insert('sync_control', {'id': 1, 'applying_remote': 0},
      conflictAlgorithm: ConflictAlgorithm.ignore);
    await txn.update('sync_control', {'applying_remote': enabled ? 1 : 0},
      where: 'id = ?', whereArgs: [1]);
  }

  Future<void> resolveConflict(
    String conflictId, {
    required String branchId,
    required bool useRemote,
  }) async {
    await database.transaction((txn) async {
      final rows = await txn.query('sync_conflicts',
        where: "id = ? AND status = ? AND json_extract(remote_payload, '\$.branchId') = ?",
        whereArgs: [conflictId, 'open', branchId], limit: 1);
      if (rows.isEmpty) throw StateError('Open conflict is not in the active branch.');
      final conflict = rows.first;
      if (useRemote) {
        final payload = jsonDecode(conflict['remote_payload']! as String);
        if (payload is! Map<String, dynamic>) throw const FormatException('Conflict remote payload invalid hai.');
        final targetBranchId = payload['branchId'];
        if (targetBranchId is! String || targetBranchId != branchId) {
          throw const FormatException('Conflict branch does not match the active branch.');
        }
        final branchRows = await txn.query('branches', columns: ['id'], where: 'id = ?', whereArgs: [targetBranchId], limit: 1);
        if (branchRows.isEmpty) throw StateError('Conflict branch missing hai.');
        await txn.update('sync_control', {'applying_remote': 1}, where: 'id = ?', whereArgs: [1]);
        final result = await _applySnapshot(txn, targetBranchId, payload, allowOverwrite: true);
        await txn.update('sync_control', {'applying_remote': 0}, where: 'id = ?', whereArgs: [1]);
        if (result != null) throw StateError('Remote conflict apply nahi ho saka.');
      }
      await txn.update('sync_inbox', {'result': 'applied'},
        where: 'event_uuid = ?', whereArgs: [conflict['event_uuid']]);
      await txn.update('sync_conflicts', {
        'status': useRemote ? 'resolved_remote' : 'resolved_local',
        'resolved_at': DateTime.now().toUtc().toIso8601String(),
      }, where: 'id = ?', whereArgs: [conflictId]);
    });
  }

  Future<List<Map<String, Object?>>> conflicts(String branchId) =>
      database.raw.rawQuery("""
        SELECT * FROM sync_conflicts
        WHERE status = ? AND json_extract(remote_payload, '\$.branchId') = ?
        ORDER BY rowid DESC
      """, ['open', branchId]);

  Future<Map<String, int>> summary(String branchId) async {
    final devices = await database.raw.rawQuery('SELECT COUNT(*) AS n FROM devices WHERE branch_id=?', [branchId]);
    final pending = await database.raw.rawQuery('SELECT COUNT(*) AS n FROM sync_outbox o JOIN devices d ON d.id=o.device_id WHERE d.branch_id=? AND o.synced_at IS NULL', [branchId]);
    final conflicts = await database.raw.rawQuery("SELECT COUNT(*) AS n FROM sync_conflicts WHERE status='open' AND json_extract(remote_payload, '\$.branchId')=?", [branchId]);
    return {'devices': devices.first['n']! as int, 'pending': pending.first['n']! as int, 'conflicts': conflicts.first['n']! as int};
  }

  Future<List<String>> pushPendingBatch({
    required String branchId,
    required String deviceId,
    required Uri serverUri,
    required String pairingToken,
    int limit = 100,
  }) async {
    final deviceRows = await database.raw.query('devices',
      where: 'id = ? AND branch_id = ?', whereArgs: [deviceId, branchId], limit: 1);
    if (deviceRows.isEmpty) throw StateError('Selected device is not registered in this branch.');
    final rows = await pending(deviceId, limit: limit);
    if (rows.isEmpty) return const <String>[];
    final events = rows.map((row) => <String, Object?>{
      'eventUuid': row['event_uuid'], 'aggregateType': row['aggregate_type'],
      'aggregateId': row['aggregate_id'], 'payloadJson': row['payload_json'],
      'createdAt': row['created_at'],
    }).toList(growable: false);
    final accepted = await const SyncTransportClient().push(
      serverUri: serverUri, token: pairingToken, branchId: branchId,
      deviceId: deviceId, events: events,
    );
    final sentIds = rows.map((row) => row['event_uuid']! as String).toSet();
    if (accepted.any((id) => !sentIds.contains(id))) {
      throw const FormatException('Sync server ne unknown event IDs accept kiye.');
    }
    await markSynced(accepted);
    if (accepted.isNotEmpty) {
      await database.raw.update('devices',
        {'last_seen_at': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND branch_id = ?', whereArgs: [deviceId, branchId]);
    }
    return accepted;
  }
}
