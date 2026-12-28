import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/core/database/pos_database.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('fresh POS PRO database creates every table and sync trigger', () async {
    final directory = await Directory.systemTemp.createTemp('pos-pro-schema-');
    final db = await openDatabase(
      '${directory.path}/fresh.db',
      version: PosDatabase.schemaVersion,
      onCreate: (database, version) =>
          PosDatabase.createSchemaForTesting(database),
    );
    try {
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final names = tables.map((row) => row['name'] as String).toSet();
      expect(names, containsAll({
        'businesses', 'branches', 'users', 'menu_items',
        'kitchen_departments', 'orders', 'order_items', 'bills',
        'bill_orders', 'payments', 'sync_change_log', 'sync_control',
      }));

      final menuColumns = await db.rawQuery('PRAGMA table_info(menu_items)');
      expect(
        menuColumns.map((row) => row['name']),
        contains('kitchen_department_id'),
      );

      final triggers = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='trigger' AND name LIKE 'pos_sync_%'",
      );
      expect(triggers, isNotEmpty);

      final integrity = await db.rawQuery('PRAGMA integrity_check');
      expect(integrity.single.values.single, 'ok');
      final foreignKeys = await db.rawQuery('PRAGMA foreign_key_check');
      expect(foreignKeys, isEmpty);
    } finally {
      await db.close();
      await directory.delete(recursive: true);
    }
  });
}
