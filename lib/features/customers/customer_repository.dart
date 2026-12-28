import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';

class CustomerRepository {
  CustomerRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    return ActiveBranch.resolve(database);
  }

  Future<List<Map<String, Object?>>> list(String branchId, {String search = ''}) {
    final q = search.trim();
    return database.raw.rawQuery('''
      SELECT c.*, COALESCE((SELECT COUNT(*) FROM bills b JOIN orders o ON o.id=b.order_id
        WHERE o.customer_id=c.id AND b.status NOT IN ('void', 'cancelled')),0) AS visit_count,
        COALESCE((SELECT SUM(p.amount_minor) FROM payments p
        JOIN bills b ON b.id=p.bill_id JOIN orders o ON o.id=b.order_id
        WHERE o.customer_id=c.id AND p.status='captured'),0) AS lifetime_spend
      FROM customers c WHERE c.branch_id = ?
      AND (? = '' OR c.name LIKE '%' || ? || '%' OR COALESCE(c.phone,'') LIKE '%' || ? || '%')
      ORDER BY c.name COLLATE NOCASE
    ''', [branchId, q, q, q]);
  }

  Future<void> save({String? id, required String branchId, required String name,
    String phone = '', String notes = ''}) async {
    if (await this.branchId() != branchId) {
      throw StateError('Customer action does not match the active branch.');
    }
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Customer name is required.');
    if (id == null) {
      await database.raw.insert('customers', {'id': _uuid.v4(), 'branch_id': branchId,
        'name': clean, 'phone': phone.trim().isEmpty ? null : phone.trim(),
        'notes': notes.trim().isEmpty ? null : notes.trim(), 'loyalty_points': 0});
    } else {
      await database.raw.update('customers', {'name': clean,
        'phone': phone.trim().isEmpty ? null : phone.trim(),
        'notes': notes.trim().isEmpty ? null : notes.trim()},
        where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId]);
    }
  }

  Future<List<Map<String, Object?>>> statement(String customerId) async {
    final branch = await branchId();
    return database.raw.rawQuery('''
      SELECT b.id, b.bill_no, b.total_minor, b.status, b.created_at,
        COALESCE((SELECT SUM(lt.points_delta) FROM loyalty_transactions lt
          WHERE lt.bill_id=b.id AND lt.customer_id=?),0) AS points_earned
      FROM bills b JOIN orders o ON o.id=b.order_id
      WHERE o.customer_id=? AND o.branch_id=?
      ORDER BY b.created_at DESC LIMIT 100
    ''', [customerId, customerId, branch]);
  }

  Future<List<Map<String, Object?>>> loyaltyHistory(String customerId) async {
    final branch = await branchId();
    return database.raw.rawQuery('''
      SELECT lt.* FROM loyalty_transactions lt
      JOIN customers c ON c.id=lt.customer_id
      WHERE lt.customer_id=? AND c.branch_id=?
      ORDER BY lt.created_at DESC LIMIT 100
    ''', [customerId, branch]);
  }
}
