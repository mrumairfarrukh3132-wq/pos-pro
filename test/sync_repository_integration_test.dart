import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/sync/sync_repository.dart';

void main() {
  late Directory temp;
  late Database raw;
  late PosDatabase database;
  late SyncRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-pro-sync-test-');
    raw = await openDatabase('${temp.path}/sync.db', version: 1, onConfigure: (db) async {
      await db.execute('PRAGMA foreign_keys = ON');
    }, onCreate: (db, version) async {
      await db.execute('CREATE TABLE branches (id TEXT PRIMARY KEY)');
      await db.execute('CREATE TABLE devices (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL, device_name TEXT NOT NULL, device_role TEXT NOT NULL, last_seen_at TEXT)');
      await db.execute('CREATE TABLE sync_inbox (id TEXT PRIMARY KEY, event_uuid TEXT UNIQUE, source_device_id TEXT, received_at TEXT, result TEXT, payload_json TEXT, aggregate_type TEXT, aggregate_id TEXT)');
      await db.execute('CREATE TABLE sync_conflicts (id TEXT PRIMARY KEY, event_uuid TEXT, aggregate_type TEXT, aggregate_id TEXT, local_payload TEXT, remote_payload TEXT, status TEXT, resolved_at TEXT)');
      await db.execute('CREATE TABLE sync_control (id INTEGER PRIMARY KEY, applying_remote INTEGER NOT NULL DEFAULT 0)');
      await db.insert('sync_control', {'id': 1, 'applying_remote': 0});
      await db.execute('CREATE TABLE categories (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id), name TEXT NOT NULL)');
      await db.execute('CREATE TABLE menu_items (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id), category_id TEXT REFERENCES categories(id), name TEXT NOT NULL)');
      await db.execute('CREATE TABLE orders (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id), order_no INTEGER NOT NULL, order_type TEXT NOT NULL, table_id TEXT, customer_id TEXT, order_taker_id TEXT, status TEXT NOT NULL, opened_at TEXT NOT NULL, updated_at TEXT NOT NULL)');
      await db.execute('CREATE TABLE bills (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id), order_id TEXT NOT NULL REFERENCES orders(id), bill_no INTEGER NOT NULL, subtotal_minor INTEGER NOT NULL, discount_minor INTEGER NOT NULL, tax_minor INTEGER NOT NULL, service_charge_minor INTEGER NOT NULL, total_minor INTEGER NOT NULL, status TEXT NOT NULL, created_at TEXT NOT NULL, posted_at TEXT)');
      await db.insert('branches', {'id': 'branch-1'});
      await db.insert('branches', {'id': 'branch-2'});
    });
    database = PosDatabase.forTesting(raw);
    repository = SyncRepository(database);
  });

  tearDown(() async {
    await raw.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Map<String, Object?> snapshot({String orderStatus = 'open'}) => {
    'schemaVersion': 1,
    'branchId': 'branch-1',
    'tables': {
      'orders': [{
        'id': 'order-1', 'branch_id': 'branch-1', 'order_no': 1,
        'order_type': 'takeaway', 'table_id': null, 'customer_id': null,
        'order_taker_id': null, 'status': orderStatus,
        'opened_at': '2026-12-27T10:00:00.000Z',
        'updated_at': '2026-12-27T10:00:00.000Z',
      }],
      'bills': [{
        'id': 'bill-1', 'branch_id': 'branch-1', 'order_id': 'order-1',
        'bill_no': 1, 'subtotal_minor': 5000, 'discount_minor': 0,
        'tax_minor': 0, 'service_charge_minor': 0, 'total_minor': 5000,
        'status': 'paid', 'created_at': '2026-12-27T10:00:00.000Z',
        'posted_at': '2026-12-27T10:00:00.000Z',
      }],
    },
  };

  Map<String, Object?> event(String id, Map<String, Object?> payload) => {
    'eventUuid': id,
    'aggregateType': 'order_checkout',
    'aggregateId': 'order-1',
    'payloadJson': jsonEncode(payload),
    'createdAt': '2026-12-27T10:00:00.000Z',
  };

  test('applies incoming order and bill atomically and acknowledges only after apply', () async {
    final accepted = await repository.acceptTransportEvents(
      'remote-device', 'branch-1', [event('event-1', snapshot())],
    );
    expect(accepted, ['event-1']);
    expect((await raw.query('orders')).single['id'], 'order-1');
    expect((await raw.query('bills')).single['total_minor'], 5000);
    expect((await raw.query('sync_inbox')).single['result'], 'applied');
  });

  test('duplicate event is idempotent and returns acknowledgement after apply', () async {
    final incoming = event('event-2', snapshot());
    await repository.acceptTransportEvents('remote-device', 'branch-1', [incoming]);
    final duplicate = await repository.acceptTransportEvents('remote-device', 'branch-1', [incoming]);
    expect(duplicate, ['event-2']);
    expect(await raw.rawQuery('SELECT COUNT(*) AS n FROM orders'), [ {'n': 1} ]);
    expect(await raw.rawQuery('SELECT COUNT(*) AS n FROM bills'), [ {'n': 1} ]);
  });

  test('records a conflict and applies remote snapshot only after explicit resolution', () async {
    await raw.insert('orders', {
      'id': 'order-1', 'branch_id': 'branch-1', 'order_no': 1,
      'order_type': 'takeaway', 'status': 'closed',
      'opened_at': '2026-12-27T10:00:00.000Z',
      'updated_at': '2026-12-27T10:01:00.000Z',
    });
    final accepted = await repository.acceptTransportEvents(
      'remote-device', 'branch-1', [event('event-3', snapshot())],
    );
    expect(accepted, isEmpty);
    final conflicts = await repository.conflicts('branch-1');
    expect(conflicts, hasLength(1));
    expect(await repository.conflicts('branch-2'), isEmpty);
    expect((await raw.query('orders')).single['status'], 'closed');
    await expectLater(
      repository.resolveConflict(
        conflicts.single['id']! as String,
        branchId: 'branch-2',
        useRemote: true,
      ),
      throwsStateError,
    );

    await repository.resolveConflict(conflicts.single['id']! as String, branchId: 'branch-1', useRemote: true);
    expect((await raw.query('orders')).single['status'], 'open');
    expect((await raw.query('bills')).single['total_minor'], 5000);
    final retry = await repository.acceptTransportEvents(
      'remote-device', 'branch-1', [event('event-3', snapshot())],
    );
    expect(retry, ['event-3']);
  });

  test('rejects a payload that targets a different branch', () async {
    final wrongBranch = snapshot()..['branchId'] = 'branch-2';
    await expectLater(
      repository.acceptTransportEvents('remote-device', 'branch-1', [event('event-4', wrongBranch)]),
      throwsA(isA<FormatException>()),
    );
    expect(await raw.query('orders'), isEmpty);
  });
  test('applies branch-scoped master record hard deletions', () async {
    await raw.insert('categories', {'id': 'category-1', 'branch_id': 'branch-1', 'name': 'Drinks'});
    final payload = {
      'schemaVersion': 1,
      'branchId': 'branch-1',
      'tables': <String, Object?>{},
      'deletions': [
        {
          'table': 'categories',
          'row': {'id': 'category-1', 'branch_id': 'branch-1', 'name': 'Drinks'},
        },
      ],
    };
    final accepted = await repository.acceptTransportEvents(
      'remote-device', 'branch-1', [event('event-delete-1', payload)],
    );
    expect(accepted, ['event-delete-1']);
    expect(await raw.query('categories'), isEmpty);
  });

  test('rejects a master deletion targeting a different branch', () async {
    await raw.insert('branches', {'id': 'branch-2'});
    await raw.insert('categories', {'id': 'category-2', 'branch_id': 'branch-2', 'name': 'Private'});
    final payload = {
      'schemaVersion': 1,
      'branchId': 'branch-1',
      'tables': <String, Object?>{},
      'deletions': [
        {
          'table': 'categories',
          'row': {'id': 'category-2', 'branch_id': 'branch-2', 'name': 'Private'},
        },
      ],
    };
    await expectLater(
      repository.acceptTransportEvents('remote-device', 'branch-1', [event('event-delete-2', payload)]),
      throwsA(isA<FormatException>()),
    );
    expect((await raw.query('categories')).single['id'], 'category-2');
  });

  test('retries child events after their parent arrives later in the same batch', () async {
    final childPayload = {
      'schemaVersion': 1,
      'branchId': 'branch-1',
      'tables': {
        'menu_items': [
          {
            'id': 'item-after-parent',
            'branch_id': 'branch-1',
            'category_id': 'category-after-parent',
            'name': 'Tea',
          },
        ],
      },
    };
    final parentPayload = {
      'schemaVersion': 1,
      'branchId': 'branch-1',
      'tables': {
        'categories': [
          {
            'id': 'category-after-parent',
            'branch_id': 'branch-1',
            'name': 'Drinks',
          },
        ],
      },
    };
    final accepted = await repository.acceptTransportEvents(
      'remote-device',
      'branch-1',
      [
        event('event-child-first', childPayload),
        event('event-parent-second', parentPayload),
      ],
    );
    expect(accepted.toSet(), {'event-child-first', 'event-parent-second'});
    expect((await raw.query('menu_items')).single['category_id'], 'category-after-parent');
  });

  test('waits for missing synced parent instead of dropping optional relationship', () async {
    final payload = {
      'schemaVersion': 1,
      'branchId': 'branch-1',
      'tables': {
        'menu_items': [
          {'id': 'item-1', 'branch_id': 'branch-1', 'category_id': 'category-later', 'name': 'Tea'},
        ],
      },
    };
    final accepted = await repository.acceptTransportEvents(
      'remote-device', 'branch-1', [event('event-parent-wait', payload)],
    );
    expect(accepted, isEmpty);
    expect(await raw.query('menu_items'), isEmpty);

    await raw.insert('categories', {'id': 'category-later', 'branch_id': 'branch-1', 'name': 'Drinks'});
    await repository.applyPendingEvents('branch-1');
    expect((await raw.query('menu_items')).single['category_id'], 'category-later');
  });

}
