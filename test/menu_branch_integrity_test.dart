import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/menu/menu_repository.dart';

void main() {
  late Directory directory;
  late Database raw;
  late PosDatabase database;
  late MenuRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pos_pro_active_branch_id': 'branch-b',
    });
    directory = await Directory.systemTemp.createTemp('pos-pro-menu-branch-');
    raw = await openDatabase(
      '\${directory.path}/menu.db',
      version: PosDatabase.schemaVersion,
      onCreate: (db, version) => PosDatabase.createSchemaForTesting(db),
    );
    database = PosDatabase.forTesting(raw);
    repository = MenuRepository(database);

    await raw.insert('businesses', {
      'id': 'business-1',
      'name': 'Test Restaurant',
      'currency_code': 'PKR',
      'locale': 'en_PK',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    for (final branch in ['branch-a', 'branch-b']) {
      await raw.insert('branches', {
        'id': branch,
        'business_id': 'business-1',
        'name': branch,
        'code': branch.toUpperCase(),
        'is_active': 1,
      });
      await raw.insert('categories', {
        'id': 'category-\$branch',
        'branch_id': branch,
        'name': 'Food \$branch',
        'sort_order': 1,
        'is_active': 1,
      });
      await raw.insert('kitchen_departments', {
        'id': 'station-category-\$branch',
        'branch_id': branch,
        'name': 'Food \$branch',
      });
      await raw.insert('menu_items', {
        'id': 'item-\$branch',
        'branch_id': branch,
        'category_id': 'category-\$branch',
        'kitchen_department_id': 'station-category-\$branch',
        'name': 'Burger \$branch',
        'description': '',
        'is_available': 1,
        'prep_time_minutes': 15,
      });
    }
    await raw.insert('kitchen_departments', {
      'id': 'station-custom-b',
      'branch_id': 'branch-b',
      'name': 'Grill',
    });
    await raw.update(
      'menu_items',
      {'kitchen_department_id': 'station-custom-b'},
      where: 'id = ?',
      whereArgs: ['item-branch-b'],
    );
  });

  tearDown(() async {
    await database.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('menu loads the selected branch and preserves custom kitchen station', () async {
    final menu = await repository.load();
    expect(menu.branchId, 'branch-b');
    expect(menu.items.map((item) => item.id), ['item-branch-b']);
    expect(menu.items.single.kitchenDepartmentId, 'station-custom-b');
    final stored = await raw.query(
      'menu_items',
      columns: ['kitchen_department_id'],
      where: 'id = ?',
      whereArgs: ['item-branch-b'],
    );
    expect(stored.single['kitchen_department_id'], 'station-custom-b');
  });

  test('menu item from another branch cannot be edited', () async {
    await expectLater(
      repository.saveItem(
        id: 'item-branch-a',
        branchId: 'branch-b',
        name: 'Changed item',
        categoryId: '',
        channelPrices: const {},
        description: '',
        available: true,
        prepTimeMinutes: 15,
        variants: const [],
        addons: const [],
      ),
      throwsStateError,
    );
    final rows = await raw.query(
      'menu_items',
      columns: ['name'],
      where: 'id = ?',
      whereArgs: ['item-branch-a'],
    );
    expect(rows.single['name'], 'Burger branch-a');
  });
}
