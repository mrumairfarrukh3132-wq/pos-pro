import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import '../security/security_repository.dart';
import '../security/session_store.dart';
import 'reports_repository.dart';
import '../../core/widgets/pos_navigation.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  DateTime _date = DateTime.now();
  DailySalesReport? _report;
  DailySalesReport? _previousReport;
  List<DailySalesReport> _weekReports = [];
  bool _loading = true;
  String? _error;

  String _money(int minor) => 'Rs ${(minor / 100).toStringAsFixed(2)}';

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final repository = ReportsRepository(db);
      final selectedDate = DateTime(_date.year, _date.month, _date.day);
      final results = await Future.wait([
        repository.loadDailySales(branchId: profile.branchId, date: selectedDate),
        repository.loadDailySales(
          branchId: profile.branchId,
          date: selectedDate.subtract(const Duration(days: 1)),
        ),
      ]);
      final weekReports = await Future.wait(List.generate(
        7,
        (index) => repository.loadDailySales(
          branchId: profile.branchId,
          date: selectedDate.subtract(Duration(days: 6 - index)),
        ),
      ));
      if (!mounted) return;
      setState(() {
        _report = results[0];
        _previousReport = results[1];
        _weekReports = weekReports;
        _loading = false;
      });
      await SecurityRepository(db).recordActivity(
        branchId: profile.branchId, actorId: await PosSessionStore.userId(),
        action: 'report_generated', entityType: 'report', entityId: 'daily_sales',
        reason: 'Daily sales report generated',
        details: {'date': selectedDate.toIso8601String(), 'billCount': results[0].billCount},
      );
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Future<void> _copyCsv(DailySalesReport report) async {
    final rows = <List<String>>[
      ['POS PRO Daily Sales Report'],
      ['Date', '${report.date.year}-${report.date.month.toString().padLeft(2, '0')}-${report.date.day.toString().padLeft(2, '0')}'],
      ['Metric', 'Amount (PKR)'],
      ['Bills', report.billCount.toString()],
      ['Gross sales', (report.grossSalesMinor / 100).toStringAsFixed(2)],
      ['Average bill', (report.averageBillMinor / 100).toStringAsFixed(2)],
      ['Discounts', (report.discountMinor / 100).toStringAsFixed(2)],
      ['Tax', (report.taxMinor / 100).toStringAsFixed(2)],
      ['Service charges', (report.serviceChargeMinor / 100).toStringAsFixed(2)],
      ['Payments received', (report.paidMinor / 100).toStringAsFixed(2)],
      ['Refunds', (report.refundMinor / 100).toStringAsFixed(2)],
      ['Expenses', (report.expenseMinor / 100).toStringAsFixed(2)],
      ...report.discountBreakdown.entries.map((entry) => ['Discount reason: ${entry.key}', (entry.value / 100).toStringAsFixed(2)]),
      ['Refund detail', 'Bill No,Amount,Reason,Payment Method,Approved By,Date'],
      ...report.refundDetails.map((item) => ['Refund', '${item['bill_no']},${((item['amount_minor'] as num?)?.toInt() ?? 0) / 100},${item['reason']},${item['payment_method']},${item['approved_by']},${item['created_at']}']),
      ['Void / cancellation detail', 'Bill No,Amount,Reason,Date'],
      ...report.voidDetails.map((item) => ['Void', '${item['bill_no']},${((item['total_minor'] as num?)?.toInt() ?? 0) / 100},${item['reason']},${item['created_at']}']),
      ...report.expensesByCategory.entries.map((entry) => ['Expense: ${entry.key}', (entry.value / 100).toStringAsFixed(2)]),
      ...report.hourlySales.entries.map((entry) => ['Hour ${entry.key.toString().padLeft(2, '0')}:00 sales', (entry.value / 100).toStringAsFixed(2)]),
      ...report.paymentTotals.entries.map((entry) => [entry.key, (entry.value / 100).toStringAsFixed(2)]),
      [],
      ['Bill No', 'Status', 'Total (PKR)', 'Created At'],
      ...report.recentBills.map((bill) => [
        '${bill['bill_no']}', '${bill['status']}',
        (((bill['total_minor'] as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2),
        '${bill['created_at']}',
      ]),
    ];
    String cell(String value) => '"' + value.replaceAll('"', '""') + '"';
    final csv = rows.map((row) => row.map(cell).join(',')).join('\r\n');
    await Clipboard.setData(ClipboardData(text: csv));
    final profile = await ref.read(restaurantProfileProvider.future);
    final db = await ref.read(posDatabaseProvider.future);
    await SecurityRepository(db).recordActivity(
      branchId: profile.branchId, actorId: await PosSessionStore.userId(),
      action: 'report_exported', entityType: 'report', entityId: 'daily_sales',
      reason: 'Daily sales CSV report copied',
      details: {'date': report.date.toIso8601String(), 'billCount': report.billCount},
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('CSV report clipboard mein copy ho gayi.')),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      helpText: 'Select report date',
    );
    if (picked == null || !mounted) return;
    setState(() => _date = DateTime(picked.year, picked.month, picked.day));
    _load();
  }

  void _changeDay(int days) {
    setState(() => _date = _date.add(Duration(days: days)));
    _load();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Sales reports'), actions: [
        IconButton(tooltip: 'Choose report date', onPressed: _loading ? null : _pickDate, icon: const Icon(Icons.calendar_month)),
        IconButton(tooltip: 'Copy CSV report', onPressed: _loading || report == null ? null : () => _copyCsv(report), icon: const Icon(Icons.copy_all)),
        IconButton(tooltip: 'Refresh report', onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh)),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!)))
              : report == null
                  ? const Center(child: Text('Report unavailable.'))
                  : ListView(padding: const EdgeInsets.all(16), children: [
                      Card(child: Padding(padding: const EdgeInsets.all(12), child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(onPressed: () => _changeDay(-1), icon: const Icon(Icons.chevron_left)),
                          Expanded(child: Text(
                            '${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                          )),
                          IconButton(onPressed: _date.year == DateTime.now().year &&
                            _date.month == DateTime.now().month && _date.day == DateTime.now().day
                            ? null : () => _changeDay(1), icon: const Icon(Icons.chevron_right)),
                        ],
                      ))),
                      Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Gross sales'),
                          const SizedBox(height: 6),
                          Text(_money(report.grossSalesMinor),
                            style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 12),
                          Row(children: [
                            Expanded(child: _metric('Bills', '${report.billCount}')),
                            Expanded(child: _metric('Average bill', _money(report.averageBillMinor))),
                          ]),
                        ],
                      ))),
                      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Compared with previous day',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 10),
                          _comparisonMetric(
                            'Gross sales',
                            report.grossSalesMinor,
                            _previousReport?.grossSalesMinor ?? 0,
                          ),
                          const SizedBox(height: 8),
                          _comparisonMetric(
                            'Bill count',
                            report.billCount,
                            _previousReport?.billCount ?? 0,
                            isCount: true,
                          ),
                        ],
                      ))),
                      _weekTrendCard(),
                      _hourlySalesCard(report),
                      Text('Sales breakdown', style: Theme.of(context).textTheme.titleLarge),
                      Card(child: Column(children: [
                        _row('Discounts', report.discountMinor),
                        _row('Tax collected', report.taxMinor),
                        _row('Service charges', report.serviceChargeMinor),
                        const Divider(height: 1),
                        _row('Payments received', report.paidMinor),
                        _row('Refunds', -report.refundMinor),
                        for (final entry in report.paymentTotals.entries)
                          _row(entry.key.toUpperCase(), entry.value),
                      ])),
                      const SizedBox(height: 8),
                      Text('Expenses', style: Theme.of(context).textTheme.titleLarge),
                      Card(child: Column(children: [
                        ListTile(
                          title: const Text('Total expenses'),
                          trailing: Text(_money(report.expenseMinor),
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        if (report.expensesByCategory.isEmpty)
                          const ListTile(title: Text('No expenses recorded for this day.'))
                        else
                          for (final entry in report.expensesByCategory.entries)
                            _row(entry.key, entry.value),
                      ])),
                      const SizedBox(height: 8),
                      Text('Discount breakdown', style: Theme.of(context).textTheme.titleLarge),
                      Card(child: Column(children: [
                        ListTile(title: const Text('Total discounts'), trailing: Text(_money(report.discountMinor), style: const TextStyle(fontWeight: FontWeight.bold))),
                        if (report.discountBreakdown.isEmpty)
                          const ListTile(title: Text('No discount adjustments recorded.'))
                        else
                          for (final entry in report.discountBreakdown.entries) _row(entry.key, entry.value),
                      ])),
                      const SizedBox(height: 8),
                      Text('Refund details', style: Theme.of(context).textTheme.titleLarge),
                      Card(child: Column(children: [
                        ListTile(title: const Text('Total refunds'), trailing: Text(_money(report.refundMinor), style: const TextStyle(fontWeight: FontWeight.bold))),
                        if (report.refundDetails.isEmpty)
                          const ListTile(title: Text('No refunds recorded for this day.'))
                        else
                          for (final item in report.refundDetails) ListTile(
                            leading: const Icon(Icons.currency_exchange),
                            title: Text('Bill #${item['bill_no']} • ${_money((item['amount_minor'] as num?)?.toInt() ?? 0)}'),
                            subtitle: Text('${item['reason']}\n${item['payment_method']} • ${item['approved_by']}\n${item['created_at']}'),
                            isThreeLine: true,
                          ),
                      ])),
                      const SizedBox(height: 8),
                      Text('Voids & cancellations', style: Theme.of(context).textTheme.titleLarge),
                      Card(child: Column(children: [
                        ListTile(title: const Text('Voided bills'), trailing: Text('${report.voidDetails.length}', style: const TextStyle(fontWeight: FontWeight.bold))),
                        if (report.voidDetails.isEmpty)
                          const ListTile(title: Text('No voided bills recorded for this day.'))
                        else
                          for (final item in report.voidDetails) ListTile(
                            leading: const Icon(Icons.cancel_outlined),
                            title: Text('Bill #${item['bill_no']} • ${_money((item['total_minor'] as num?)?.toInt() ?? 0)}'),
                            subtitle: Text('${item['reason']}\n${item['created_at']}'),
                            isThreeLine: true,
                          ),
                      ])),
                      const SizedBox(height: 8),
                      Text('Bills for this day', style: Theme.of(context).textTheme.titleLarge),
                      if (report.recentBills.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Is date par koi bill record nahi hai.')))
                      else
                        ...report.recentBills.map((bill) => Card(child: ListTile(
                          leading: const Icon(Icons.receipt_long_outlined),
                          title: Text('Bill #${bill['bill_no']}'),
                          subtitle: Text('${bill['status']} • ${bill['created_at']}'),
                          trailing: Text(_money((bill['total_minor'] as num?)?.toInt() ?? 0)),
                        ))),
                    ]),
    );
  }

  Widget _weekTrendCard() {
    final weeklySales = _weekReports.fold<int>(
      0,
      (sum, item) => sum + item.grossSalesMinor,
    );
    final weeklyBills = _weekReports.fold<int>(
      0,
      (sum, item) => sum + item.billCount,
    );
    final bestDay = _weekReports.isEmpty
        ? null
        : _weekReports.reduce((a, b) =>
            a.grossSalesMinor >= b.grossSalesMinor ? a : b);
    final maxSales = _weekReports.fold<int>(
      0,
      (highest, item) => item.grossSalesMinor > highest
          ? item.grossSalesMinor
          : highest,
    );
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('7-day sales summary',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _metric('Total sales', _money(weeklySales))),
                Expanded(child: _metric('Total bills', '$weeklyBills')),
                Expanded(child: _metric('Daily average',
                    _money(weeklySales ~/ 7))),
              ],
            ),
            if (bestDay != null && bestDay.grossSalesMinor > 0) ...[
              const SizedBox(height: 10),
              Text(
                'Best day: ${bestDay.date.day.toString().padLeft(2, '0')}/${bestDay.date.month.toString().padLeft(2, '0')} — ${_money(bestDay.grossSalesMinor)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const Divider(height: 22),
            const Text('Daily sales trend',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            for (final item in _weekReports) ...[
              Row(
                children: [
                  SizedBox(
                    width: 42,
                    child: Text(weekdays[item.date.weekday - 1],
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: maxSales == 0
                          ? 0
                          : item.grossSalesMinor / maxSales,
                      minHeight: 9,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 94,
                    child: Text(_money(item.grossSalesMinor),
                        textAlign: TextAlign.end,
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }

  Widget _hourlySalesCard(DailySalesReport report) {
    final maxSales = report.hourlySales.values.fold<int>(
      0, (highest, amount) => amount > highest ? amount : highest,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Hourly sales',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            if (report.hourlySales.isEmpty)
              const Text('No posted sales for this date.')
            else
              for (final entry in report.hourlySales.entries) ...[
                Row(children: [
                  SizedBox(
                    width: 52,
                    child: Text(
                      '${entry.key.toString().padLeft(2, '0')}:00',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Expanded(child: LinearProgressIndicator(
                    value: maxSales == 0 ? 0 : entry.value / maxSales,
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(8),
                  )),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 94,
                    child: Text(_money(entry.value),
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.bodySmall),
                  ),
                ]),
                const SizedBox(height: 8),
              ],
          ],
        ),
      ),
    );
  }

  Widget _comparisonMetric(String label, int current, int previous, {bool isCount = false}) {
    final difference = current - previous;
    final percent = previous == 0
        ? null
        : (difference / previous.abs()) * 100;
    final direction = difference > 0 ? '↑' : difference < 0 ? '↓' : '—';
    final change = percent == null
        ? (current == 0 ? 'No change' : 'No previous-day data')
        : '$direction ${percent.abs().toStringAsFixed(1)}%';
    final color = difference > 0
        ? Colors.green
        : difference < 0
            ? Colors.red
            : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(label)),
        Text(isCount ? '$current' : _money(current)),
        const SizedBox(width: 10),
        Text(change, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _metric(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [Text(label, style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))],
  );

  Widget _row(String label, int amount) => ListTile(
    dense: true, title: Text(label), trailing: Text(_money(amount)));
}
