import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/features/backup/backup_database_service.dart';

void main() {
  late Directory temp;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-pro-backup-test-');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<File> makeDatabase(String name, String value) async {
    final file = File('${temp.path}/$name');
    final db = await openDatabase(file.path, version: 5, onCreate: (db, version) async {
      await db.execute('CREATE TABLE businesses (id TEXT PRIMARY KEY, name TEXT NOT NULL)');
      await db.execute('CREATE TABLE branches (id TEXT PRIMARY KEY, name TEXT NOT NULL)');
      await db.execute('CREATE TABLE bills (id TEXT PRIMARY KEY, total_minor INTEGER NOT NULL)');
      await db.execute('CREATE TABLE dining_tables (id TEXT PRIMARY KEY, name TEXT NOT NULL)');
      await db.insert('businesses', {'id': 'b1', 'name': value});
    });
    await db.close();
    return file;
  }

  test('validates and restores a real SQLite backup file', () async {
    final backup = await makeDatabase('backup.db', 'Restored business');
    final target = await makeDatabase('current.db', 'Old business');

    await BackupDatabaseService.validate(backup);
    await BackupDatabaseService.restore(
      candidate: backup,
      targetPath: target.path,
      reopen: () async {
        final restored = await openDatabase(target.path, readOnly: true);
        final rows = await restored.query('businesses');
        expect(rows.single['name'], 'Restored business');
        await restored.close();
      },
    );
    expect(await File('${target.path}.restore-rollback').exists(), isFalse);
  });

  test('rolls back to the previous database if reopening restored file fails', () async {
    final backup = await makeDatabase('backup.db', 'New business');
    final target = await makeDatabase('current.db', 'Old business');
    var attempts = 0;

    await expectLater(
      BackupDatabaseService.restore(
        candidate: backup,
        targetPath: target.path,
        reopen: () async {
          attempts++;
          if (attempts == 1) throw StateError('simulated reopen failure');
          final restored = await openDatabase(target.path, readOnly: true);
          final rows = await restored.query('businesses');
          expect(rows.single['name'], 'Old business');
          await restored.close();
        },
      ),
      throwsA(isA<StateError>()),
    );
    expect(attempts, 2);
  });

  test('rejects corrupt backup before touching current database', () async {
    final target = await makeDatabase('current.db', 'Keep this');
    final corrupt = File('${temp.path}/corrupt.db')..writeAsBytesSync([1, 2, 3, 4]);
    await expectLater(BackupDatabaseService.validate(corrupt), throwsA(anything));
    final current = await openDatabase(target.path, readOnly: true);
    expect((await current.query('businesses')).single['name'], 'Keep this');
    await current.close();
  });
}
