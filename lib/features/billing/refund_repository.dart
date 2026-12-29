import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../sync/sync_outbox.dart';

class RefundRepository {
  RefundRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<List<Map<String, Object?>>> bills(String branchId) =>
      database.raw.rawQuery("""
        SELECT b.id, b.bill_no, b.total_minor, b.status, b.created_at,
          COALESCE((SELECT SUM(p.amount_minor) FROM payments p
            WHERE p.bill_id=b.id AND p.status='captured'),0) AS captured_minor,
          COALESCE((SELECT SUM(r.amount_minor) FROM refunds r
            WHERE r.bill_id=b.id),0) AS refunded_minor
        FROM bills b
        WHERE b.branch_id=? AND b.status IN ('paid','partially_refunded','refunded')
          AND COALESCE((SELECT SUM(p2.amount_minor) FROM payments p2
            WHERE p2.bill_id=b.id AND p2.status='captured'),0) >= b.total_minor
          AND EXISTS (SELECT 1 FROM payments p
            WHERE p.bill_id=b.id AND p.status='captured')
        ORDER BY b.created_at DESC LIMIT 300
      """, [branchId]);

  Future<List<Map<String, Object?>>> payments(String billId, String branchId) =>
      database.raw.rawQuery("""
        SELECT p.id, p.method, p.amount_minor, p.reference, p.received_at,
          COALESCE((SELECT SUM(r.amount_minor) FROM refunds r
            WHERE r.payment_id=p.id),0) AS refunded_minor
        FROM payments p JOIN bills b ON b.id=p.bill_id
        WHERE p.bill_id=? AND b.branch_id=? AND p.status='captured'
        ORDER BY p.received_at, p.id
      """, [billId, branchId]);

