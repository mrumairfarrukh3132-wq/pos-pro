import '../../core/database/pos_database.dart';

class DailySalesReport {
  const DailySalesReport({
    required this.date,
    required this.billCount,
    required this.grossSalesMinor,
    required this.discountMinor,
    required this.taxMinor,
    required this.serviceChargeMinor,
    required this.paidMinor,
    required this.refundMinor,
    required this.paymentTotals,
    required this.recentBills,
    required this.expenseMinor,
    required this.expensesByCategory,
    required this.hourlySales,
    required this.discountBreakdown,
    required this.refundDetails,
    required this.voidDetails,
  });

  final DateTime date;
  final int billCount;
  final int grossSalesMinor;
  final int discountMinor;
  final int taxMinor;
  final int serviceChargeMinor;
  final int paidMinor;
  final int refundMinor;
  final Map<String, int> paymentTotals;
  final List<Map<String, Object?>> recentBills;
  final int expenseMinor;
  final Map<String, int> expensesByCategory;
  final Map<int, int> hourlySales;
  final Map<String, int> discountBreakdown;
  final List<Map<String, Object?>> refundDetails;
  final List<Map<String, Object?>> voidDetails;

  int get averageBillMinor => billCount == 0 ? 0 : grossSalesMinor ~/ billCount;
}

class ReportsRepository {
  ReportsRepository(this.database);
  final PosDatabase database;

  Future<DailySalesReport> loadDailySales({
    required String branchId,
    required DateTime date,
  }) async {
    final day = DateTime(date.year, date.month, date.day);
    final start = day.toUtc().toIso8601String();
    final end = day.add(const Duration(days: 1)).toUtc().toIso8601String();

    final bills = await database.raw.rawQuery('''
      SELECT COUNT(*) AS bill_count,
        COALESCE(SUM(total_minor), 0) AS gross_sales,
        COALESCE(SUM(discount_minor), 0) AS discounts,
        COALESCE(SUM(tax_minor), 0) AS taxes,
        COALESCE(SUM(service_charge_minor), 0) AS service_charges
      FROM bills
      WHERE branch_id = ? AND status NOT IN ('void', 'cancelled')
        AND COALESCE(posted_at, created_at) >= ?
        AND COALESCE(posted_at, created_at) < ?
    ''', [branchId, start, end]);
    final payments = await database.raw.rawQuery('''
      SELECT p.method, COALESCE(SUM(p.amount_minor), 0) AS amount
      FROM payments p
      JOIN bills b ON b.id = p.bill_id
      WHERE b.branch_id = ? AND p.status = 'captured'
        AND p.received_at >= ? AND p.received_at < ?
      GROUP BY p.method ORDER BY p.method
    ''', [branchId, start, end]);
    final refunds = await database.raw.rawQuery('''
      SELECT COALESCE(SUM(r.amount_minor), 0) AS amount
      FROM refunds r
      JOIN bills b ON b.id = r.bill_id
      WHERE b.branch_id = ? AND r.created_at >= ? AND r.created_at < ?
    ''', [branchId, start, end]);
    final expenses = await database.raw.rawQuery('''
      SELECT COALESCE(c.name, 'Uncategorised') AS category,
        COALESCE(SUM(e.amount_minor), 0) AS amount
      FROM expenses e
      LEFT JOIN expense_categories c ON c.id = e.category_id
      WHERE e.branch_id = ? AND e.created_at >= ? AND e.created_at < ?
      GROUP BY c.name ORDER BY amount DESC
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
    final discountRows = await database.raw.rawQuery('''
      SELECT COALESCE(NULLIF(reason, ''), 'Unspecified') AS reason,
        COALESCE(SUM(amount_minor), 0) AS amount
      FROM bill_adjustments a
      JOIN bills b ON b.id = a.bill_id
      WHERE b.branch_id = ? AND a.type = 'discount'
        AND a.created_at >= ? AND a.created_at < ?
      GROUP BY reason ORDER BY amount DESC
    ''', [branchId, start, end]);
    final refundDetails = await database.raw.rawQuery('''
      SELECT r.id, b.bill_no, r.amount_minor, r.reason, r.created_at,
        COALESCE(p.method, 'Unknown') AS payment_method,
        COALESCE(u.display_name, 'Not recorded') AS approved_by
      FROM refunds r
      JOIN bills b ON b.id = r.bill_id
      LEFT JOIN payments p ON p.id = r.payment_id
      LEFT JOIN users u ON u.id = r.approved_by
      WHERE b.branch_id = ? AND r.created_at >= ? AND r.created_at < ?
      ORDER BY r.created_at DESC LIMIT 100
    ''', [branchId, start, end]);
    final voidDetails = await database.raw.rawQuery('''
      SELECT b.id, b.bill_no, b.total_minor, b.created_at,
        COALESCE((SELECT al.reason FROM audit_logs al
          WHERE al.entity_type = 'bill' AND al.entity_id = b.id
            AND al.reason IS NOT NULL AND al.reason != ''
          ORDER BY al.created_at DESC LIMIT 1), 'Reason not recorded') AS reason
      FROM bills b
      WHERE b.branch_id = ? AND b.status = 'void'
        AND COALESCE(b.posted_at, b.created_at) >= ?
        AND COALESCE(b.posted_at, b.created_at) < ?
      ORDER BY b.created_at DESC LIMIT 100
    ''', [branchId, start, end]);
    final recent = await database.raw.rawQuery('''
      SELECT bill_no, total_minor, status, created_at
      FROM bills
      WHERE branch_id = ? AND status NOT IN ('void', 'cancelled')
        AND COALESCE(posted_at, created_at) >= ?
        AND COALESCE(posted_at, created_at) < ?
      ORDER BY created_at DESC LIMIT 50
    ''', [branchId, start, end]);

    int value(String key) => (bills.first[key] as num?)?.toInt() ?? 0;
    final paymentTotals = <String, int>{
      for (final row in payments)
        (row['method'] as String? ?? 'other'): (row['amount'] as num?)?.toInt() ?? 0,
    };
    return DailySalesReport(
      date: day,
      billCount: value('bill_count'),
      grossSalesMinor: value('gross_sales'),
      discountMinor: value('discounts'),
      taxMinor: value('taxes'),
      serviceChargeMinor: value('service_charges'),
      paidMinor: paymentTotals.values.fold<int>(0, (sum, amount) => sum + amount),
      refundMinor: (refunds.first['amount'] as num?)?.toInt() ?? 0,
      paymentTotals: paymentTotals,
      recentBills: recent,
      expenseMinor: expenses.fold<int>(0,
          (sum, row) => sum + ((row['amount'] as num?)?.toInt() ?? 0)),
      expensesByCategory: {
        for (final row in expenses)
          (row['category'] as String? ?? 'Uncategorised'):
              (row['amount'] as num?)?.toInt() ?? 0,
      },
      hourlySales: {
        for (final row in hourly)
          (row['hour'] as num?)?.toInt() ?? 0:
              (row['amount'] as num?)?.toInt() ?? 0,
      },
      discountBreakdown: {
        for (final row in discountRows)
          (row['reason'] as String? ?? 'Unspecified'):
              (row['amount'] as num?)?.toInt() ?? 0,
      },
      refundDetails: refundDetails,
      voidDetails: voidDetails,
    );
  }
}
