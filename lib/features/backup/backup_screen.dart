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
import 'backup_database_service.dart';
import 'cloud_database_backup_service.dart';
import '../../core/widgets/pos_navigation.dart';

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
      await db.checkpoint();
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


  Future<void> _createCloudBackup() async {
    setState(() { _busy = true; _message = null; });
    try {
      final db = await ref.read(posDatabaseProvider.future);
      await db.checkpoint();
      final profile = await ref.read(restaurantProfileProvider.future);
      final id = await CloudDatabaseBackupService().createBackup(
        databasePath: db.path,
        businessId: profile.businessId,
        branchId: profile.branchId,
      );
      _setMessage('Cloud backup successfully complete. Backup ID: $id');
    } catch (error) {
      _setMessage('Cloud backup nahi ban saka: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreCloudBackup() async {
    setState(() { _busy = true; _message = null; });
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final service = CloudDatabaseBackupService();
      final backups = await service.listBackups(businessId: profile.businessId, branchId: profile.branchId);
      if (!mounted) return;
      if (backups.isEmpty) {
        _setMessage('Is restaurant ke liye koi cloud backup available nahi.');
        return;
      }
      final selected = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Choose cloud backup'),
          content: SizedBox(
            width: 380,
            child: ListView(
              shrinkWrap: true,
              children: backups.map((backup) {
                final size = backup['originalBytes'] is num
                    ? ((backup['originalBytes'] as num) / (1024 * 1024)).toStringAsFixed(1)
                    : '?';
                return ListTile(
                  leading: const Icon(Icons.cloud_done_outlined),
                  title: Text('Backup ${backup['id']}'),
                  subtitle: Text('$size MB • ${backup['chunkCount']} chunks'),
                  onTap: () => Navigator.pop(ctx, backup['id'] as String),
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore cloud backup?'),
          content: const Text('Current phone ki complete POS PRO database selected cloud backup se replace hogi. Pehle current database ka local backup bana lein.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore')),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      final temp = await getTemporaryDirectory();
      final candidate = await service.downloadBackup(
        businessId: profile.businessId,
        branchId: profile.branchId,
        backupId: selected,
        destination: temp,
      );
      await BackupDatabaseService.validate(candidate);
      final check = await openDatabase(candidate.path, readOnly: true);
      try {
        final businesses = await check.query('businesses',
          columns: ['id'], where: 'id = ?', whereArgs: [profile.businessId], limit: 1);
        final branches = await check.query('branches',
          columns: ['id'], where: 'id = ? AND business_id = ?',
          whereArgs: [profile.branchId, profile.businessId], limit: 1);
        if (businesses.isEmpty || branches.isEmpty) {
          throw const FormatException('Cloud backup kisi doosre restaurant ya branch ka hai.');
        }
      } finally {
        await check.close();
      }
      final current = await ref.read(posDatabaseProvider.future);
      await current.raw.execute('PRAGMA wal_checkpoint(FULL)');
      final targetPath = current.path;
      await current.close();
      await BackupDatabaseService.restore(
        candidate: candidate,
        targetPath: targetPath,
        reopen: () async { await PosDatabase.open(); },
      );
      ref.invalidate(posDatabaseProvider);
      ref.invalidate(restaurantProfileProvider);
      await ref.read(posDatabaseProvider.future);
      _setMessage('Cloud backup restore ho gaya. POS PRO database reload ho gayi.');
    } catch (error) {
      if (mounted) {
        ref.invalidate(posDatabaseProvider);
        try { await ref.read(posDatabaseProvider.future); } catch (_) {}
      }
      _setMessage('Cloud restore nahi ho saka: $error');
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
    await BackupDatabaseService.validate(candidate);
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
      await currentDb.raw.execute('PRAGMA wal_checkpoint(FULL)');
      await currentDb.close();
      await BackupDatabaseService.restore(
        candidate: candidate,
        targetPath: targetPath,
        reopen: () async { await PosDatabase.open(); },
      );
      ref.invalidate(posDatabaseProvider);
      ref.invalidate(restaurantProfileProvider);
      await ref.read(posDatabaseProvider.future);
      _setMessage('Backup successfully restore ho gaya. POS PRO data reload kar diya gaya.');
    } catch (error) {
      if (mounted) {
        ref.invalidate(posDatabaseProvider);
        try { await ref.read(posDatabaseProvider.future); } catch (_) {}
      }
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
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Backup & restore')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.shield_outlined, size: 38),
                const SizedBox(height: 10),
                Text('Keep a safe copy of your restaurant data',
                  style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                  'Backup mein local SQLite database ke business, branches, menu, orders, bills, customers, inventory aur settings records shamil hote hain. Backup file ko kisi safe jagah par rakhein.',
                ),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Owner cloud backup', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 6),
                  const Text('Complete SQLite database Firestore par chunks mein save hoti hai. Connection transit mein encrypted hota hai, lekin POS PRO backup file ko alag se encrypt nahi karta; is mein local staff password/PIN hashes bhi shamil hain. Sirf registered cloud owner backup bana aur restore kar sakta hai. Cloud owner account aur Firebase project access secure rakhein.'),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createCloudBackup,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('Create cloud backup'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _restoreCloudBackup,
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: const Text('Restore cloud backup'),
                  ),
                ],
              ),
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
