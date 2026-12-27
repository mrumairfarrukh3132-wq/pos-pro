import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/database_provider.dart';
import '../billing/billing_repository.dart';
import '../menu/menu_repository.dart';
import '../settings/restaurant_profile_provider.dart';
import '../security/session_store.dart';
import '../../core/widgets/pos_navigation.dart';
import '../../core/widgets/pos_motion.dart';
import 'order_entry_repository.dart';

class OrderTakerScreen extends ConsumerStatefulWidget {
  const OrderTakerScreen({super.key});
  @override
  ConsumerState<OrderTakerScreen> createState() => _OrderTakerScreenState();
}

class _OrderTakerScreenState extends ConsumerState<OrderTakerScreen> {
  MenuData? _menu;
  OrderEntryRepository? _repository;
  List<Map<String, Object?>> _tables = [];
  String? _tableId;
  String? _userId;
  String _userName = 'Order Taker';
  bool _loading = true;
  bool _sending = false;
  String? _lastShareText;
  String? _error;
  final List<CartLine> _cart = [];
  final Set<int> _removingCartLines = {};

  void _removeCartLine(CartLine line) {
    final key = line.hashCode;
    if (_removingCartLines.contains(key)) return;
    setState(() => _removingCartLines.add(key));
    Future.delayed(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      setState(() { _cart.remove(line); _removingCartLines.remove(key); });
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cart.clear();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final userId = await PosSessionStore.userId();
      if (userId == null) throw StateError('Login session expire ho gaya.');
      final userRows = await db.raw.query('users', columns: ['display_name'], where: 'id = ? AND branch_id = ? AND is_active = 1', whereArgs: [userId, profile.branchId], limit: 1);
      if (userRows.isEmpty) throw StateError('Staff account active nahi hai.');
      final userName = userRows.first['display_name'] as String? ?? 'Order Taker';
      final menu = await MenuRepository(db).load();
      final tables = await db.raw.rawQuery('''
        SELECT t.id,t.name,t.capacity,t.status,h.name AS hall_name
        FROM dining_tables t JOIN halls h ON h.id=t.hall_id
        WHERE h.branch_id=? AND t.status!='cleaning'
        ORDER BY h.sort_order,t.name
      ''', [profile.branchId]);
      if (!mounted) return;
      setState(() {
        _menu = menu;
        _tables = tables;
        _userId = userId;
        _userName = userName;
        _repository = OrderEntryRepository(db);
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  void _add(MenuItem item) {
    final price = item.displayPrice;
    if (price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${item.name}: price missing hai.')),
      );
      return;
    }
    final variant = item.variants.isEmpty ? null : item.variants.first;
    final selectedPrice = variant?.priceMinor ?? price;
    final index = _cart.indexWhere((line) =>
      line.item.id == item.id && line.variant?.id == variant?.id);
    setState(() {
      if (index >= 0) {
        _cart[index].quantity++;
      } else {
        _cart.add(CartLine(item: item, unitPriceMinor: selectedPrice, variant: variant));
      }
    });
  }

  String _shareText({int? orderNo}) {
    final table = _tables.where((row) => row['id'] == _tableId).toList();
    final tableLabel = table.isEmpty ? 'Table not selected' : '${table.first['hall_name']} • ${table.first['name']}';
    final itemLines = _cart.map((line) =>
      '${line.quantity} × ${line.item.name}${line.variant == null ? '' : ' • ${line.variant!.name}'} = ${_money(line.lineTotalMinor)}').join('\n');
    return [
      'POS PRO — WAITER ORDER',
      if (orderNo != null) 'Order #$orderNo',
      'Table: $tableLabel',
      'Order taker: $_userName',
      '',
      itemLines,
      '',
      'Total: ${_money(_cart.fold<int>(0, (sum, line) => sum + line.lineTotalMinor))}',
      'Status: Sent to kitchen • Payment pending',
    ].join('\n');
  }

  Future<void> _share([String? message]) async {
    final text = message ?? _lastShareText ?? _shareText();
    if (text.trim().isEmpty) return;
    await Share.share(text, subject: 'POS PRO waiter order');
  }

  Future<void> _send() async {
    if (_tableId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pehle table select karein.')),
      );
      return;
    }
    if (_cart.isEmpty || _repository == null || _menu == null || _userId == null) return;
    setState(() => _sending = true);
    try {
      final shareDraft = _shareText();
      final orderNo = await _repository!.sendToKitchen(
        branchId: _menu!.branchId,
        userId: _userId!,
        tableId: _tableId!,
        cart: _cart,
      );
      if (!mounted) return;
      setState(() {
        _lastShareText = shareDraft.replaceFirst('POS PRO — WAITER ORDER', 'POS PRO — WAITER ORDER #$orderNo');
        _cart.clear();
        _tableId = null;
        _sending = false;
      });
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Order #$orderNo kitchen ko send ho gaya.')),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Order send nahi hua: $error')),
        );
      }
    }
  }

