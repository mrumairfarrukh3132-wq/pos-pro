import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../../core/database/pos_database.dart';

class BackupDatabaseService {
  static const requiredTables = {'businesses', 'branches', 'bills', 'dining_tables'};

  static Future<void> validate(File candidate) async {
    if (!await candidate.exists() || await candidate.length() == 0) {
      throw const FormatException('Selected backup file read nahi ho saki.');
    }
    final checkDb = await openDatabase(candidate.path, readOnly: true);
    try {
      final integrity = await checkDb.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Backup database integrity check fail ho gaya.');
      }
      final foreignKeyErrors = await checkDb.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyErrors.isNotEmpty) {
        throw const FormatException('Backup database mein foreign-key errors hain.');
      }
      final versionRows = await checkDb.rawQuery('PRAGMA user_version');
      final version = (versionRows.first.values.first as num).toInt();
      if (version < 1 || version > PosDatabase.schemaVersion) {
        throw FormatException('Unsupported backup schema version: $version');
      }
      final tables = await checkDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final names = tables.map((row) => row['name'] as String).toSet();
      for (final required in requiredTables) {
        if (!names.contains(required)) {
          throw FormatException('Backup mein required table missing hai: $required');
        }
      }
    } finally {
      await checkDb.close();
    }
  }

  static Future<void> restore({
    required File candidate,
    required String targetPath,
    required Future<void> Function() reopen,
  }) async {
    await validate(candidate);
    final target = File(targetPath);
    final rollback = File('$targetPath.restore-rollback');
    if (await target.exists()) await target.copy(rollback.path);
    await _removeSidecars(targetPath);
    try {
      await candidate.copy(targetPath);
      await reopen();
      if (await rollback.exists()) await rollback.delete();
    } catch (_) {
      await _removeSidecars(targetPath);
      if (await rollback.exists()) {
        await rollback.copy(targetPath);
        await reopen();
      }
      rethrow;
    }
  }

  static Future<void> _removeSidecars(String path) async {
    for (final suffix in ['-wal', '-shm']) {
      final sidecar = File('$path$suffix');
      if (await sidecar.exists()) await sidecar.delete();
    }
  }
}
