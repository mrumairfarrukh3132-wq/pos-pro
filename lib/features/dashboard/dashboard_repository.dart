import 'package:intl/intl.dart';
import '../../core/database/pos_database.dart';

class DashboardMetrics {
  const DashboardMetrics({
    required this.salesMinor,
    required this.ordersToday,
    required this.runningOrders,
    required this.freeTables,
    required this.pendingBills,
    required this.expensesTodayMinor,
    required this.hourlySalesMinor,
    required this.currencyCode,
  });

  final int salesMinor;
  final int ordersToday;
  final int runningOrders;
  final int freeTables;
  final int pendingBills;
  final int expensesTodayMinor;
  final Map<int, int> hourlySalesMinor;
  final String currencyCode;

  String formatMoney(int minor) {
    final symbol = currencyCode.toUpperCase() == 'PKR' ? 'Rs ' : '$currencyCode ';
    return '$symbol${NumberFormat('#,##0.00').format(minor / 100)}';
  }

  String get formattedSales => formatMoney(salesMinor);
}

class DashboardRepository {
  DashboardRepository(this.database);
  final PosDatabase database;

  Future<DashboardMetrics> load(String branchId, String currencyCode) async {
    final now = DateTime.now();
    final localStart = DateTime(now.year, now.month, now.day);
    final start = localStart.toUtc().toIso8601String();
    final end = localStart.add(const Duration(days: 1)).toUtc().toIso8601String();

    final sales = await database.raw.rawQuery('''
      SELECT COALESCE(SUM(total_minor), 0) AS amount
      FROM bills
      WHERE branch_id = ? AND status NOT IN ('void', 'cancelled')
        AND COALESCE(posted_at, created_at) >= ?
        AND COALESCE(posted_at, created_at) < ?
    ''', [branchId, start, end]);
    final orders = await database.raw.rawQuery('''
      SELECT
        COUNT(*) AS total,
        COALESCE(SUM(CASE WHEN status = 'open' THEN 1 ELSE 0 END), 0) AS running
      FROM orders
      WHERE branch_id = ? AND opened_at >= ? AND opened_at < ?
    ''', [branchId, start, end]);
    final tables = await database.raw.rawQuery('''
      SELECT COUNT(*) AS free_count
      FROM dining_tables t
      JOIN halls h ON h.id = t.hall_id
      WHERE h.branch_id = ? AND t.is_active = 1 AND t.status = 'free'
    ''', [branchId]);
    final pending = await database.raw.rawQuery('''
      SELECT COUNT(*) AS total
      FROM bills b
      WHERE b.branch_id = ? AND b.status NOT IN ('void', 'cancelled')
        AND b.total_minor > COALESCE((
          SELECT SUM(p.amount_minor) FROM payments p
          WHERE p.bill_id = b.id AND p.status = 'captured'
        ), 0)
    ''', [branchId]);
    final expenses = await database.raw.rawQuery('''
      SELECT COALESCE(SUM(amount_minor), 0) AS amount
      FROM expenses
      WHERE branch_id = ? AND created_at >= ? AND created_at < ?
    ''', [branchId, start, end]);
    final hourly = await database.raw.rawQuery('''
      SELECT CAST(strftime('%H', COALESCE(posted_at, created_at), 'localtime') AS INTEGER) AS hour,
        COALESCE(SUM(total_minor), 0) AS amount
      FROM bills
      WHERE branch_id = ? AND status NOT IN ('void', 'cancelled')
        AND COALESCE(posted_at, created_at) >= ?
        AND COALESCE(posted_at, created_at) < ?
      GROUP BY hour ORDER BY hour
    ''', [branchId, start, end]);

    int value(Map<String, Object?> row, String key) =>
        (row[key] as num?)?.toInt() ?? 0;

    return DashboardMetrics(
      salesMinor: value(sales.first, 'amount'),
      ordersToday: value(orders.first, 'total'),
      runningOrders: value(orders.first, 'running'),
      freeTables: value(tables.first, 'free_count'),
      pendingBills: value(pending.first, 'total'),
      expensesTodayMinor: value(expenses.first, 'amount'),
      hourlySalesMinor: {
        for (final row in hourly)
          (row['hour'] as num?)?.toInt() ?? 0:
              (row['amount'] as num?)?.toInt() ?? 0,
      },
      currencyCode: currencyCode,
    );
  }
}
