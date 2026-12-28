import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/core/database/database_migrations.dart';

void main() {
  late Directory temp;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-pro-migration-test-');
  });
  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('upgrades schema v1 through latest v8 and preserves bill links', () async {
    final db = await openDatabase('${temp.path}/legacy.db', version: 1, onCreate: (db, version) async {
      await db.execute('CREATE TABLE branches (id TEXT PRIMARY KEY)');
      await db.execute('CREATE TABLE kitchen_departments (id TEXT PRIMARY KEY, branch_id TEXT)');
      await db.execute('CREATE TABLE menu_items (id TEXT PRIMARY KEY)');
      await db.execute('CREATE TABLE orders (id TEXT PRIMARY KEY, branch_id TEXT, order_no INTEGER, order_taker_id TEXT)');
      await db.execute('CREATE TABLE order_takers (id TEXT PRIMARY KEY, user_id TEXT)');
      await db.execute('CREATE TABLE order_items (id TEXT PRIMARY KEY, order_id TEXT)');
      await db.execute('CREATE TABLE bills (id TEXT PRIMARY KEY, order_id TEXT)');
      await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, branch_id TEXT, display_name TEXT NOT NULL, pin_hash TEXT, password_hash TEXT, is_active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL)');
      await db.execute('CREATE TABLE sync_inbox (id TEXT PRIMARY KEY, event_uuid TEXT, source_device_id TEXT, received_at TEXT, result TEXT)');
      await db.execute("INSERT INTO orders (id, branch_id, order_no) VALUES ('order-1', 'branch-1', 1)");
      await db.execute("INSERT INTO bills (id, order_id) VALUES ('bill-1', 'order-1')");
    });
    await DatabaseMigrations.upgrade(db, 1, DatabaseMigrations.latestVersion);
    final menuColumns = (await db.rawQuery('PRAGMA table_info(menu_items)')).map((r) => r['name']).toSet();
    final kitchenColumns = (await db.rawQuery('PRAGMA table_info(kitchen_departments)')).map((r) => r['name']).toSet();
    final orderColumns = (await db.rawQuery('PRAGMA table_info(orders)')).map((r) => r['name']).toSet();
    final userColumns = (await db.rawQuery('PRAGMA table_info(users)')).map((r) => r['name']).toSet();
    final itemColumns = (await db.rawQuery('PRAGMA table_info(order_items)')).map((r) => r['name']).toSet();
    final inboxColumns = (await db.rawQuery('PRAGMA table_info(sync_inbox)')).map((r) => r['name']).toSet();
    final profiles = await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='printer_profiles'");
    final billOrders = await db.query('bill_orders');
    expect(userColumns, contains('username'));
    expect(menuColumns, containsAll(['kitchen_department_id', 'prep_time_minutes']));
    expect(kitchenColumns, contains('printer_profile_id'));
    expect(orderColumns, containsAll(['source', 'created_by']));
    expect(itemColumns, contains('prep_time_minutes'));
    expect(inboxColumns, containsAll(['payload_json', 'aggregate_type', 'aggregate_id']));
    expect(profiles, hasLength(1));
    expect(billOrders, hasLength(1));
    expect(billOrders.single['bill_id'], 'bill-1');
    expect(billOrders.single['order_id'], 'order-1');
    await db.close();
  });
}
