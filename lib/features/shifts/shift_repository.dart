import 'package:uuid/uuid.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/database/pos_database.dart';
import 'domain/shift_cash_calculator.dart';

class ShiftRepository {
  ShiftRepository(this.database);

  final PosDatabase database;
  static const _uuid = Uuid();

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
    required int openingCashMinor,
  }) async {
    final name = cashierName.trim();
    if (name.isEmpty) throw ArgumentError('Cashier ka naam zaroori hai.');
    if (openingCashMinor < 0) throw ArgumentError('Opening cash negative nahi ho sakta.');
    await database.transaction((txn) async {
      final existing = await txn.query('shifts',
          where: "drawer_id = ? AND status = 'open'", whereArgs: [drawerId], limit: 1);
      if (existing.isNotEmpty) throw StateError('Is drawer ki shift pehle se open hai.');
      final users = await txn.query('users',
          where: 'branch_id = ? AND display_name = ? AND is_active = 1',
          whereArgs: [branchId, name], limit: 1);
      final cashierId = users.isNotEmpty
          ? users.first['id']! as String
          : _uuid.v4();
      if (users.isEmpty) {
        await txn.insert('users', {
          'id': cashierId, 'branch_id': branchId, 'display_name': name,
          'is_active': 1, 'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.insert('shifts', {
        'id': _uuid.v4(), 'drawer_id': drawerId, 'cashier_id': cashierId,
        'opened_at': now, 'opening_cash_minor': openingCashMinor, 'status': 'open',
      });
    });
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
    if (reason.trim().isEmpty) throw ArgumentError('Reason zaroori hai.');
    final open = await database.raw.query('shifts',
        where: "id = ? AND status = 'open'", whereArgs: [shiftId], limit: 1);
    if (open.isEmpty) throw StateError('Shift open nahi hai.');
    await database.raw.insert('cash_transactions', {
      'id': _uuid.v4(), 'drawer_id': drawerId, 'shift_id': shiftId,
      'type': type, 'amount_minor': amountMinor, 'payment_method': 'cash',
      'reason': reason.trim(), 'created_at': DateTime.now().toUtc().toIso8601String(),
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
      if (difference != 0 && reason.trim().isEmpty) {
        throw ArgumentError('Cash difference ki wajah likhna zaroori hai.');
      }
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.update('shifts', {
        'closed_at': now, 'expected_cash_minor': expected,
        'counted_cash_minor': countedCashMinor, 'difference_minor': difference,
        'close_reason': reason.trim().isEmpty ? null : reason.trim(), 'status': 'closed',
      }, where: "id = ? AND status = 'open'", whereArgs: [shiftId]);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': null, 'actor_id': shift['cashier_id'],
        'action': 'shift_closed', 'entity_type': 'shift', 'entity_id': shiftId,
        'reason': reason.trim().isEmpty ? 'Shift closed' : reason.trim(),
        'details_json': '{"expected_cash_minor":$expected,"counted_cash_minor":$countedCashMinor,"difference_minor":$difference}',
        'created_at': now,
      });
    });
  }
}
