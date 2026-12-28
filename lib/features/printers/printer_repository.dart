import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';

class PrinterProfile {
  const PrinterProfile({
    required this.id,
    required this.branchId,
    required this.name,
    required this.connectionType,
    required this.address,
    required this.port,
    required this.paperWidth,
    required this.documentType,
    required this.isActive,
    this.usbPlatform,
  });

  final String id;
  final String branchId;
  final String name;
  final String connectionType;
  final String address;
  final int port;
  final int paperWidth;
  final String documentType;
  final bool isActive;
  final String? usbPlatform;

  factory PrinterProfile.fromMap(Map<String, Object?> row) => PrinterProfile(
    id: row['id']! as String,
    branchId: row['branch_id']! as String,
    name: row['name']! as String,
    connectionType: row['connection_type']! as String,
    address: row['address']! as String,
    port: row['port']! as int,
    paperWidth: row['paper_width']! as int,
    documentType: row['document_type']! as String,
    isActive: (row['is_active'] as int? ?? 1) == 1,
    usbPlatform: row['usb_platform'] as String?,
  );
}

class PrinterRepository {
  PrinterRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    return ActiveBranch.resolve(database);
  }

  Future<List<PrinterProfile>> load() async {
    final branch = await branchId();
    final rows = await database.raw.query(
      'printer_profiles',
      where: 'branch_id = ?',
      whereArgs: [branch],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map(PrinterProfile.fromMap).toList();
  }

  Future<void> save({
    String? id,
    required String branchId,
    required String name,
    required String connectionType,
    required String address,
    required int port,
    required int paperWidth,
    required String documentType,
    String? usbPlatform,
  }) async {
    if (await this.branchId() != branchId) {
      throw StateError('Printer action does not match the active branch.');
    }
    final cleanName = name.trim();
    final cleanAddress = address.trim();
    const types = {'network', 'bluetooth', 'ble', 'usb'};
    if (cleanName.isEmpty || cleanAddress.isEmpty) {
      throw ArgumentError('Printer name and device address are required.');
    }
    if (!types.contains(connectionType)) {
      throw ArgumentError('Unsupported printer connection type.');
    }
    if (port < 1 || port > 65535) throw ArgumentError('Invalid printer port.');
    if (paperWidth != 58 && paperWidth != 80) {
      throw ArgumentError('Paper width must be 58mm or 80mm.');
    }
    if (!{'bill', 'kot', 'both'}.contains(documentType)) {
      throw ArgumentError('Choose Bill, KOT or Both.');
    }
    final printerId = id ?? _uuid.v4();
    final values = <String, Object?>{
      'id': printerId,
      'branch_id': branchId,
      'name': cleanName,
      'connection_type': connectionType,
      'address': cleanAddress,
      'port': port,
      'usb_platform': usbPlatform,
      'paper_width': paperWidth,
      'document_type': documentType,
      'is_active': 1,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (id == null) {
      await database.raw.insert('printer_profiles', values);
    } else {
      values.remove('created_at');
      await database.raw.update('printer_profiles', values,
        where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId]);
    }
  }

  Future<void> delete(String id) async {
    final branch = await branchId();
    await database.transaction((txn) async {
      final existing = await txn.query(
        'printer_profiles',
        columns: ['id'],
        where: 'id = ? AND branch_id = ?',
        whereArgs: [id, branch],
        limit: 1,
      );
      if (existing.isEmpty) {
        throw StateError('Printer profile was not found in the active branch.');
      }
      await txn.update(
        'kitchen_departments',
        {'printer_profile_id': null},
        where: 'printer_profile_id = ? AND branch_id = ?',
        whereArgs: [id, branch],
      );
      await txn.delete(
        'printer_profiles',
        where: 'id = ? AND branch_id = ?',
        whereArgs: [id, branch],
      );
    });
  }
}
