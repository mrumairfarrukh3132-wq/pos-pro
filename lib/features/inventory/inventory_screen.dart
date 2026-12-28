import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import '../../core/domain/money.dart';
import '../settings/restaurant_profile_provider.dart';
import 'inventory_repository.dart';
import '../../core/widgets/pos_navigation.dart';

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});
  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> with SingleTickerProviderStateMixin {
  late final TabController tabs;
  InventoryRepository? repo;
  String? branch;
  Map<String, Object?> data = {};
  bool loading = true;
  String? error;
  @override
  void initState() { super.initState(); tabs = TabController(length: 5, vsync: this); load(); }
  @override
  void dispose() { tabs.dispose(); super.dispose(); }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final db = await ref.read(posDatabaseProvider.future);
      final profile = await ref.read(restaurantProfileProvider.future);
      final r = InventoryRepository(db);
      final d = await r.load(profile.branchId);
      if (!mounted) return;
      setState(() { repo = r; branch = profile.branchId; data = d; loading = false; });
    } catch (e) { if (mounted) setState(() { error = e.toString(); loading = false; }); }
  }

  List<Map<String, Object?>> rows(String key) => (data[key] as List? ?? []).cast<Map<String, Object?>>();
  String money(Object? v) => 'Rs ' + (((v as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2);
  String qty(Object? v) => (((v as num?)?.toInt() ?? 0) / 1000).toStringAsFixed(3);
  int minor(String s) => Money.parseMinorUnits(s);
  int milli(String s) {
    final value = Money.parseScaled(s, decimalPlaces: 3);
    if (value <= 0 || value > 1000000000) {
      throw const FormatException('Quantity supported range se bahar hai.');
    }
    return value;
  }
  Future<void> run(Future<void> Function() action) async {
    try { await action(); await load(); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved successfully'))); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),body: Center(child: CircularProgressIndicator()));
    if (error != null) return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),appBar: AppBar(leading: const PosMenuButton(),title: const Text('Inventory')),
      body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Text(error!), FilledButton(onPressed: load, child: const Text('Retry'))])));
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),appBar: AppBar(leading: const PosMenuButton(),title: const Text('Inventory & Expenses'), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh))],
      bottom: TabBar(controller: tabs, isScrollable: true, tabs: const [Tab(text: 'Stock'), Tab(text: 'Recipes'), Tab(text: 'Purchases'), Tab(text: 'Suppliers'), Tab(text: 'Expenses')])),
      body: TabBarView(controller: tabs, children: [stockTab(), recipesTab(), purchasesTab(), suppliersTab(), expensesTab()]));
  }

  Widget stockTab() {
    final ingredients = rows('ingredients');
    final low = ingredients.where((e) => (e['current_stock_milli'] as int? ?? 0) <= (e['reorder_level_milli'] as int? ?? 0)).length;
    return ListView(padding: const EdgeInsets.all(14), children: [
      Card(child: ListTile(title: const Text('Ingredients / Low stock'), trailing: Text(ingredients.length.toString() + ' / ' + low.toString(), style: const TextStyle(fontWeight: FontWeight.bold)))),
      FilledButton.icon(onPressed: addIngredient, icon: const Icon(Icons.add), label: const Text('Add ingredient')),
      if (ingredients.isEmpty) const Text('No ingredients yet.'),
      for (final e in ingredients) Card(child: ListTile(
        title: Text(e['name'] as String? ?? ''), subtitle: Text('Reorder level: ' + qty(e['reorder_level_milli']) + ' ' + (e['unit'] as String? ?? '')),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(qty(e['current_stock_milli']) + ' ' + (e['unit'] as String? ?? ''), style: const TextStyle(fontWeight: FontWeight.bold)),
          TextButton(onPressed: () => adjustStock(e), child: const Text('Adjust / wastage')),
        ]))),
      const SizedBox(height: 12), Text('Recent stock movements', style: Theme.of(context).textTheme.titleMedium),
      for (final m in rows('movements').take(20)) ListTile(dense: true, title: Text(m['ingredient_name'] as String? ?? ''),
        subtitle: Text((m['movement_type'] ?? '').toString() + ' • ' + (m['created_at'] ?? '').toString()),
        trailing: Text(qty(m['quantity_milli']))),
    ]);
  }

  Widget recipesTab() => ListView(padding: const EdgeInsets.all(14), children: [
    FilledButton.icon(onPressed: addRecipe, icon: const Icon(Icons.add), label: const Text('Create / update recipe')),
    if (rows('recipes').isEmpty) const Text('No recipes saved.'),
    for (final r in rows('recipes')) Card(child: ListTile(title: Text(r['menu_item_name'] as String? ?? ''),
      subtitle: Text('Version ' + r['version'].toString() + ' • ' + r['ingredient_count'].toString() + ' ingredients'),
      trailing: Text(money(r['estimated_cost_minor'])))),
    const Text('Recipe cost estimate uses latest recorded purchase cost.'),
  ]);

  Widget purchasesTab() => ListView(padding: const EdgeInsets.all(14), children: [
    FilledButton.icon(onPressed: receivePurchase, icon: const Icon(Icons.add_shopping_cart), label: const Text('Receive purchase')),
    if (rows('purchases').isEmpty) const Text('No purchases recorded.'),
    for (final p in rows('purchases')) Card(child: ListTile(title: Text(p['supplier_name'] as String? ?? ''),
      subtitle: Text(p['line_count'].toString() + ' lines • ' + (p['created_at'] ?? '').toString()),
      trailing: Text(money(p['total_minor'])))),
  ]);

  Widget suppliersTab() => ListView(padding: const EdgeInsets.all(14), children: [
    FilledButton.icon(onPressed: () => supplierDialog(), icon: const Icon(Icons.add), label: const Text('Add supplier')),
    if (rows('suppliers').isEmpty) const Text('No suppliers yet.'),
    for (final s in rows('suppliers')) Card(child: ListTile(title: Text(s['name'] as String? ?? ''),
      subtitle: Text(s['phone'] as String? ?? 'No phone'), trailing: IconButton(icon: const Icon(Icons.edit), onPressed: () => supplierDialog(s)))),
  ]);

  Widget expensesTab() {
    final expenses = rows('expenses');
    final total = expenses.fold<int>(0, (sum, e) => sum + (e['amount_minor'] as int? ?? 0));
    return ListView(padding: const EdgeInsets.all(14), children: [
      Card(child: ListTile(title: const Text('Recent 100 expenses total'), trailing: Text(money(total)))),
      Wrap(spacing: 8, children: [
        FilledButton.icon(onPressed: addExpense, icon: const Icon(Icons.add), label: const Text('Record expense')),
        OutlinedButton.icon(onPressed: addCategory, icon: const Icon(Icons.category), label: const Text('Add category')),
      ]),
      if (expenses.isEmpty) const Text('No expenses recorded.'),
      for (final e in expenses) Card(child: ListTile(title: Text(e['description'] as String? ?? ''),
        subtitle: Text((e['category_name'] ?? '') .toString() + ' • ' + (e['payment_method'] ?? '').toString() + ' • ' + (e['created_at'] ?? '').toString()),
        trailing: Text(money(e['amount_minor'])))),
    ]);
  }

  Future<String?> textDialog(String title, List<(String, TextEditingController)> fields) async {
    final result = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text(title),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final f in fields) TextField(controller: f.$2, decoration: InputDecoration(labelText: f.$1),
          keyboardType: f.$1.contains('Rs') || f.$1.contains('level') || f.$1.contains('Quantity') ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))]));
    return result == true ? 'ok' : null;
  }

  Future<void> addIngredient() async {
    final n = TextEditingController(); final u = TextEditingController(text: 'kg'); final r = TextEditingController(text: '0');
    if (await textDialog('Add ingredient', [('Name', n), ('Unit (kg/g/litre/pcs)', u), ('Reorder level', r)]) != null) {
      await run(() {
        final reorderLevel = Money.parseScaled(r.text, decimalPlaces: 3);
        if (reorderLevel > 1000000000000) {
          throw const FormatException('Reorder level supported range se bahar hai.');
        }
        return repo!.saveIngredient(
          branchId: branch!, name: n.text, unit: u.text,
          reorderLevelMilli: reorderLevel,
        );
      });
    }
    n.dispose(); u.dispose(); r.dispose();
  }

  Future<void> adjustStock(Map<String, Object?> item) async {
    final q = TextEditingController(); final reason = TextEditingController(); String type = 'add';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: Text('Adjust ' + (item['name'] as String)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Current: ' + qty(item['current_stock_milli']) + ' ' + (item['unit'] as String)),
        DropdownButtonFormField<String>(value: type, items: const [DropdownMenuItem(value: 'add', child: Text('Add stock')), DropdownMenuItem(value: 'remove', child: Text('Remove stock')), DropdownMenuItem(value: 'wastage', child: Text('Wastage / spoilage'))],
          onChanged: (v) => setD(() => type = v ?? 'add')),
        TextField(controller: q, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Quantity to add / remove')),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
    )));
    if (ok == true) await run(() async {
      var n = milli(q.text); if (type == 'remove' || type == 'wastage') n = -n;
      await repo!.adjustStock(ingredientId: item['id'] as String, quantityMilli: n, movementType: type == 'wastage' ? 'wastage' : 'adjustment', reason: reason.text);
    });
    q.dispose(); reason.dispose();
  }

  Future<void> supplierDialog([Map<String, Object?>? s]) async {
    final n = TextEditingController(text: s?['name'] as String? ?? ''); final p = TextEditingController(text: s?['phone'] as String? ?? '');
    final notes = TextEditingController(text: s?['notes'] as String? ?? '');
    if (await textDialog(s == null ? 'Add supplier' : 'Edit supplier', [('Supplier name', n), ('Phone', p), ('Notes', notes)]) != null) {
      await run(() => repo!.saveSupplier(id: s?['id'] as String?, branchId: branch!, name: n.text, phone: p.text, notes: notes.text));
    }
    n.dispose(); p.dispose(); notes.dispose();
  }

  Future<void> addCategory() async {
    final n = TextEditingController();
    if (await textDialog('Expense category', [('Category name', n)]) != null) await run(() => repo!.addExpenseCategory(branch!, n.text));
    n.dispose();
  }

  Future<void> addExpense() async {
    final amount = TextEditingController(); final desc = TextEditingController();
    String method = 'cash'; String? category = rows('categories').isEmpty ? null : rows('categories').first['id'] as String;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Record expense'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount Rs')),
        DropdownButtonFormField<String>(value: category, decoration: const InputDecoration(labelText: 'Category'),
          items: rows('categories').map((c) => DropdownMenuItem(value: c['id'] as String, child: Text(c['name'] as String))).toList(),
          onChanged: (v) => setD(() => category = v)),
        DropdownButtonFormField<String>(value: method, items: const ['cash', 'card', 'bank', 'other'].map((v) => DropdownMenuItem(value: v, child: Text(v.toUpperCase()))).toList(),
          onChanged: (v) => setD(() => method = v ?? 'cash')),
        TextField(controller: desc, decoration: const InputDecoration(labelText: 'Description / reason')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
    )));
    if (ok == true) await run(() => repo!.addExpense(branchId: branch!, amountMinor: minor(amount.text), paymentMethod: method, description: desc.text, categoryId: category));
    amount.dispose(); desc.dispose();
  }

  Future<void> addRecipe() async {
    final menu = (data['menuItems'] as List? ?? []).cast<Map<String, Object?>>();
    final ingredients = rows('ingredients');
    if (menu.isEmpty || ingredients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add menu items and ingredients first.')));
      return;
    }
    String menuId = menu.first['id'] as String;
    final lines = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Create recipe'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(value: menuId, decoration: const InputDecoration(labelText: 'Menu item'),
          items: menu.map((m) => DropdownMenuItem(value: m['id'] as String, child: Text(m['name'] as String))).toList(),
          onChanged: (v) => setD(() => menuId = v ?? menuId)),
        const SizedBox(height: 12),
        TextField(controller: lines, minLines: 3, maxLines: 6,
          decoration: const InputDecoration(labelText: 'Ingredients (one per line)', hintText: 'Chicken=0.250\nSalt=0.005\nOil=0.020',
            helperText: 'Format: exact ingredient name=quantity per menu item')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save recipe'))],
    )));
    if (ok == true) await run(() async {
      final parsed = <({String ingredientId, int quantityMilli})>[];
      for (final line in lines.text.split('\n')) {
        if (line.trim().isEmpty) continue;
        final parts = line.split('=');
        if (parts.length != 2) throw const FormatException('Use Ingredient=Quantity on each line.');
        final name = parts[0].trim().toLowerCase();
        final match = ingredients.where((i) => (i['name'] as String).trim().toLowerCase() == name);
        if (match.isEmpty) throw FormatException('Ingredient not found: ' + parts[0].trim());
        parsed.add((ingredientId: match.first['id'] as String, quantityMilli: milli(parts[1])));
      }
      await repo!.saveRecipe(menuItemId: menuId, lines: parsed);
    });
    lines.dispose();
  }

  Future<void> receivePurchase() async {
    final ingredients = rows('ingredients');
    if (ingredients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add ingredients first.')));
      return;
    }
    String? supplier = rows('suppliers').isEmpty ? null : rows('suppliers').first['id'] as String;
    final lines = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Receive purchase'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String>(value: supplier, decoration: const InputDecoration(labelText: 'Supplier'),
          items: [const DropdownMenuItem<String>(value: null, child: Text('Walk-in supplier')),
            ...rows('suppliers').map((s) => DropdownMenuItem(value: s['id'] as String, child: Text(s['name'] as String)))],
          onChanged: (v) => setD(() => supplier = v)),
        const SizedBox(height: 12),
        TextField(controller: lines, minLines: 3, maxLines: 6,
          decoration: const InputDecoration(labelText: 'Purchase lines', hintText: 'Chicken=2=850\nRice=5=280',
            helperText: 'Format: exact ingredient name=quantity=unit cost Rs')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Receive stock'))],
    )));
    if (ok == true) await run(() async {
      final parsed = <({String ingredientId, int quantityMilli, int unitCostMinor})>[];
      for (final line in lines.text.split('\n')) {
        if (line.trim().isEmpty) continue;
        final parts = line.split('=');
        if (parts.length != 3) throw const FormatException('Use Ingredient=Quantity=UnitCost on each line.');
        final name = parts[0].trim().toLowerCase();
        final match = ingredients.where((i) => (i['name'] as String).trim().toLowerCase() == name);
        if (match.isEmpty) throw FormatException('Ingredient not found: ' + parts[0].trim());
        parsed.add((ingredientId: match.first['id'] as String, quantityMilli: milli(parts[1]), unitCostMinor: minor(parts[2])));
      }
      await repo!.receivePurchase(branchId: branch!, supplierId: supplier, lines: parsed);
    });
    lines.dispose();
  }

}