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
      WHERE branch_id = ? AND status != 'void'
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
    final recent = await database.raw.rawQuery('''
      SELECT bill_no, total_minor, status, created_at
      FROM bills
      WHERE branch_id = ? AND status != 'void'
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
    );
  }
}
