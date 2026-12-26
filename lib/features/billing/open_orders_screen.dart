import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/widgets/pos_navigation.dart';
import '../settings/restaurant_profile_provider.dart';
import 'billing_repository.dart';
import '../security/session_store.dart';

class OpenOrdersScreen extends ConsumerStatefulWidget {
  const OpenOrdersScreen({super.key});
  @override
  ConsumerState<OpenOrdersScreen> createState() => _OpenOrdersScreenState();
}

class _OpenOrdersScreenState extends ConsumerState<OpenOrdersScreen> {
  List<Map<String, Object?>> _orders = [];
  BillingRepository? _repository;
  String? _branchId;
  String? _shiftId;
  bool _loading = true;
  bool _busy = false;
  String? _error;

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
      final rows = await db.raw.rawQuery("""
        SELECT o.id,o.order_no,o.order_type,o.opened_at,t.name AS table_name,
          h.name AS hall_name,
          COALESCE(
            (SELECT b.total_minor FROM bills b WHERE b.order_id=o.id ORDER BY b.created_at DESC LIMIT 1),
            (SELECT SUM((oi.unit_price_minor * oi.qty_milli) / 1000)
              FROM order_items oi WHERE oi.order_id=o.id),0
          ) AS total_minor,
          COALESCE((SELECT SUM(p.amount_minor) FROM payments p
            JOIN bills b ON b.id=p.bill_id
            WHERE b.order_id=o.id AND p.status='captured'),0) AS paid_minor
        FROM orders o
        LEFT JOIN dining_tables t ON t.id=o.table_id
        LEFT JOIN halls h ON h.id=t.hall_id
        WHERE o.branch_id=? AND o.status='open'
        ORDER BY o.opened_at ASC
      """, [profile.branchId]);
      final orders = rows.where((row) =>
        (row['total_minor'] as num).toInt() > (row['paid_minor'] as num).toInt()).toList();
      if (!mounted) return;
      setState(() {
        _branchId = profile.branchId;
        _shiftId = shiftId;
        _repository = BillingRepository(db);
        _orders = orders;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  String _money(int amount) => 'Rs ${(amount / 100).toStringAsFixed(2)}';

  Future<void> _collect(Map<String, Object?> order) async {
    if (_shiftId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment lene se pehle cashier shift open karein.')),
      );
      return;
    }
    final userId = await PosSessionStore.userId();
    if (userId == null) return;
    final total = (order['total_minor'] as num).toInt();
    final paid = (order['paid_minor'] as num).toInt();
    final remaining = total - paid;
    final amount = TextEditingController(text: (remaining / 100).toStringAsFixed(2));
    String method = 'cash';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialog) => AlertDialog(
          title: Text('Bill • Order #${order['order_no']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _row('Order total', total),
              _row('Already paid', paid),
              _row('Remaining', remaining),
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
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Back')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Receive payment')),
          ],
        ),
      ),
    );
    if (accepted != true) { amount.dispose(); return; }
    final parsed = double.tryParse(amount.text.trim());
    amount.dispose();
    if (parsed == null || parsed <= 0) {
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
        payments: [(method: method, amountMinor: (parsed * 100).round())],
      );
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.status == 'paid'
          ? 'Order #${order['order_no']} paid • Table released.'
          : 'Partial payment saved • Remaining ${_money(result.totalMinor - result.paidMinor)}')),
      );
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
      children: [Text(label), Text(_money(amount), style: const TextStyle(fontWeight: FontWeight.w700))],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    drawer: const PosNavigationDrawer(),
    bottomNavigationBar: const PosBottomNavigationBar(),
    appBar: AppBar(
      leading: const PosMenuButton(),
      title: const Text('Open orders & billing'),
      actions: [IconButton(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh_rounded))],
    ),
    body: _loading
      ? const Center(child: CircularProgressIndicator())
      : _error != null
        ? Center(child: Text(_error!))
        : _orders.isEmpty
          ? RefreshIndicator(
              onRefresh: _load,
              child: ListView(children: const [
                SizedBox(height: 220),
                Center(child: Text('No unpaid orders. Waiter and QR orders will appear here.')),
              ]),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _orders.length,
                itemBuilder: (context, index) {
                  final order = _orders[index];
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
                            Expanded(child: Text('Order #${order['order_no']}',
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
                            Chip(label: Text((order['order_type'] as String).replaceAll('_', ' ').toUpperCase())),
                          ]),
                          Text(table == null ? 'No table' : '${order['hall_name']} • Table $table'),
                          Text('Opened: ${order['opened_at']}'),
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
