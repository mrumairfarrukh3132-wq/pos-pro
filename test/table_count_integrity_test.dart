import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/tables/tables_repository.dart';

void main() {
  late Directory directory;
  late Database raw;
  late PosDatabase database;
  late TablesRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pos_pro_active_branch_id': 'branch-1',
    });
    directory = await Directory.systemTemp.createTemp('pos-pro-table-count-');
    raw = await openDatabase(
      '\${directory.path}/tables.db',
      version: PosDatabase.schemaVersion,
      onCreate: (db, version) => PosDatabase.createSchemaForTesting(db),
    );
    database = PosDatabase.forTesting(raw);
    repository = TablesRepository(database);
    await raw.insert('businesses', {
      'id': 'business-1',
      'name': 'Test',
      'currency_code': 'PKR',
      'locale': 'en_PK',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await raw.insert('branches', {
      'id': 'branch-1',
      'business_id': 'business-1',
      'name': 'Main',
      'code': 'MAIN',
      'is_active': 1,
    });
  });

  tearDown(() async {
    await database.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('reducing table count keeps the first nine tables and blocks occupied table removal', () async {
    await repository.addHall('branch-1', 'Main Hall', 12);
    final hall = (await raw.query('halls')).single;
    final hallId = hall['id']! as String;

    await repository.updateHall(
      hallId: hallId,
      branchId: 'branch-1',
      name: 'Main Hall',
      tableCount: 9,
    );
    final tables = await raw.query(
      'dining_tables',
      where: 'hall_id = ?',
      whereArgs: [hallId],
      orderBy: 'rowid ASC',
    );
    expect(tables.take(9).every((row) => row['is_active'] == 1), isTrue);
    expect(tables.skip(9).every((row) => row['is_active'] == 0), isTrue);

    await raw.update(
      'dining_tables',
      {'status': 'occupied'},
      where: 'id = ?',
      whereArgs: [tables[8]['id']],
    );
    await expectLater(
      repository.updateHall(
        hallId: hallId,
        branchId: 'branch-1',
        name: 'Main Hall',
        tableCount: 8,
      ),
      throwsStateError,
    );
    final savedHall = (await raw.query('halls', where: 'id = ?', whereArgs: [hallId])).single;
    expect(savedHall['table_count'], 9);
    final ninth = (await raw.query(
      'dining_tables',
      where: 'id = ?',
      whereArgs: [tables[8]['id']],
    )).single;
    expect(ninth['is_active'], 1);
  });
}
