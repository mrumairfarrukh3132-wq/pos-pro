import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';
import '../sync/sync_outbox.dart';
import '../security/session_store.dart';

class KotRepository {
  KotRepository(this.database);
  final PosDatabase database;

  Future<List<Map<String, Object?>>> loadActiveTickets() async {
    final branchId = await ActiveBranch.resolve(database);
    final tickets = await database.raw.rawQuery('''
      SELECT k.id, k.ticket_no, k.status, k.created_at, k.sent_at,
        o.order_no, o.order_type, o.opened_at AS order_opened_at, t.name AS table_name,
        COALESCE(ot.display_name, u.display_name, 'Staff') AS order_taker_name,
        d.name AS department_name
      FROM kot_tickets k
      JOIN orders o ON o.id = k.order_id
      LEFT JOIN dining_tables t ON t.id = o.table_id
      LEFT JOIN order_takers ot ON ot.id = o.order_taker_id
      LEFT JOIN users u ON u.id = o.created_by
      LEFT JOIN kitchen_departments d ON d.id = k.department_id
      WHERE o.branch_id = ? AND k.status NOT IN ('served', 'cancelled')
      ORDER BY k.created_at ASC
    ''', [branchId]);
    final result = <Map<String, Object?>>[];
    for (final ticket in tickets) {
      final items = await database.raw.rawQuery('''
        SELECT ki.id, ki.qty_milli, ki.status, ki.notes,
          oi.item_name_snapshot, oi.variant_name_snapshot,
          oi.prep_time_minutes, oi.added_at, oi.notes AS item_notes
        FROM kot_items ki
        JOIN order_items oi ON oi.id = ki.order_item_id
        WHERE ki.kot_ticket_id = ?
        ORDER BY oi.added_at, oi.item_name_snapshot
      ''', [ticket['id']]);
      result.add({...ticket, 'items': items});
    }
    return result;
  }

  Future<void> updateTicketStatus(String ticketId, String status) async {
    final branchId = await ActiveBranch.resolve(database);
    final userId = await PosSessionStore.userId();
    if (userId == null) throw StateError('Kitchen login session expire ho gaya.');
    final permission = await database.raw.rawQuery("""
      SELECT 1 FROM user_roles ur
      JOIN role_permissions rp ON rp.role_id=ur.role_id
      JOIN permissions p ON p.id=rp.permission_id
      JOIN users u ON u.id=ur.user_id
      WHERE ur.user_id=? AND u.branch_id=? AND u.is_active=1 AND p.code='kot.manage' LIMIT 1
    """, [userId, branchId]);
    if (permission.isEmpty) throw StateError('Sirf authorized kitchen staff KOT status update kar sakta hai.');
    final currentRows = await database.raw.rawQuery("""
      SELECT k.status FROM kot_tickets k
      JOIN orders o ON o.id = k.order_id
      WHERE k.id = ? AND o.branch_id = ? LIMIT 1
    """, [ticketId, branchId]);
    if (currentRows.isEmpty) throw StateError('Kitchen ticket not found.');
    final current = currentRows.first['status'] as String;
    final next = switch (current) {
      'pending' => 'preparing',
      'preparing' => 'ready',
      'ready' => 'served',
      _ => '',
    };
    if (status != next && status != 'cancelled') throw StateError('Status transition allowed nahi hai.');
    if (current == 'served' || current == 'cancelled') throw StateError('Completed ya cancelled KOT dobara change nahi ho sakta.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.update('kot_tickets', {'status': status},
        where: 'id = ?', whereArgs: [ticketId]);
      await txn.update('kot_items', {'status': status},
        where: 'kot_ticket_id = ?', whereArgs: [ticketId]);
      final rows = await txn.query('kot_tickets',
        columns: ['order_id'], where: 'id = ?', whereArgs: [ticketId], limit: 1);
      if (rows.isNotEmpty) {
        final orderId = rows.first['order_id']! as String;
        await txn.update('orders', {'updated_at': now},
          where: 'id = ?', whereArgs: [orderId]);
        final order = await txn.query('orders', where: 'id = ?', whereArgs: [orderId], limit: 1);
        final tickets = await txn.query('kot_tickets', where: 'id = ?', whereArgs: [ticketId]);
        final items = await txn.query('kot_items', where: 'kot_ticket_id = ?', whereArgs: [ticketId]);
        if (order.isNotEmpty) {
          await SyncOutbox.enqueue(txn,
            branchId: order.first['branch_id']! as String,
            aggregateType: 'kot_ticket', aggregateId: ticketId,
            tables: {
              'orders': order,
              'kot_tickets': tickets,
              'kot_items': items,
            });
        }
      }
    });
  }
}
