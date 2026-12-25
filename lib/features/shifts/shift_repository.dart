import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/database/pos_database.dart';
import 'domain/shift_cash_calculator.dart';

class ShiftRepository {
  ShiftRepository(this.database);

  final PosDatabase database;
  static const _uuid = Uuid();


  String _hashPin(String pin) {
    final salt = _uuid.v4().replaceAll('-', '');
    var digest = utf8.encode('$salt:$pin');
    final saltBytes = utf8.encode(salt);
    for (var i = 0; i < 12000; i++) {
      digest = Uint8List.fromList(Hmac(sha256, saltBytes).convert(digest).bytes);
    }
    final encoded = digest.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '$salt:$encoded';
  }

  bool _constantTimeEquals(String first, String second) {
    final a = utf8.encode(first);
    final b = utf8.encode(second);
    var difference = a.length ^ b.length;
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final left = i < a.length ? a[i] : 0;
      final right = i < b.length ? b[i] : 0;
      difference |= left ^ right;
    }
    return difference == 0;
  }

  bool _verifyPin(String pin, String stored) {
    final parts = stored.split(':');
    if (parts.length != 2 ||
        parts[0].isEmpty ||
        parts[1].length != 64 ||
        !RegExp(r'^[0-9a-f]{64}

  Future<Map<String, Object?>> loadDrawer(String branchId) async {
    final rows = await database.raw.query(
      'cash_drawers',
      where: 'branch_id = ? AND is_active = 1',
      whereArgs: [branchId],
      orderBy: 'name',
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Active cash drawer nahi mila.');
    return rows.first;
  }

  Future<Map<String, Object?>?> loadOpenShift(String drawerId) async {
    final rows = await database.raw.rawQuery('''
      SELECT s.*, u.display_name AS cashier_name, d.name AS drawer_name
      FROM shifts s
      JOIN users u ON u.id = s.cashier_id
      JOIN cash_drawers d ON d.id = s.drawer_id
      WHERE s.drawer_id = ? AND s.status = 'open'
      ORDER BY s.opened_at DESC LIMIT 1
    ''', [drawerId]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> openShift({
    required String drawerId,
    required String branchId,
    required String cashierName,
    required String cashierPin,
    required String confirmPin,
    required int openingCashMinor,
  }) async {
    final name = cashierName.trim();
    if (name.isEmpty) throw ArgumentError('Cashier ka naam zaroori hai.');
    if (openingCashMinor < 0) throw ArgumentError('Opening cash negative nahi ho sakta.');
    if (cashierPin.length < 4 || cashierPin.length > 6 ||
        !cashierPin.codeUnits.every((digit) => digit >= 48 && digit <= 57)) {
      throw ArgumentError('PIN 4 se 6 digits ka hona chahiye.');
    }
    if (cashierPin != confirmPin) {
      throw ArgumentError('PIN aur confirmation match nahi karte.');
    }
    await database.transaction((txn) async {
      final drawers = await txn.query(
        'cash_drawers',
        columns: ['id'],
        where: 'id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [drawerId, branchId],
        limit: 1,
      );
      if (drawers.isEmpty) throw StateError('Cash drawer is branch ke liye active nahi hai.');
      final existing = await txn.query('shifts',
          where: "drawer_id = ? AND status = 'open'", whereArgs: [drawerId], limit: 1);
      if (existing.isNotEmpty) throw StateError('Is drawer ki shift pehle se open hai.');
      final users = await txn.query('users',
          where: 'branch_id = ? AND display_name = ? AND is_active = 1',
          whereArgs: [branchId, name], limit: 1);
      final cashierId = users.isNotEmpty ? users.first['id']! as String : _uuid.v4();
      final existingPinHash = users.isNotEmpty ? users.first['pin_hash'] as String? : null;
      if (existingPinHash != null && !_verifyPin(cashierPin, existingPinHash)) {
        throw StateError('Cashier PIN ghalat hai.');
      }
      final pinHash = existingPinHash ?? _hashPin(cashierPin);
      if (users.isEmpty) {
        await txn.insert('users', {
          'id': cashierId, 'branch_id': branchId, 'display_name': name,
          'pin_hash': pinHash, 'is_active': 1, 'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } else if (existingPinHash == null) {
        await txn.update('users', {'pin_hash': pinHash}, where: 'id = ?', whereArgs: [cashierId]);
      }
      final now = DateTime.now().toUtc().toIso8601String();
      final shiftId = _uuid.v4();
      await txn.insert('shifts', {
        'id': shiftId, 'drawer_id': drawerId, 'cashier_id': cashierId,
        'opened_at': now, 'opening_cash_minor': openingCashMinor, 'status': 'open',
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': cashierId,
        'action': 'shift_opened', 'entity_type': 'shift', 'entity_id': shiftId,
        'reason': 'Shift opened',
        'details_json': '{"opening_cash_minor":$openingCashMinor,"drawer_id":"$drawerId"}',
        'created_at': now,
      });
    });
  }


  Future<List<Map<String, Object?>>> loadShiftHistory(String drawerId, {int limit = 20}) async {
    final safeLimit = limit.clamp(1, 100);
    return database.raw.rawQuery('''
      SELECT s.*, u.display_name AS cashier_name
      FROM shifts s
      JOIN users u ON u.id = s.cashier_id
      WHERE s.drawer_id = ? AND s.status = 'closed'
      ORDER BY s.closed_at DESC
      LIMIT ?
    ''', [drawerId, safeLimit]);
  }

  Future<List<Map<String, Object?>>> loadCashMovements(String shiftId) {
    return database.raw.query(
      'cash_transactions',
      where: 'shift_id = ?',
      whereArgs: [shiftId],
      orderBy: 'created_at DESC',
      limit: 100,
    );
  }

  Future<Map<String, int>> cashSummary(String shiftId) =>
      _cashSummary(database.raw, shiftId);

  Future<Map<String, int>> _cashSummary(DatabaseExecutor db, String shiftId) async {
    final sales = await db.rawQuery("""
      SELECT COALESCE(SUM(amount_minor),0) AS total FROM payments
      WHERE shift_id = ? AND method = 'cash' AND status = 'captured'
    """, [shiftId]);
    final refunds = await db.rawQuery("""
      SELECT COALESCE(SUM(r.amount_minor),0) AS total
      FROM refunds r
      JOIN payments p ON p.id = r.payment_id
      WHERE r.shift_id = ? AND p.method = 'cash'
    """, [shiftId]);
    final expenses = await db.rawQuery("""
      SELECT COALESCE(SUM(amount_minor),0) AS total FROM expenses
      WHERE shift_id = ? AND payment_method = 'cash'
    """, [shiftId]);
    final movements = await db.rawQuery("""
      SELECT
        COALESCE(SUM(CASE WHEN type = 'cash_received' THEN amount_minor ELSE 0 END),0) AS received,
        COALESCE(SUM(CASE WHEN type = 'cash_paid_out' THEN amount_minor ELSE 0 END),0) AS paid_out,
        COALESCE(SUM(CASE WHEN type = 'cash_deposit' THEN amount_minor ELSE 0 END),0) AS deposits
      FROM cash_transactions WHERE shift_id = ?
    """, [shiftId]);
    return {
      'cash_sales': sales.first['total']! as int,
      'cash_refunds': refunds.first['total']! as int,
      'cash_expenses': expenses.first['total']! as int,
      'cash_received': movements.first['received']! as int,
      'cash_paid_out': movements.first['paid_out']! as int,
      'cash_deposits': movements.first['deposits']! as int,
    };
  }

  Future<int> expectedCash(Map<String, Object?> shift) async {
    final summary = await cashSummary(shift['id']! as String);
    return ShiftCashCalculator(
      openingCash: shift['opening_cash_minor']! as int,
      cashSales: summary['cash_sales']!,
      cashReceived: summary['cash_received']!,
      cashRefunds: summary['cash_refunds']!,
      cashExpenses: summary['cash_expenses']!,
      cashPaidOut: summary['cash_paid_out']!,
      cashDeposits: summary['cash_deposits']!,
    ).expectedClosing;
  }

  Future<void> addCashMovement({
    required String shiftId,
    required String drawerId,
    required String type,
    required int amountMinor,
    required String reason,
  }) async {
    const allowed = {'cash_received', 'cash_paid_out', 'cash_deposit'};
    if (!allowed.contains(type)) throw ArgumentError('Invalid cash movement type.');
    if (amountMinor <= 0) throw ArgumentError('Amount zero se zyada hona chahiye.');
    final note = reason.trim();
    if (note.isEmpty) throw ArgumentError('Reason zaroori hai.');
    await database.transaction((txn) async {
      final rows = await txn.rawQuery('''
        SELECT s.cashier_id, d.branch_id
        FROM shifts s JOIN cash_drawers d ON d.id = s.drawer_id
        WHERE s.id = ? AND s.drawer_id = ? AND s.status = 'open' AND d.is_active = 1
        LIMIT 1
      ''', [shiftId, drawerId]);
      if (rows.isEmpty) throw StateError('Shift open nahi hai ya cash drawer match nahi karta.');
      final actorId = rows.first['cashier_id'] as String;
      final branchId = rows.first['branch_id'] as String;
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.insert('cash_transactions', {
        'id': _uuid.v4(), 'drawer_id': drawerId, 'shift_id': shiftId,
        'type': type, 'amount_minor': amountMinor, 'payment_method': 'cash',
        'reason': note, 'actor_id': actorId, 'created_at': now,
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': actorId,
        'action': type, 'entity_type': 'cash_transaction', 'entity_id': shiftId,
        'reason': note,
        'details_json': '{"amount_minor":$amountMinor,"drawer_id":"$drawerId"}',
        'created_at': now,
      });
    });
  }

  Future<void> closeShift({
    required String shiftId,
    required int countedCashMinor,
    required String reason,
  }) async {
    if (countedCashMinor < 0) throw ArgumentError('Counted cash negative nahi ho sakta.');
    await database.transaction((txn) async {
      final rows = await txn.query('shifts',
          where: "id = ? AND status = 'open'", whereArgs: [shiftId], limit: 1);
      if (rows.isEmpty) throw StateError('Shift pehle hi close ho chuki hai ya open nahi hai.');
      final shift = rows.first;
      final drawers = await txn.query('cash_drawers',
          columns: ['branch_id'], where: 'id = ?', whereArgs: [shift['drawer_id']], limit: 1);
      if (drawers.isEmpty) throw StateError('Shift ka cash drawer nahi mila.');
      final branchId = drawers.first['branch_id'] as String;
      final summary = await _cashSummary(txn, shiftId);
      final expected = ShiftCashCalculator(
        openingCash: shift['opening_cash_minor']! as int,
        cashSales: summary['cash_sales']!,
        cashReceived: summary['cash_received']!,
        cashRefunds: summary['cash_refunds']!,
        cashExpenses: summary['cash_expenses']!,
        cashPaidOut: summary['cash_paid_out']!,
        cashDeposits: summary['cash_deposits']!,
      ).expectedClosing;
      final difference = countedCashMinor - expected;
      final note = reason.trim();
      if (difference != 0 && note.isEmpty) {
        throw ArgumentError('Cash difference ki wajah likhna zaroori hai.');
      }
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.update('shifts', {
        'closed_at': now, 'expected_cash_minor': expected,
        'counted_cash_minor': countedCashMinor, 'difference_minor': difference,
        'close_reason': note.isEmpty ? null : note, 'status': 'closed',
      }, where: "id = ? AND status = 'open'", whereArgs: [shiftId]);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': shift['cashier_id'],
        'action': 'shift_closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'reason': note.isEmpty ? 'Shift closed' : note,
        'details_json': '{"expected_cash_minor":$expected,"counted_cash_minor":$countedCashMinor,"difference_minor":$difference}',
        'created_at': now,
      });
    });
  }
}
).hasMatch(parts[1])) {
      return false;
    }
    var digest = utf8.encode(parts[0] + ':' + pin);
    final saltBytes = utf8.encode(parts[0]);
    for (var i = 0; i < 12000; i++) {
      digest = Uint8List.fromList(Hmac(sha256, saltBytes).convert(digest).bytes);
    }
    final encoded = digest.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return _constantTimeEquals(encoded, parts[1]);
  }

  Future<Map<String, Object?>> loadDrawer(String branchId) async {
    final rows = await database.raw.query(
      'cash_drawers',
      where: 'branch_id = ? AND is_active = 1',
      whereArgs: [branchId],
      orderBy: 'name',
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Active cash drawer nahi mila.');
    return rows.first;
  }

  Future<Map<String, Object?>?> loadOpenShift(String drawerId) async {
    final rows = await database.raw.rawQuery('''
      SELECT s.*, u.display_name AS cashier_name, d.name AS drawer_name
      FROM shifts s
      JOIN users u ON u.id = s.cashier_id
      JOIN cash_drawers d ON d.id = s.drawer_id
      WHERE s.drawer_id = ? AND s.status = 'open'
      ORDER BY s.opened_at DESC LIMIT 1
    ''', [drawerId]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> openShift({
    required String drawerId,
    required String branchId,
    required String cashierName,
    required String cashierPin,
    required String confirmPin,
    required int openingCashMinor,
  }) async {
    final name = cashierName.trim();
    if (name.isEmpty) throw ArgumentError('Cashier ka naam zaroori hai.');
    if (openingCashMinor < 0) throw ArgumentError('Opening cash negative nahi ho sakta.');
    if (cashierPin.length < 4 || cashierPin.length > 6 ||
        !cashierPin.codeUnits.every((digit) => digit >= 48 && digit <= 57)) {
      throw ArgumentError('PIN 4 se 6 digits ka hona chahiye.');
    }
    if (cashierPin != confirmPin) {
      throw ArgumentError('PIN aur confirmation match nahi karte.');
    }
    await database.transaction((txn) async {
      final drawers = await txn.query(
        'cash_drawers',
        columns: ['id'],
        where: 'id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [drawerId, branchId],
        limit: 1,
      );
      if (drawers.isEmpty) throw StateError('Cash drawer is branch ke liye active nahi hai.');
      final existing = await txn.query('shifts',
          where: "drawer_id = ? AND status = 'open'", whereArgs: [drawerId], limit: 1);
      if (existing.isNotEmpty) throw StateError('Is drawer ki shift pehle se open hai.');
      final users = await txn.query('users',
          where: 'branch_id = ? AND display_name = ? AND is_active = 1',
          whereArgs: [branchId, name], limit: 1);
      final cashierId = users.isNotEmpty ? users.first['id']! as String : _uuid.v4();
      final existingPinHash = users.isNotEmpty ? users.first['pin_hash'] as String? : null;
      if (existingPinHash != null && !_verifyPin(cashierPin, existingPinHash)) {
        throw StateError('Cashier PIN ghalat hai.');
      }
      final pinHash = existingPinHash ?? _hashPin(cashierPin);
      if (users.isEmpty) {
        await txn.insert('users', {
          'id': cashierId, 'branch_id': branchId, 'display_name': name,
          'pin_hash': pinHash, 'is_active': 1, 'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } else if (existingPinHash == null) {
        await txn.update('users', {'pin_hash': pinHash}, where: 'id = ?', whereArgs: [cashierId]);
      }
      final now = DateTime.now().toUtc().toIso8601String();
      final shiftId = _uuid.v4();
      await txn.insert('shifts', {
        'id': shiftId, 'drawer_id': drawerId, 'cashier_id': cashierId,
        'opened_at': now, 'opening_cash_minor': openingCashMinor, 'status': 'open',
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': cashierId,
        'action': 'shift_opened', 'entity_type': 'shift', 'entity_id': shiftId,
        'reason': 'Shift opened',
        'details_json': '{"opening_cash_minor":$openingCashMinor,"drawer_id":"$drawerId"}',
        'created_at': now,
      });
    });
  }


  Future<List<Map<String, Object?>>> loadShiftHistory(String drawerId, {int limit = 20}) async {
    final safeLimit = limit.clamp(1, 100);
    return database.raw.rawQuery('''
      SELECT s.*, u.display_name AS cashier_name
      FROM shifts s
      JOIN users u ON u.id = s.cashier_id
      WHERE s.drawer_id = ? AND s.status = 'closed'
      ORDER BY s.closed_at DESC
      LIMIT ?
    ''', [drawerId, safeLimit]);
  }

  Future<List<Map<String, Object?>>> loadCashMovements(String shiftId) {
    return database.raw.query(
      'cash_transactions',
      where: 'shift_id = ?',
      whereArgs: [shiftId],
      orderBy: 'created_at DESC',
      limit: 100,
    );
  }

  Future<Map<String, int>> cashSummary(String shiftId) =>
      _cashSummary(database.raw, shiftId);

  Future<Map<String, int>> _cashSummary(DatabaseExecutor db, String shiftId) async {
    final sales = await db.rawQuery("""
      SELECT COALESCE(SUM(amount_minor),0) AS total FROM payments
      WHERE shift_id = ? AND method = 'cash' AND status = 'captured'
    """, [shiftId]);
    final refunds = await db.rawQuery("""
      SELECT COALESCE(SUM(r.amount_minor),0) AS total
      FROM refunds r
      JOIN payments p ON p.id = r.payment_id
      WHERE r.shift_id = ? AND p.method = 'cash'
    """, [shiftId]);
    final expenses = await db.rawQuery("""
      SELECT COALESCE(SUM(amount_minor),0) AS total FROM expenses
      WHERE shift_id = ? AND payment_method = 'cash'
    """, [shiftId]);
    final movements = await db.rawQuery("""
      SELECT
        COALESCE(SUM(CASE WHEN type = 'cash_received' THEN amount_minor ELSE 0 END),0) AS received,
        COALESCE(SUM(CASE WHEN type = 'cash_paid_out' THEN amount_minor ELSE 0 END),0) AS paid_out,
        COALESCE(SUM(CASE WHEN type = 'cash_deposit' THEN amount_minor ELSE 0 END),0) AS deposits
      FROM cash_transactions WHERE shift_id = ?
    """, [shiftId]);
    return {
      'cash_sales': sales.first['total']! as int,
      'cash_refunds': refunds.first['total']! as int,
      'cash_expenses': expenses.first['total']! as int,
      'cash_received': movements.first['received']! as int,
      'cash_paid_out': movements.first['paid_out']! as int,
      'cash_deposits': movements.first['deposits']! as int,
    };
  }

  Future<int> expectedCash(Map<String, Object?> shift) async {
    final summary = await cashSummary(shift['id']! as String);
    return ShiftCashCalculator(
      openingCash: shift['opening_cash_minor']! as int,
      cashSales: summary['cash_sales']!,
      cashReceived: summary['cash_received']!,
      cashRefunds: summary['cash_refunds']!,
      cashExpenses: summary['cash_expenses']!,
      cashPaidOut: summary['cash_paid_out']!,
      cashDeposits: summary['cash_deposits']!,
    ).expectedClosing;
  }

  Future<void> addCashMovement({
    required String shiftId,
    required String drawerId,
    required String type,
    required int amountMinor,
    required String reason,
  }) async {
    const allowed = {'cash_received', 'cash_paid_out', 'cash_deposit'};
    if (!allowed.contains(type)) throw ArgumentError('Invalid cash movement type.');
    if (amountMinor <= 0) throw ArgumentError('Amount zero se zyada hona chahiye.');
    final note = reason.trim();
    if (note.isEmpty) throw ArgumentError('Reason zaroori hai.');
    await database.transaction((txn) async {
      final rows = await txn.rawQuery('''
        SELECT s.cashier_id, d.branch_id
        FROM shifts s JOIN cash_drawers d ON d.id = s.drawer_id
        WHERE s.id = ? AND s.drawer_id = ? AND s.status = 'open' AND d.is_active = 1
        LIMIT 1
      ''', [shiftId, drawerId]);
      if (rows.isEmpty) throw StateError('Shift open nahi hai ya cash drawer match nahi karta.');
      final actorId = rows.first['cashier_id'] as String;
      final branchId = rows.first['branch_id'] as String;
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.insert('cash_transactions', {
        'id': _uuid.v4(), 'drawer_id': drawerId, 'shift_id': shiftId,
        'type': type, 'amount_minor': amountMinor, 'payment_method': 'cash',
        'reason': note, 'actor_id': actorId, 'created_at': now,
      });
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': actorId,
        'action': type, 'entity_type': 'cash_transaction', 'entity_id': shiftId,
        'reason': note,
        'details_json': '{"amount_minor":$amountMinor,"drawer_id":"$drawerId"}',
        'created_at': now,
      });
    });
  }

  Future<void> closeShift({
    required String shiftId,
    required int countedCashMinor,
    required String reason,
  }) async {
    if (countedCashMinor < 0) throw ArgumentError('Counted cash negative nahi ho sakta.');
    await database.transaction((txn) async {
      final rows = await txn.query('shifts',
          where: "id = ? AND status = 'open'", whereArgs: [shiftId], limit: 1);
      if (rows.isEmpty) throw StateError('Shift pehle hi close ho chuki hai ya open nahi hai.');
      final shift = rows.first;
      final drawers = await txn.query('cash_drawers',
          columns: ['branch_id'], where: 'id = ?', whereArgs: [shift['drawer_id']], limit: 1);
      if (drawers.isEmpty) throw StateError('Shift ka cash drawer nahi mila.');
      final branchId = drawers.first['branch_id'] as String;
      final summary = await _cashSummary(txn, shiftId);
      final expected = ShiftCashCalculator(
        openingCash: shift['opening_cash_minor']! as int,
        cashSales: summary['cash_sales']!,
        cashReceived: summary['cash_received']!,
        cashRefunds: summary['cash_refunds']!,
        cashExpenses: summary['cash_expenses']!,
        cashPaidOut: summary['cash_paid_out']!,
        cashDeposits: summary['cash_deposits']!,
      ).expectedClosing;
      final difference = countedCashMinor - expected;
      final note = reason.trim();
      if (difference != 0 && note.isEmpty) {
        throw ArgumentError('Cash difference ki wajah likhna zaroori hai.');
      }
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.update('shifts', {
        'closed_at': now, 'expected_cash_minor': expected,
        'counted_cash_minor': countedCashMinor, 'difference_minor': difference,
        'close_reason': note.isEmpty ? null : note, 'status': 'closed',
      }, where: "id = ? AND status = 'open'", whereArgs: [shiftId]);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': shift['cashier_id'],
        'action': 'shift_closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'reason': note.isEmpty ? 'Shift closed' : note,
        'details_json': '{"expected_cash_minor":$expected,"counted_cash_minor":$countedCashMinor,"difference_minor":$difference}',
        'created_at': now,
      });
    });
  }
}
