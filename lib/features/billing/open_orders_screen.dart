import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/domain/money.dart';
import '../../core/widgets/pos_navigation.dart';
import '../../core/widgets/pos_motion.dart';
import '../settings/restaurant_profile_provider.dart';
import 'billing_repository.dart';
import '../printers/printer_auto_print_service.dart';
import '../security/session_store.dart';

class OpenOrdersScreen extends ConsumerStatefulWidget {
  const OpenOrdersScreen({super.key});
  @override
  ConsumerState<OpenOrdersScreen> createState() => _OpenOrdersScreenState();
}

class _OpenOrdersScreenState extends ConsumerState<OpenOrdersScreen> {
  List<Map<String, Object?>> _orders = [];
  BillingRepository? _repository;
  PrinterAutoPrintService? _printerService;
  String? _branchId;
  String? _shiftId;
  bool _loading = true;
  bool _busy = false;
  String _filter = 'all';
  String _search = '';
  String? _error;
  bool _canDiscount = false;
  bool _canCancel = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final drawer = await db.raw.query(
        'cash_drawers',
        where: 'branch_id=? AND is_active=1',
        whereArgs: [profile.branchId],
        limit: 1,
      );
      final userId = await PosSessionStore.userId();
      String? shiftId;
      if (drawer.isNotEmpty && userId != null) {
        final shifts = await db.raw.query(
          'shifts',
          where: "drawer_id=? AND cashier_id=? AND status='open'",
          whereArgs: [drawer.first['id'], userId],
          orderBy: 'opened_at DESC',
          limit: 1,
        );
        if (shifts.isNotEmpty) shiftId = shifts.first['id'] as String;
      }
      final permissionRows = userId == null ? <Map<String,Object?>>[] : await db.raw.rawQuery("""
        SELECT p.code FROM user_roles ur
        JOIN role_permissions rp ON rp.role_id=ur.role_id
        JOIN permissions p ON p.id=rp.permission_id
        WHERE ur.user_id=?
      """, [userId]);
      final permissionCodes = permissionRows.map((r) => r['code'] as String).toSet();
      final rows = await db.raw.rawQuery("""
        SELECT MIN(o.id) AS id, MIN(o.order_no) AS order_no,
          MAX(o.order_type) AS order_type, MIN(o.opened_at) AS opened_at,
          MAX(COALESCE(ot.display_name, u.display_name, 'Staff')) AS order_taker_name,
          t.id AS table_id, t.name AS table_name, h.name AS hall_name,
          GROUP_CONCAT(o.order_no, ', ') AS order_numbers,
          MAX(CASE WHEN o.source='qr' THEN 1 ELSE 0 END) AS has_qr,
          MAX((SELECT b.bill_no FROM bills b JOIN bill_orders bo ON bo.bill_id=b.id WHERE bo.order_id=o.id ORDER BY b.created_at DESC LIMIT 1)) AS bill_no,
          (SELECT GROUP_CONCAT(oi.item_name_snapshot || ' × ' || CAST(oi.qty_milli / 1000.0 AS TEXT), ', ')
            FROM order_items oi JOIN orders oo ON oo.id=oi.order_id
            WHERE oo.branch_id=o.branch_id AND oo.status='open'
              AND ((o.table_id IS NOT NULL AND oo.table_id=o.table_id)
                OR (o.table_id IS NULL AND oo.id=o.id))) AS item_summary,
          COALESCE((SELECT SUM(b.total_minor) FROM bills b
            WHERE b.id IN (
              SELECT DISTINCT bo.bill_id FROM bill_orders bo
              JOIN orders o2 ON o2.id=bo.order_id
              WHERE o2.branch_id=o.branch_id AND o2.status='open'
                AND ((o.table_id IS NOT NULL AND o2.table_id=o.table_id)
                  OR (o.table_id IS NULL AND o2.id=o.id))
            )),0)
          + COALESCE((SELECT SUM(
              (oi.unit_price_minor * oi.qty_milli) / 1000
              - oi.discount_minor + oi.tax_minor
            )
            FROM order_items oi
            JOIN orders o2 ON o2.id=oi.order_id
            WHERE o2.branch_id=o.branch_id AND o2.status='open'
              AND NOT EXISTS (
                SELECT 1 FROM bill_orders bo WHERE bo.order_id=o2.id
              )
              AND ((o.table_id IS NOT NULL AND o2.table_id=o.table_id)
                OR (o.table_id IS NULL AND o2.id=o.id))
          ),0) AS total_minor,
          COALESCE((SELECT SUM(p.amount_minor) FROM payments p
            WHERE p.bill_id IN (
              SELECT DISTINCT bo.bill_id FROM bill_orders bo
              JOIN orders o2 ON o2.id=bo.order_id
              WHERE o2.branch_id=o.branch_id AND o2.status='open'
                AND ((o.table_id IS NOT NULL AND o2.table_id=o.table_id)
                  OR (o.table_id IS NULL AND o2.id=o.id))
            ) AND p.status='captured'),0) AS paid_minor
        FROM orders o
        LEFT JOIN dining_tables t ON t.id=o.table_id
        LEFT JOIN halls h ON h.id=t.hall_id
        LEFT JOIN order_takers ot ON ot.id=o.order_taker_id
        LEFT JOIN users u ON u.id=o.created_by
        WHERE o.branch_id=? AND o.status='open'
        GROUP BY CASE WHEN o.table_id IS NULL THEN o.id ELSE o.table_id END
        ORDER BY MIN(o.opened_at) ASC
      """, [profile.branchId]);
      final orders = rows.where((row) =>
        (row['total_minor'] as num).toInt() > (row['paid_minor'] as num).toInt()).toList();
      if (!mounted) return;
      setState(() {
        _branchId = profile.branchId;
        _shiftId = shiftId;
        _repository = BillingRepository(db);
        _printerService = PrinterAutoPrintService(db);
        _orders = orders;
        _canDiscount = permissionCodes.contains('sales.discount');
        _canCancel = permissionCodes.contains('sales.cancel');
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  List<Map<String, Object?>> get _visibleOrders => _orders.where((order) {
    final matchesFilter = _filter == 'all' || (_filter == 'qr' && (order['has_qr'] as int? ?? 0) == 1);
    final query = _search.trim().toLowerCase();
    final searchable = [
      order['table_name']?.toString() ?? '',
      order['order_numbers']?.toString() ?? '',
      order['order_no']?.toString() ?? '',
      order['bill_no']?.toString() ?? '',
      order['hall_name']?.toString() ?? '',
      order['order_taker_name']?.toString() ?? '',
    ].join(' ').toLowerCase();
    return matchesFilter && (query.isEmpty || searchable.contains(query));
  }).toList();

  String _money(int amount) => 'Rs ${(amount / 100).toStringAsFixed(2)}';

  Future<void> _collect(Map<String, Object?> order) async {
    final userId = await PosSessionStore.userId();
    if (userId == null) return;
    final total = (order['total_minor'] as num).toInt();
    final paid = (order['paid_minor'] as num).toInt();
    final remaining = total - paid;
    final amount = TextEditingController(text: (remaining / 100).toStringAsFixed(2));
    String method = 'cash';
    final discount = TextEditingController(text: '0');
    final accepted = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialog) => AlertDialog(
          title: Text('Bill • ${order['table_name'] == null ? 'Order #${order['order_no']}' : 'Table ${order['table_name']}'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _row('Order total', total),
              _row('Already paid', paid),
              _row('Remaining', remaining),
              if (_canDiscount) TextField(
                controller: discount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Discount (Rs)'),
                onChanged: (value) {
                  final amountValue = double.tryParse(value.trim()) ?? 0;
                  if (amountValue >= 0 && amountValue * 100 <= remaining) {
                    amount.text = ((remaining - (amountValue * 100).round()) / 100).toStringAsFixed(2);
                  }
                },
              ),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Receive now (Rs)'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: method,
                decoration: const InputDecoration(labelText: 'Payment method'),
                items: const [
                  DropdownMenuItem(value: 'cash', child: Text('Cash')),
                  DropdownMenuItem(value: 'card', child: Text('Card')),
                  DropdownMenuItem(value: 'bank', child: Text('Bank transfer')),
                  DropdownMenuItem(value: 'jazzcash', child: Text('JazzCash')),
                  DropdownMenuItem(value: 'easypaisa', child: Text('Easypaisa')),
                ],
                onChanged: (value) => setDialog(() => method = value ?? 'cash'),
              ),
              const SizedBox(height: 8),
              const Text('Partial payment bhi receive ki ja sakti hai.'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, 'back'), child: const Text('Back')),
            if (_canCancel) TextButton(onPressed: () => Navigator.pop(dialogContext, 'cancel'), child: const Text('Cancel bill / order')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, 'pay'), child: const Text('Receive payment')),
          ],
        ),
      ),
    );
    if (accepted == 'cancel') {
      amount.dispose();
      discount.dispose();
      final reasonController = TextEditingController();
      final reason = await showDialog<String>(context: context, builder: (d) => AlertDialog(
        title: const Text('Cancel order'),
        content: TextField(controller: reasonController, autofocus: true, maxLines: 2, decoration: const InputDecoration(labelText: 'Cancellation reason')),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Back')), FilledButton(onPressed: () => Navigator.pop(d, reasonController.text.trim()), child: const Text('Confirm cancel'))],
      ));
      final reasonText = reasonController.text.trim();
      reasonController.dispose();
      if (reason == null || reasonText.length < 3) return;
      setState(() => _busy = true);
      try {
        await _repository!.cancelOpenOrder(branchId: _branchId!, orderId: order['id'] as String, userId: userId, reason: reasonText);
        await _load();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Order cancel ho gaya.')));
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cancel nahi hua: $error')));
      } finally { if (mounted) setState(() => _busy = false); }
      return;
    }
    if (accepted != 'pay') { amount.dispose(); discount.dispose(); return; }
    if (_shiftId == null) {
      amount.dispose();
      discount.dispose();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment lene se pehle cashier shift open karein.')),
      );
      return;
    }
    int parsedMinor;
    int discountMinor;
    try {
      parsedMinor = Money.parseMinorUnits(amount.text);
      discountMinor = discount.text.trim().isEmpty
          ? 0 : Money.parseMinorUnits(discount.text);
    } catch (_) {
      amount.dispose();
      discount.dispose();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Amount 2 decimal places tak valid enter karein.')),
      );
      return;
    }
    amount.dispose();
    discount.dispose();
    if (parsedMinor <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Valid payment amount enter karein.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await _repository!.settleOpenOrder(
        branchId: _branchId!,
        orderId: order['id'] as String,
        shiftId: _shiftId!,
        userId: userId,
        payments: [(method: method, amountMinor: parsedMinor)],
        discountMinor: discountMinor,
      );
      final printWarnings = <String>[];
      try {
        printWarnings.addAll(await _printerService?.printAfterCheckout(result.billId) ?? const <String>[]);
      } catch (printError) {
        printWarnings.add('Bill saved, but printer error: $printError');
      }
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.status == 'paid'
          ? 'Order #${order['order_no']} paid • Table released.'
          : 'Partial payment saved • Remaining ${_money(result.totalMinor - result.paidMinor)}')),
      );
      if (printWarnings.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(printWarnings.join(' • '))));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Payment save nahi hui: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String label, int amount) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [Text(label), NumberOdometer(value: _money(amount), style: const TextStyle(fontWeight: FontWeight.w700))],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    drawer: const PosNavigationDrawer(),
    bottomNavigationBar: const PosBottomNavigationBar(),
    appBar: AppBar(
      leading: const PosMenuButton(),
      title: const Text('Pending orders & billing'),
      actions: [IconButton(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh_rounded))],
    ),
    body: _loading
      ? const Center(child: CircularProgressIndicator())
      : _error != null
        ? Center(child: Text(_error!))
        : _visibleOrders.isEmpty
          ? RefreshIndicator(
              onRefresh: _load,
              child: ListView(children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      onChanged: (value) => setState(() => _search = value),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search_rounded),
                        hintText: 'Search table, bill number or order number',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      ChoiceChip(label: const Text('All pending tables'), selected: _filter == 'all', onSelected: (_) => setState(() => _filter = 'all')),
                      ChoiceChip(label: const Text('Customer QR orders'), selected: _filter == 'qr', onSelected: (_) => setState(() => _filter = 'qr')),
                    ]),
                  ]),
                ),
                const SizedBox(height: 120),
                Center(child: Text(_filter == 'qr' ? 'No pending customer QR orders.' : 'No pending table orders.')),
              ]),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _visibleOrders.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      TextField(
                        onChanged: (value) => setState(() => _search = value),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: 'Search table, bill number or order number',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        ChoiceChip(label: const Text('All pending tables'), selected: _filter == 'all', onSelected: (_) => setState(() => _filter = 'all')),
                        ChoiceChip(label: const Text('Customer QR orders'), selected: _filter == 'qr', onSelected: (_) => setState(() => _filter = 'qr')),
                      ]),
                    ]),
                  );
                  final order = _visibleOrders[index - 1];
                  final total = (order['total_minor'] as num).toInt();
                  final paid = (order['paid_minor'] as num).toInt();
                  final remaining = total - paid;
                  final table = order['table_name'] as String?;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(child: Text('Orders #${order['order_numbers'] ?? order['order_no']}',
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
                            Chip(label: Text((order['order_type'] as String).replaceAll('_', ' ').toUpperCase())),
                          ]),
                          Text(table == null ? 'No table' : '${order['hall_name']} • Table $table'),
                          Text('Order taker: ${order['order_taker_name'] ?? 'Staff'}', style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
                          if ((order['has_qr'] as int? ?? 0) == 1)
                            const Chip(label: Text('Includes customer QR order')),
                          Text('First order: ${order['opened_at']}'),
                          if (order['bill_no'] != null) Text('Existing bill: #${order['bill_no']}'),
                          Text('Items: ${order['item_summary'] ?? 'No items'}'),
                          const Divider(),
                          _row('Total', total),
                          _row('Paid', paid),
                          _row('Remaining', remaining),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _busy ? null : () => _collect(order),
                              icon: const Icon(Icons.payments_rounded),
                              label: const Text('Create / settle bill'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
  );
}