  String _money(int minor) => 'Rs ${(minor / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    if (_loading || _menu == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Order taker')),
        body: Center(child: _loading ? const CircularProgressIndicator() : Text(_error ?? 'Order menu load nahi hua.')),
      );
    }
    final menu = _menu!;
    final items = menu.items.where((item) => item.available).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Take order'),
        leading: const PosMenuButton(),
        actions: [
          IconButton(
            tooltip: 'Logout',
            onPressed: () async {
              await PosSessionStore.signOut();
              if (context.mounted) context.go('/login');
            },
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Card(elevation: 0, color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(padding: const EdgeInsets.all(16), child: Row(children: [
                CircleAvatar(radius: 24, backgroundColor: Theme.of(context).colorScheme.primary, child: const Icon(Icons.restaurant_menu_rounded, color: Colors.white)),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Welcome, $_userName', maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text('Take orders • Send KOT • Track your table', style: Theme.of(context).textTheme.bodySmall),
                ])),
                Column(children: [Text('${_cart.length}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)), const Text('Items', style: TextStyle(fontSize: 11))]),
              ]))),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: DropdownButtonFormField<String>(
              value: _tableId,
              decoration: InputDecoration(
                labelText: 'Select customer table',
                helperText: _tableId == null ? 'Choose the table before adding items.' : 'Table selected — ready to take the order.',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                prefixIcon: const Icon(Icons.table_restaurant_rounded),
              ),
              items: _tables.map((table) => DropdownMenuItem(
                value: table['id'] as String,
                child: Text('${table['hall_name']} • ${table['name']} • ${table['capacity']} seats • ${table['status']}'),
              )).toList(),
              onChanged: _sending ? null : (value) => setState(() => _tableId = value),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final category in menu.categories.where((c) => c.active)) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(category.name, style: Theme.of(context).textTheme.titleMedium),
                  ),
                  for (final item in items.where((i) => i.categoryId == category.id))
                    Card(
                      child: ListTile(
                        title: Text(item.name),
                        subtitle: Text(_money(item.displayPrice)),
                        trailing: IconButton(
                          onPressed: _sending ? null : () => _add(item),
                          icon: const Icon(Icons.add_circle_outline_rounded),
                        ),
                      ),
                    ),
                ],
                for (final item in items.where((i) => i.categoryId.isEmpty))
                  Card(
                    child: ListTile(
                      title: Text(item.name),
                      subtitle: Text(_money(item.displayPrice)),
                      trailing: IconButton(
                        onPressed: _sending ? null : () => _add(item),
                        icon: const Icon(Icons.add_circle_outline_rounded),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_cart.isEmpty && _lastShareText != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () => _share(),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share last sent order'),
              )),
            ),
          if (_cart.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                boxShadow: const [BoxShadow(blurRadius: 12, color: Color(0x18000000))],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final line in _cart)
                    DeleteCollapse(visible: !_removingCartLines.contains(line.hashCode), child: SwipeActionTile(
                      key: ValueKey(line.hashCode),
                      onDismiss: () => setState(() => _cart.remove(line)),
                      background: const Padding(padding: EdgeInsets.all(18), child: Icon(Icons.delete_outline_rounded, color: Colors.red)),
                      child: Row(
                        children: [
                          Expanded(child: Text('${line.quantity} × ${line.item.name}')),
                          IconButton(
                            onPressed: _sending ? null : () {
                              if (line.quantity > 1) { setState(() => line.quantity--); } else { _removeCartLine(line); }
                            },
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          IconButton(
                            onPressed: _sending ? null : () => setState(() => line.quantity++),
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                          Text(_money(line.lineTotalMinor)),
                        ],
                      ),
                    )),
                  const Divider(),
                  Row(children: [
                    OutlinedButton.icon(
                      onPressed: _sending ? null : () => _share(_shareText()),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('Share'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: FilledButton.icon(
                      onPressed: _sending || _cart.isEmpty ? null : _send,
                      icon: _sending
                        ? const SizedBox(width: 18,height: 18,child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send_rounded),
                      label: Text(_sending ? 'Sending KOT...' : 'Send order to kitchen'),
                    )),
                  ]),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