  Future<void> refund({
    required String branchId,
    required String billId,
    required String paymentId,
    required String actorId,
    required int amountMinor,
    required String reason,
  }) async {
    final note = reason.trim();
    if (amountMinor <= 0 || amountMinor > 9000000000000000) {
      throw ArgumentError('Refund amount valid hona chahiye.');
    }
    if (note.length < 3 || note.length > 500) {
      throw ArgumentError('Refund ki wajah 3 se 500 characters tak likhein.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final actor = await txn.rawQuery("""
        SELECT u.id FROM users u
        JOIN user_roles ur ON ur.user_id=u.id
        JOIN role_permissions rp ON rp.role_id=ur.role_id
        JOIN permissions p ON p.id=rp.permission_id
        WHERE u.id=? AND u.branch_id=? AND u.is_active=1
          AND p.code='sales.refund' LIMIT 1
      """, [actorId, branchId]);
      if (actor.isEmpty) throw StateError('Aapko refund process karne ki permission nahi hai.');

      final billRows = await txn.query('bills',
        where: "id=? AND branch_id=? AND status NOT IN ('void','cancelled')",
        whereArgs: [billId, branchId], limit: 1);
      if (billRows.isEmpty) throw StateError('Bill is branch mein nahi mila ya void/cancelled hai.');
      if (!['paid', 'partially_refunded', 'refunded'].contains(billRows.first['status'])) {
        throw StateError('Sirf fully paid bills par refund process ho sakta hai.');
      }
      final billCapturedRows = await txn.rawQuery("""
        SELECT COALESCE(SUM(p.amount_minor),0) AS total
        FROM payments p WHERE p.bill_id=? AND p.status='captured'
      """, [billId]);
      final billCaptured = (billCapturedRows.first['total'] as num).toInt();
      if (billCaptured < (billRows.first['total_minor']! as int)) {
        throw StateError('Bill fully paid nahi hai; refund allowed nahi.');
      }

      final paymentRows = await txn.rawQuery("""
        SELECT p.id, p.method, p.amount_minor, p.shift_id
        FROM payments p JOIN bills b ON b.id=p.bill_id
        WHERE p.id=? AND p.bill_id=? AND b.branch_id=? AND p.status='captured'
        LIMIT 1
      """, [paymentId, billId, branchId]);
      if (paymentRows.isEmpty) throw StateError('Captured payment nahi mila.');
      final payment = paymentRows.first;
      final prior = await txn.rawQuery(
        'SELECT COALESCE(SUM(amount_minor),0) AS total FROM refunds WHERE payment_id=?',
        [paymentId]);
      final alreadyRefunded = (prior.first['total'] as num).toInt();
      final captured = payment['amount_minor']! as int;
      if (amountMinor > captured - alreadyRefunded) {
        throw StateError('Is payment par baqi refundable amount se zyada refund nahi ho sakta.');
      }

      final shiftRows = await txn.rawQuery("""
        SELECT s.id, s.drawer_id FROM shifts s
        JOIN cash_drawers d ON d.id=s.drawer_id
        WHERE d.branch_id=? AND d.is_active=1 AND s.status='open'
        ORDER BY s.opened_at DESC LIMIT 1
      """, [branchId]);
      if (shiftRows.isEmpty) throw StateError('Refund record karne ke liye branch ki open cashier shift zaroori hai.');
      final shiftId = shiftRows.first['id']! as String;
      final refundId = _uuid.v4();
      await txn.insert('refunds', {
        'id': refundId, 'bill_id': billId, 'payment_id': paymentId,
        'shift_id': shiftId, 'amount_minor': amountMinor,
        'reason': note, 'approved_by': actorId, 'created_at': now,
      });

      final allRefunds = await txn.rawQuery("""
        SELECT COALESCE(SUM(r.amount_minor),0) AS total
        FROM refunds r JOIN bills b ON b.id=r.bill_id
        WHERE r.bill_id=? AND b.branch_id=?
      """, [billId, branchId]);
      final allCaptured = await txn.rawQuery("""
        SELECT COALESCE(SUM(p.amount_minor),0) AS total
        FROM payments p JOIN bills b ON b.id=p.bill_id
        WHERE p.bill_id=? AND b.branch_id=? AND p.status='captured'
      """, [billId, branchId]);
      final refundedTotal = (allRefunds.first['total'] as num).toInt();
      final capturedTotal = (allCaptured.first['total'] as num).toInt();
      if (refundedTotal > capturedTotal) {
        throw StateError('Refund total captured payments se zyada ho gaya.');
      }
      await txn.update('bills', {
        'status': refundedTotal == capturedTotal ? 'refunded' : 'partially_refunded',
      }, where: 'id=? AND branch_id=?', whereArgs: [billId, branchId]);

      if ((payment['method'] as String).toLowerCase() == 'cash') {
        await txn.insert('cash_transactions', {
          'id': _uuid.v4(), 'drawer_id': shiftRows.first['drawer_id'],
          'shift_id': shiftId, 'type': 'cash_paid_out',
          'amount_minor': amountMinor, 'payment_method': 'cash',
          'reference_type': 'refund', 'reference_id': refundId,
          'reason': 'Bill refund #${billRows.first['bill_no']}: $note',
          'actor_id': actorId, 'created_at': now,
        });
      }

      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': actorId,
        'action': 'bill_refunded', 'entity_type': 'bill', 'entity_id': billId,
        'reason': note,
        'details_json': '{"refund_id":"$refundId","payment_id":"$paymentId","amount_minor":$amountMinor,"refunded_total_minor":$refundedTotal,"captured_total_minor":$capturedTotal}',
        'created_at': now,
      });

      await SyncOutbox.enqueue(txn,
        branchId: branchId, aggregateType: 'bill_refund',
        aggregateId: refundId,
        tables: {
          'refunds': await txn.query('refunds', where: 'id=?', whereArgs: [refundId]),
          'bills': await txn.query('bills', where: 'id=?', whereArgs: [billId]),
          'cash_transactions': await txn.query('cash_transactions',
            where: "reference_type='refund' AND reference_id=?", whereArgs: [refundId]),
        });
    });
  }
}
