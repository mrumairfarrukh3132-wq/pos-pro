import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'billing_layout_settings.dart';
import 'package:share_plus/share_plus.dart';
import 'package:go_router/go_router.dart';
import '../../core/database/database_provider.dart';
import '../../core/database/pos_database.dart';
import '../menu/menu_repository.dart';
import '../orders/menu_catalog_grid.dart';
import 'billing_repository.dart';
import '../orders/order_entry_repository.dart';
import '../security/session_store.dart';
import 'billing_calculation.dart';
import '../printers/printer_auto_print_service.dart';
import '../../core/widgets/pos_navigation.dart';

class _PaymentDraft {
  _PaymentDraft(int amountMinor)
      : controller = TextEditingController(text: (amountMinor / 100).toStringAsFixed(2));
  final TextEditingController controller;
  String method = 'cash';
  void dispose() => controller.dispose();
}

class BillingScreen extends ConsumerStatefulWidget {
  const BillingScreen({super.key});
  @override ConsumerState<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends ConsumerState<BillingScreen> {
  MenuRepository? _menuRepo;
  BillingRepository? _billingRepo;
  MenuData? _menu;
  List<Map<String, Object?>> _tables = [];
  final List<CartLine> _cart = [];
  String _channel = 'dine_in';
  String _orderType = 'dine_in';
  String? _tableId;
  bool _loading = true;
  bool _saving = false;
  String? _lastShareText;
  String? _branchId;
  String? _activeShiftId;
  String? _userId;
  List<Map<String,Object?>> _customers=[];
  String? _customerId;
  final _money = NumberFormat('#,##0.00');
  final _discountController = TextEditingController(text: '0');
  final _taxController = TextEditingController(text: '0');
  final _serviceController = TextEditingController(text: '0');
  String _discountType = 'percent';
  BillingLayoutSettings _layout = const BillingLayoutSettings();

  int get _total => _cart.fold(0, (sum, line) => sum + line.lineTotalMinor);
  int _toMinor(String value) => ((double.tryParse(value) ?? 0) * 100).round();
  int _toBasisPoints(String value) => ((double.tryParse(value) ?? 0) * 100).round();
  BillingTotals get _totals => BillingTotals.calculate(subtotalMinor: _total, discountType: _discountType, discountValue: _discountType == 'percent' ? _toBasisPoints(_discountController.text) : _toMinor(_discountController.text), taxBasisPoints: _toBasisPoints(_taxController.text), serviceBasisPoints: _toBasisPoints(_serviceController.text));
  BillingTotals? get _validTotals {
    try { return _totals; } on ArgumentError { return null; }
  }
  bool get _adjustmentValid => _validTotals != null;
  BillingTotals get _displayTotals => _validTotals ?? BillingTotals(
    subtotalMinor: _total, discountMinor: 0, taxMinor: 0, serviceChargeMinor: 0,
  );
  String _format(int minor) => 'Rs ${_money.format(minor / 100)}';

  @override
  void initState() { super.initState(); _loadLayout(); }

  Future<void> _loadLayout() async {
    final value = await BillingLayoutSettings.load();
    if (mounted) setState(() => _layout = value);
  }

  Future<void> _openLayoutSettings() async {
    var tileScale = _layout.tileScale;
    var billPosition = _layout.billPosition;
    var billExtent = _layout.billExtent;
    final saved = await showDialog<BillingLayoutSettings>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Billing layout settings'),
        content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Menu box size'),
            Slider(value: tileScale, min: .75, max: 1.5, divisions: 15,
              label: '${(tileScale * 100).round()}%',
              onChanged: (v) => setDialog(() => tileScale = v)),
            const SizedBox(height: 8),
            const Text('Bill position'),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              for (final p in ['left','right','top','bottom'])
                ChoiceChip(label: Text(p[0].toUpperCase()+p.substring(1)),
                  selected: billPosition == p,
                  onSelected: (_) => setDialog(() => billPosition = p)),
            ]),
            const SizedBox(height: 12),
            Text('Bill size: ${billExtent.round()} px'),
            Slider(value: billExtent, min: 220, max: 520, divisions: 30,
              onChanged: (v) => setDialog(() => billExtent = v)),
            const Text('Box arrangement can be changed using the Arrange boxes option.'),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => setDialog(() { tileScale = 1; billPosition = 'right'; billExtent = 320; }), child: const Text('Reset')),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, BillingLayoutSettings(
            tileScale: tileScale, billPosition: billPosition, billExtent: billExtent,
            itemOrder: _layout.itemOrder,
          )), child: const Text('Save')),
        ],
      )),
    );
    if (saved != null) {
      await saved.save();
      if (mounted) setState(() => _layout = saved);
    }
  }

  Future<void> _arrangeMenuBoxes() async {
    final menu = _menu;
    if (menu == null) return;
    final entries = <({String id, String label})>[];
    for (final category in menu.categories.where((c) => c.active)) {
      if (menu.items.any((item) => item.available && item.categoryId == category.id)) {
        entries.add((id: 'category:${category.id}', label: '📁 ${category.name}'));
      }
    }
    for (final item in menu.items.where((i) => i.available)) {
      entries.add((id: 'item:${item.id}', label: item.name));
    }
    final existing = _layout.itemOrder;
    final ordered = [...existing.where((id) => entries.any((e) => e.id == id)),
      ...entries.map((e) => e.id).where((id) => !existing.contains(id))];
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Arrange menu boxes'),
        content: SizedBox(width: 420, height: 420, child: ReorderableListView.builder(
          itemCount: ordered.length,
          onReorder: (oldIndex, newIndex) {
            if (newIndex > oldIndex) newIndex--;
            final value = ordered.removeAt(oldIndex);
            ordered.insert(newIndex, value);
            (ctx as Element).markNeedsBuild();
          },
          itemBuilder: (context, index) {
            final entry = entries.firstWhere((e) => e.id == ordered[index]);
            return ListTile(key: ValueKey(entry.id), leading: const Icon(Icons.drag_handle), title: Text(entry.label));
          },
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, List<String>.from(ordered)), child: const Text('Save order')),
        ],
      ),
    );
    if (result != null) {
      final updated = BillingLayoutSettings(tileScale: _layout.tileScale,
        billPosition: _layout.billPosition, billExtent: _layout.billExtent, itemOrder: result);
      await updated.save();
      if (mounted) setState(() => _layout = updated);
    }
  }

  @override
  void dispose() { _discountController.dispose(); _taxController.dispose(); _serviceController.dispose(); super.dispose(); }

  Future<void> _load(PosDatabase database) async {
    _menuRepo ??= MenuRepository(database);
    _billingRepo ??= BillingRepository(database);
    final menu = await _menuRepo!.load();
    final tables = await _billingRepo!.availableTables(menu.branchId);
    final customers = await database.raw.query('customers', where:'branch_id = ?', whereArgs:[menu.branchId], orderBy:'name COLLATE NOCASE');
    final drawerRows = await database.raw.query('cash_drawers', where: 'branch_id = ? AND is_active = 1', whereArgs: [menu.branchId], limit: 1);
    final userId = await PosSessionStore.userId();
    String? activeShiftId;
    if (drawerRows.isNotEmpty && userId != null) {
      final shifts = await database.raw.query('shifts',
        where: "drawer_id = ? AND cashier_id = ? AND status = 'open'",
        whereArgs: [drawerRows.first['id'], userId], limit: 1);
      if (shifts.isNotEmpty) activeShiftId = shifts.first['id']! as String;
    }
    if (!mounted) return;
    setState(() { _menu = menu; _tables = tables; _branchId = menu.branchId; _activeShiftId = activeShiftId; _userId = userId; _customers = customers; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(), title: const Text('New order'), actions: [
        IconButton(tooltip: 'Arrange menu boxes', onPressed: _arrangeMenuBoxes, icon: const Icon(Icons.reorder_rounded)),
        IconButton(tooltip: 'Billing layout settings', onPressed: _openLayoutSettings, icon: const Icon(Icons.tune_rounded)),
      ]),
      body: ref.watch(posDatabaseProvider).when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Database error: $e')),
        data: (db) {
          if (_menu == null && _loading) { _load(db); }
          if (_loading) return const Center(child: CircularProgressIndicator());
          final categories = _menu!.categories.where((c) => c.active).toList();
          final items = _menu!.items.where((i) => i.available &&
            (_channel == 'dine_in' ? i.channelPrices.containsKey('dine_in') || i.variants.isNotEmpty
            : i.channelPrices.containsKey(_channel))).toList();
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Wrap(spacing: 8, children: [
                ChoiceChip(label: const Text('Dine-in'), selected: _orderType == 'dine_in',
                  onSelected: (_) => setState(() { _orderType = 'dine_in'; _channel = 'dine_in'; })),
                ChoiceChip(label: const Text('Takeaway'), selected: _orderType == 'takeaway',
                  onSelected: (_) => setState(() { _orderType = 'takeaway'; _channel = 'takeaway'; _tableId = null; })),
                ChoiceChip(label: const Text('Delivery'), selected: _orderType == 'delivery',
                  onSelected: (_) => setState(() { _orderType = 'delivery'; _channel = 'delivery'; _tableId = null; })),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DropdownButtonFormField<String>(
                value: _customerId,
                decoration: const InputDecoration(labelText: 'Customer (optional)'),
                items: [const DropdownMenuItem<String>(value: null, child: Text('Walk-in customer')), ..._customers.map((c)=>DropdownMenuItem<String>(value:c['id'] as String, child: Text('${c['name']} • ${c['loyalty_points']} pts')))],
                onChanged: (v)=>setState(()=>_customerId=v),
              ),
            ),
            if (_orderType == 'dine_in')
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: DropdownButtonFormField<String>(
                  value: _tableId,
                  decoration: const InputDecoration(labelText: 'Select table'),
                  items: _tables.map((t) => DropdownMenuItem(
                    value: t['id']! as String,
                    child: Text('${t['hall_name']} • ${t['name']} • ${t['capacity']} seats'),
                  )).toList(),
                  onChanged: (value) => setState(() => _tableId = value),
                ),
              ),
            const SizedBox(height: 6),
            Expanded(child: LayoutBuilder(builder: (context, constraints) {
              final catalog = items.isEmpty
                ? const Center(child: Text('No available menu items for this order type. Add items and prices in Menu Management.'))
                : MenuCatalogGrid(
                    categories: categories,
                    items: items,
                    priceFor: (item) => item.channelPrices[_channel] ?? item.displayPrice,
                    onItemTap: _addItem,
                    formatPrice: _format,
                  );
              final orderedCatalog = MenuCatalogGrid(
                categories: categories, items: items,
                priceFor: (item) => item.channelPrices[_channel] ?? item.displayPrice,
                onItemTap: _addItem, formatPrice: _format,
                tileScale: _layout.tileScale, itemOrder: _layout.itemOrder,
              );
              if (constraints.maxWidth >= 760) {
                final bill = SizedBox(width: _layout.billExtent, child: _cartPanel());
                return _layout.billPosition == 'left'
                  ? Row(children: [bill, const SizedBox(width: 10), Expanded(child: orderedCatalog)])
                  : _layout.billPosition == 'top'
                    ? Column(children: [SizedBox(height: _layout.billExtent.clamp(220, 340), child: _cartPanel()), Expanded(child: orderedCatalog)])
                    : _layout.billPosition == 'bottom'
                      ? Column(children: [Expanded(child: orderedCatalog), SizedBox(height: _layout.billExtent.clamp(220, 340), child: _cartPanel())])
                      : Row(children: [Expanded(child: orderedCatalog), const SizedBox(width: 10), bill]);
              }
              return _layout.billPosition == 'top'
                ? Column(children: [SizedBox(height: 220, child: _cartPanel()), Expanded(child: orderedCatalog)])
                : Column(children: [Expanded(child: orderedCatalog), SizedBox(height: 220, child: _cartPanel())]);
            })),
          ]);
        },
      ),
    );
  }

  Widget _itemTile(MenuItem item) {
    final price = item.channelPrices[_channel] ?? item.displayPrice;
    return Card(
      child: ListTile(
        title: Text(item.name),
        subtitle: Text(_format(price) +
            (item.variants.isNotEmpty ? ' • ${item.variants.length} sizes' : '') +
            (item.addons.isNotEmpty ? ' • ${item.addons.length} add-ons' : '')),
        trailing: IconButton(
          icon: const Icon(Icons.add_circle, color: Color(0xFF6C63FF)),
          onPressed: () => _addItem(item),
        ),
        onTap: () => _addItem(item),
      ),
    );
  }

  Future<void> _addItem(MenuItem item) async {
    final defaultPrice = item.channelPrices[_channel] ?? item.displayPrice;
    if (item.variants.isEmpty && item.addons.isEmpty) {
      if (defaultPrice <= 0) { _message('${item.name}: price missing hai.'); return; }
      final index = _cart.indexWhere((line) => line.item.id == item.id && line.variant == null && line.selectedAddons.isEmpty);
      setState(() {
        if (index >= 0) { _cart[index].quantity++; }
        else { _cart.add(CartLine(item: item, unitPriceMinor: defaultPrice)); }
      });
      return;
    }
    String? selectedVariantId = item.variants.isEmpty ? null : item.variants.first.id;
    final selectedAddonIds = <String>{};
    final selection = await showDialog<({String? variantId, List<String> addonIds})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final variantMatches = item.variants.where((v) => v.id == selectedVariantId).toList();
          final variant = variantMatches.isEmpty ? null : variantMatches.first;
          final basePrice = variant?.priceMinor ?? defaultPrice;
          final addonTotal = item.addons
              .where((a) => selectedAddonIds.contains(a.name))
              .fold<int>(0, (sum, a) => sum + a.priceDeltaMinor);
          return AlertDialog(
            title: Text(item.name),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.variants.isNotEmpty) ...[
                      Text('Choose size', style: Theme.of(context).textTheme.titleSmall),
                      ...item.variants.map((v) => RadioListTile<String>(
                        contentPadding: EdgeInsets.zero,
                        value: v.id,
                        groupValue: selectedVariantId,
                        title: Text(v.name),
                        subtitle: Text(_format(v.priceMinor)),
                        onChanged: (value) => setDialogState(() => selectedVariantId = value),
                      )),
                    ],
                    if (item.addons.isNotEmpty) ...[
                      const Divider(),
                      Text('Add-ons', style: Theme.of(context).textTheme.titleSmall),
                      ...item.addons.map((addon) => CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: selectedAddonIds.contains(addon.name),
                        title: Text(addon.name),
                        subtitle: Text('+ ${_format(addon.priceDeltaMinor)}'),
                        onChanged: (checked) => setDialogState(() {
                          if (checked == true) {
                            selectedAddonIds.add(addon.name);
                          } else {
                            selectedAddonIds.remove(addon.name);
                          }
                        }),
                      )),
                    ],
                    const Divider(),
                    Text('Unit price: ${_format(basePrice + addonTotal)}',
                      style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel')),
              FilledButton(onPressed: basePrice + addonTotal <= 0 ? null : () =>
                Navigator.pop(dialogContext, (
                  variantId: selectedVariantId,
                  addonIds: selectedAddonIds.toList(),
                )),
                child: const Text('Add to cart')),
            ],
          );
        },
      ),
    );
    if (selection == null || !mounted) return;
    final variantMatches = item.variants.where((v) => v.id == selection.variantId).toList();
    final variant = variantMatches.isEmpty ? null : variantMatches.first;
    final unitPrice = variant?.priceMinor ?? defaultPrice;
    final addons = item.addons.where((a) => selection.addonIds.contains(a.name)).toList();
    final existingIndex = _cart.indexWhere((line) =>
      line.item.id == item.id &&
      line.variant?.id == variant?.id &&
      line.selectedAddons.map((a) => a.name).toSet().containsAll(addons.map((a) => a.name)) &&
      addons.map((a) => a.name).toSet().containsAll(line.selectedAddons.map((a) => a.name)));
    setState(() {
      if (existingIndex >= 0) {
        _cart[existingIndex].quantity++;
      } else {
        _cart.add(CartLine(
          item: item,
          unitPriceMinor: unitPrice,
          variant: variant,
          selectedAddons: addons,
        ));
      }
    });
  }

  String _orderShareText({int? orderNo}) {
    final table = _tables.where((t) => t['id'] == _tableId).toList();
    final tableLabel = table.isEmpty ? 'No table' : '${table.first['hall_name']} • ${table.first['name']}';
    final lines = _cart.map((line) =>
      '${line.quantity} × ${line.item.name}${line.variant == null ? '' : ' • ${line.variant!.name}'} = ${_format(line.lineTotalMinor)}').join('\n');
    return [
      'POS PRO — ORDER',
      if (orderNo != null) 'Order #$orderNo',
      'Type: ${_orderType.replaceAll('_', ' ')}',
      if (_orderType == 'dine_in') 'Table: $tableLabel',
      if (_customerId != null) 'Customer: ${_customers.firstWhere((c) => c['id'] == _customerId, orElse: () => {'name': 'Customer'})['name']}',
      '',
      lines,
      '',
      'Total: ${_format(_total)}',
      'Status: Sent to kitchen / payment pending',
    ].join('\n');
  }

  Future<void> _shareOrder([String? text]) async {
    final message = text ?? _lastShareText ?? _orderShareText();
    if (message.trim().isEmpty) return;
    await Share.share(message, subject: 'POS PRO order');
  }

  Future<void> _sendToKitchen() async {
    if (_cart.isEmpty || _branchId == null || _userId == null) return;
    if (_orderType == 'dine_in' && _tableId == null) {
      _message('Dine-in ke liye pehle table select karein.');
      return;
    }
    final shareDraft = _orderShareText();
    setState(() => _saving = true);
    try {
      final db = await ref.read(posDatabaseProvider.future);
      final orderNo = await OrderEntryRepository(db).sendToKitchen(
        branchId: _branchId!,
        userId: _userId!,
        tableId: _tableId,
        cart: _cart,
        orderType: _orderType,
        customerId: _customerId,
        source: 'pos',
      );
      if (!mounted) return;
      final shareText = shareDraft.replaceFirst('POS PRO — ORDER', 'POS PRO — ORDER #$orderNo');
      setState(() {
        _saving = false;
        _cart.clear();
        _tableId = null;
        _lastShareText = shareText;
      });
      _message('Order #$orderNo kitchen ko send ho gaya. Payment Pending Orders mein cashier receive karega.');
      final tables = await _billingRepo!.availableTables(_branchId!);
      if (mounted) setState(() => _tables = tables);
    } catch (error) {
      if (mounted) setState(() => _saving = false);
      _message('Order kitchen ko send nahi hua: $error');
    }
  }

  Widget _cartPanel() => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(child: Text('Order cart (${_cart.fold<int>(0, (s, l) => s + l.quantity)} items)',
          style: Theme.of(context).textTheme.titleMedium)),
        Text(_format(_total), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
      ]),
      if (_cart.isNotEmpty)
        SizedBox(height: 100, child: ListView.builder(
          itemCount: _cart.length,
          itemBuilder: (context, index) {
            final line = _cart[index];
            return Row(children: [
              Expanded(child: Text('${line.item.name}${line.variant == null ? '' : ' • ${line.variant!.name}'}',
                maxLines: 1, overflow: TextOverflow.ellipsis)),
              IconButton(onPressed: _saving ? null : () => setState(() {
                if (line.quantity > 1) { line.quantity--; } else { _cart.removeAt(index); }
              }), icon: const Icon(Icons.remove_circle_outline)),
              Text('${line.quantity}'),
              IconButton(onPressed: _saving ? null : () => setState(() => line.quantity++),
                icon: const Icon(Icons.add_circle_outline)),
            ]);
          },
        )),
      if (_cart.isNotEmpty)
        Row(children: [
          OutlinedButton.icon(
            onPressed: _saving ? null : () => _shareOrder(_orderShareText()),
            icon: const Icon(Icons.share_outlined),
            label: const Text('Share'),
          ),
          const SizedBox(width: 8),
          Expanded(child: FilledButton.icon(
            onPressed: _saving ? null : _sendToKitchen,
            icon: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.soup_kitchen_outlined),
            label: Text(_saving ? 'Sending KOT...' : 'Send KOT to kitchen'),
          )),
        ]),
      if (_cart.isEmpty && _lastShareText != null)
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: () => _shareOrder(),
          icon: const Icon(Icons.share_outlined),
          label: const Text('Share last sent order'),
        )),
    ]),
  );

  Future<void> _checkout() async {
    if (_orderType == 'dine_in' && _tableId == null) {
      _message('Dine-in ke liye pehle free table select karein.'); return;
    }
    final totals = _validTotals;
    if (totals == null) { _message('Discount, tax ya service charge ki value check karein.'); return; }
    final drafts = <_PaymentDraft>[_PaymentDraft(totals.totalMinor)];
    final result = await showDialog<List<({int amount, String method})>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Split payment'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Bill total: ${_format(totals.totalMinor)}'),
            const SizedBox(height: 8),
            ...drafts.asMap().entries.map((entry) {
              final index = entry.key;
              final draft = entry.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(children: [
                  Row(children: [
                    Expanded(child: Text('Payment ${index + 1}')),
                    if (drafts.length > 1)
                      IconButton(
                        onPressed: () => setDialog(() {
                          drafts.removeAt(index).dispose();
                        }),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                  ]),
                  TextField(
                    controller: draft.controller,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Amount (Rs)'),
                  ),
                  DropdownButtonFormField<String>(
                    value: draft.method,
                    decoration: const InputDecoration(labelText: 'Payment method'),
                    items: const [
                      DropdownMenuItem(value: 'cash', child: Text('Cash')),
                      DropdownMenuItem(value: 'card', child: Text('Card')),
                      DropdownMenuItem(value: 'bank', child: Text('Bank transfer')),
                      DropdownMenuItem(value: 'jazzcash', child: Text('JazzCash')),
                      DropdownMenuItem(value: 'easypaisa', child: Text('Easypaisa')),
                    ],
                    onChanged: (value) => setDialog(() => draft.method = value ?? 'cash'),
                  ),
                ]),
              );
            }),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setDialog(() => drafts.add(_PaymentDraft(0))),
                icon: const Icon(Icons.add),
                label: const Text('Add another payment method'),
              ),
            ),
            Text('Total received: Rs ${drafts.fold<double>(0, (sum, d) => sum + (double.tryParse(d.controller.text) ?? 0)).toStringAsFixed(2)}'),
            const Text('Combined payments cannot exceed the bill total. Use 0 for an unpaid bill.'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            final parsed = <({int amount, String method})>[];
            var invalid = false;
            for (final draft in drafts) {
              final amount = double.tryParse(draft.controller.text.trim());
              if (amount == null || amount < 0) {
                invalid = true;
                break;
              }
              parsed.add((amount: (amount * 100).round(), method: draft.method));
            }
            if (invalid || parsed.fold<int>(0, (sum, p) => sum + p.amount) > totals.totalMinor) return;
            Navigator.pop(ctx, parsed);
          }, child: const Text('Confirm sale')),
        ],
      )),
    );
    for (final draft in drafts) {
      draft.dispose();
    }
    if (result == null) return;
    setState(() => _saving = true);
    try {
      final saved = await _billingRepo!.checkout(
        branchId: _branchId!, cart: _cart, orderType: _orderType,
        tableId: _tableId,
        payments: result.map((p) => (method: p.method, amountMinor: p.amount)).toList(),
        discountMinor: totals.discountMinor,
        taxMinor: totals.taxMinor,
        serviceChargeMinor: totals.serviceChargeMinor,
        shiftId: _activeShiftId,
        cashierUserId: _userId,
        customerId: _customerId,
      );
      if (!mounted) return;
      setState(() { _saving = false; _cart.clear(); _tableId = null; });
      _message('Bill #${saved.billNo} saved • ${saved.status.toUpperCase()} • ${_format(saved.totalMinor)}');
      final db = await ref.read(posDatabaseProvider.future);
      try {
        final printWarnings = await PrinterAutoPrintService(db).printAfterCheckout(saved.billId);
        if (printWarnings.isNotEmpty && mounted) {
          _message('Sale saved, but printing needs attention: ${printWarnings.join(' • ')}');
        }
      } catch (printError) {
        if (mounted) _message('Sale saved successfully. Automatic printing failed: $printError');
      }
      final tables = await _billingRepo!.availableTables(_branchId!);
      if (mounted) setState(() => _tables = tables);
      await _load(db);
    } catch (error) {
      if (mounted) setState(() => _saving = false);
      _message('Sale save nahi hui: $error');
    }
  }

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
