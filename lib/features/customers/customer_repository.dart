import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';

class CustomerRepository {
  CustomerRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    final rows = await database.raw.query('branches', columns: ['id'], limit: 1);
    if (rows.isEmpty) throw StateError('Restaurant profile is not initialized.');
    return rows.first['id']! as String;
  }

  Future<List<Map<String, Object?>>> list(String branchId, {String search = ''}) {
    final q = search.trim();
    return database.raw.rawQuery('''
      SELECT c.*, COALESCE((SELECT COUNT(*) FROM bills b JOIN orders o ON o.id=b.order_id
        WHERE o.customer_id=c.id AND b.status != 'void'),0) AS visit_count,
        COALESCE((SELECT SUM(b.total_minor) FROM bills b JOIN orders o ON o.id=b.order_id
        WHERE o.customer_id=c.id AND b.status != 'void'),0) AS lifetime_spend
      FROM customers c WHERE c.branch_id = ?
      AND (? = '' OR c.name LIKE '%' || ? || '%' OR COALESCE(c.phone,'') LIKE '%' || ? || '%')
      ORDER BY c.name COLLATE NOCASE
    ''', [branchId, q, q, q]);
  }

  Future<void> save({String? id, required String branchId, required String name,
    String phone = '', String notes = ''}) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Customer name is required.');
    final now = DateTime.now().toUtc().toIso8601String();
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
    return database.raw.rawQuery('''
      SELECT b.id, b.bill_no, b.total_minor, b.status, b.created_at,
        COALESCE((SELECT SUM(lt.points_delta) FROM loyalty_transactions lt
          WHERE lt.bill_id=b.id AND lt.customer_id=?),0) AS points_earned
      FROM bills b JOIN orders o ON o.id=b.order_id
      WHERE o.customer_id=? ORDER BY b.created_at DESC LIMIT 100
    ''', [customerId, customerId]);
  }

  Future<List<Map<String, Object?>>> loyaltyHistory(String customerId) {
    return database.raw.query('loyalty_transactions',
      where: 'customer_id = ?', whereArgs: [customerId], orderBy: 'created_at DESC', limit: 100);
  }
}
