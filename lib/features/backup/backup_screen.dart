import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/database/database_provider.dart';
import '../../core/database/pos_database.dart';
import '../settings/restaurant_profile_provider.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _busy = false;
  String? _message;

  Future<void> _export() async {
    setState(() { _busy = true; _message = null; });
    try {
      final db = await ref.read(posDatabaseProvider.future);
      await db.raw.execute('PRAGMA wal_checkpoint(FULL)');
      final source = File(db.path);
      if (!await source.exists()) throw StateError('Local database file nahi mili.');
      final bytes = await source.readAsBytes();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save POS PRO backup',
        fileName: 'POS_PRO_backup_$stamp.db',
        type: FileType.custom,
        allowedExtensions: ['db'],
        bytes: bytes,
      );
      if (saved == null) {
        _setMessage('Backup save cancel kar diya gaya.');
      } else {
        _setMessage('Backup file save ho gayi: $saved');
      }
    } catch (error) {
      _setMessage('Backup nahi ban saka: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<File> _validatedBackup(PlatformFile picked) async {
    final bytes = picked.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('Selected backup file read nahi ho saki.');
    }
    final tempDir = await getTemporaryDirectory();
    final candidate = File(p.join(tempDir.path, 'pos_pro_restore_candidate.db'));
    await candidate.writeAsBytes(bytes, flush: true);
    final checkDb = await openDatabase(candidate.path, readOnly: true);
    try {
      final integrity = await checkDb.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty || integrity.first.values.first != 'ok') {
        throw const FormatException('Backup database integrity check fail ho gaya.');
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
      for (final required in ['businesses', 'branches', 'bills', 'dining_tables']) {
        if (!names.contains(required)) {
          throw FormatException('Backup mein required table missing hai: $required');
        }
      }
    } finally {
      await checkDb.close();
    }
    return candidate;
  }

  Future<void> _restore() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore backup?'),
        content: const Text(
          'Current POS PRO database replace ho jayegi. Pehle current data ka backup bana lein. Continue?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore')),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() { _busy = true; _message = null; });
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose POS PRO backup',
        type: FileType.custom,
        allowedExtensions: ['db'],
        withData: true,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) {
        _setMessage('Restore cancel kar diya gaya.');
        return;
      }
      final candidate = await _validatedBackup(result.files.single);
      final currentDb = await ref.read(posDatabaseProvider.future);
      final targetPath = currentDb.path;
      final rollback = File('$targetPath.restore-rollback');
      await currentDb.raw.execute('PRAGMA wal_checkpoint(FULL)');
      await currentDb.close();
      final currentFile = File(targetPath);
      if (await currentFile.exists()) await currentFile.copy(rollback.path);
      for (final suffix in ['-wal', '-shm']) {
        final sidecar = File('$targetPath$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      try {
        await candidate.copy(targetPath);
        await PosDatabase.open();
        if (await rollback.exists()) await rollback.delete();
      } catch (_) {
        if (await rollback.exists()) {
          for (final suffix in ['-wal', '-shm']) {
            final sidecar = File('$targetPath$suffix');
            if (await sidecar.exists()) await sidecar.delete();
          }
          await rollback.copy(targetPath);
          await PosDatabase.open();
        }
        rethrow;
      }
      ref.invalidate(posDatabaseProvider);
      ref.invalidate(restaurantProfileProvider);
      await ref.read(posDatabaseProvider.future);
      _setMessage('Backup successfully restore ho gaya. POS PRO data reload kar diya gaya.');
    } catch (error) {
      _setMessage('Restore nahi ho saka: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setMessage(String value) {
    if (mounted) setState(() => _message = value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backup & restore')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.shield_outlined, size: 38),
                const SizedBox(height: 10),
                Text('Your restaurant data stays on this device',
                  style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                  'Backup mein local SQLite database ke business, branches, menu, orders, bills, customers, inventory aur settings records shamil hote hain. Backup file ko kisi safe jagah par rakhein.',
                ),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _busy ? null : _export,
            icon: const Icon(Icons.download_rounded),
            label: const Text('Create database backup'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy ? null : _restore,
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Restore from backup file'),
          ),
          if (_busy) const Padding(
            padding: EdgeInsets.all(18),
            child: Center(child: CircularProgressIndicator()),
          ),
          if (_message != null) Padding(
            padding: const EdgeInsets.only(top: 16),
            child: SelectableText(_message!),
          ),
          const SizedBox(height: 18),
          const Text(
            'Important: Restore current database ko replace karta hai. Restore se pehle naya backup zaroor bana lein. Sirf POS PRO ki .db backup file use karein.',
          ),
        ],
      ),
    );
  }
}
