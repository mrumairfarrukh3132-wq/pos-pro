import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/core/database/sync_change_tracking.dart';

void main() {
  late Directory temp;
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-pro-change-log-');
    db = await openDatabase('${temp.path}/changes.db', version: 1, onCreate: (db, version) async {
      await db.execute('CREATE TABLE businesses (id TEXT PRIMARY KEY, name TEXT NOT NULL)');
      await db.execute('CREATE TABLE branches (id TEXT PRIMARY KEY, business_id TEXT NOT NULL)');
      await db.execute('CREATE TABLE categories (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL, name TEXT NOT NULL)');
      await db.execute('CREATE TABLE menu_items (id TEXT PRIMARY KEY, branch_id TEXT NOT NULL, category_id TEXT, name TEXT NOT NULL)');
      await db.execute('CREATE TABLE item_variants (id TEXT PRIMARY KEY, item_id TEXT NOT NULL, name TEXT NOT NULL)');
    });
    await SyncChangeTracking.install(db);
  });

  tearDown(() async {
    await db.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('tracks branch settings and menu master inserts, updates and hard deletes', () async {
    await db.insert('businesses', {'id': 'business-1', 'name': 'Cafe'});
    await db.insert('branches', {'id': 'branch-1', 'business_id': 'business-1'});
    await db.insert('categories', {'id': 'category-1', 'branch_id': 'branch-1', 'name': 'Drinks'});
    await db.insert('menu_items', {'id': 'item-1', 'branch_id': 'branch-1', 'category_id': 'category-1', 'name': 'Tea'});
    await db.insert('item_variants', {'id': 'variant-1', 'item_id': 'item-1', 'name': 'Large'});
    await db.update('menu_items', {'name': 'Karak Tea'}, where: 'id = ?', whereArgs: ['item-1']);
    await db.delete('item_variants', where: 'id = ?', whereArgs: ['variant-1']);

    final changes = await db.query('sync_change_log', orderBy: 'rowid');
    expect(changes.any((row) => row['table_name'] == 'businesses' && row['branch_id'] == 'branch-1'), isTrue);
    expect(changes.any((row) => row['table_name'] == 'categories' && row['operation'] == 'upsert'), isTrue);
    expect(changes.where((row) => row['table_name'] == 'menu_items'), hasLength(2));
    expect(changes.any((row) => row['table_name'] == 'item_variants' && row['operation'] == 'delete'), isTrue);
    final lastItem = changes.where((row) => row['table_name'] == 'menu_items').last;
    expect(lastItem['payload_json'], contains('Karak Tea'));
    final deletedVariant = changes.firstWhere((row) => row['table_name'] == 'item_variants' && row['operation'] == 'delete');
    expect(deletedVariant['payload_json'], contains('variant-1'));
  });

  test('remote apply flag prevents echo events from being logged', () async {
    await db.insert('branches', {'id': 'branch-1', 'business_id': 'business-1'});
    await db.update('sync_control', {'applying_remote': 1}, where: 'id = ?', whereArgs: [1]);
    await db.insert('categories', {'id': 'category-1', 'branch_id': 'branch-1', 'name': 'Food'});
    await db.update('sync_control', {'applying_remote': 0}, where: 'id = ?', whereArgs: [1]);
    expect(await db.query('sync_change_log', where: 'table_name = ?', whereArgs: ['categories']), isEmpty);
  });
}
