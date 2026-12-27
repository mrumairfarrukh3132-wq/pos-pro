import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import 'menu_repository.dart';
import '../../core/widgets/pos_navigation.dart';

class MenuScreen extends ConsumerStatefulWidget {
  const MenuScreen({super.key});
  @override
  ConsumerState<MenuScreen> createState() => _MenuScreenState();
}

class _MenuScreenState extends ConsumerState<MenuScreen> {
  Future<MenuData>? _dataFuture;
  MenuRepository? _repository;
  String _filter = 'all';

  void _reload() {
    if (_repository != null) setState(() => _dataFuture = _repository!.load());
  }

  @override
  Widget build(BuildContext context) {
    final dbAsync = ref.watch(posDatabaseProvider);
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Menu management')),
      body: dbAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Database error: $e')),
        data: (database) {
          _repository ??= MenuRepository(database);
          _dataFuture ??= _repository!.load();
          return FutureBuilder<MenuData>(
            future: _dataFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) return Center(child: Text('Could not load menu: ${snapshot.error}'));
              final data = snapshot.data!;
              final categories = data.categories.where((c) => c.active).toList();
              final visibleItems = data.items.where((item) =>
                _filter == 'all' || item.categoryId == _filter).toList();
              return Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(children: [
                    Expanded(child: Text('${categories.length} categories • ${data.items.length} items')),
                    TextButton.icon(onPressed: () => _categoryDialog(data),
                      icon: const Icon(Icons.add), label: const Text('Category')),
                    IconButton(tooltip: 'Add menu item', onPressed: () => _itemDialog(data),
                      icon: const Icon(Icons.add_circle, color: Color(0xFF6C63FF), size: 30)),
                  ]),
                ),
                SizedBox(height: 54, child: ListView(
                  scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(label: const Text('All'), selected: _filter == 'all',
                        onSelected: (_) => setState(() => _filter = 'all'))),
                    ...categories.map((c) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(label: Text(c.name), selected: _filter == c.id,
                        onSelected: (_) => setState(() => _filter = c.id))),
                    ),
                  ],
                )),
                const Divider(height: 1),
                Expanded(child: visibleItems.isEmpty
                  ? const Center(child: Text('No menu items yet. Tap + to add your first item.'))
                  : ListView.separated(
                    padding: const EdgeInsets.all(12), itemCount: visibleItems.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final item = visibleItems[index];
                      final matches = data.categories.where((c) => c.id == item.categoryId);
                      final category = matches.isEmpty ? 'Uncategorised' : matches.first.name;
                      final detail = <String>[
                        category, item.available ? 'Available' : 'Unavailable',
                        if (item.variants.isNotEmpty) '${item.variants.length} variants',
                        if (item.addons.isNotEmpty) '${item.addons.length} add-ons',
                      ].join(' • ');
                      return Card(child: ListTile(
                        leading: CircleAvatar(child: Icon(item.available ? Icons.restaurant : Icons.visibility_off)),
                        title: Text(item.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(detail),
                        trailing: Text('Rs ${(item.displayPrice / 100).toStringAsFixed(2)}',
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                        onTap: () => _itemDialog(data, item: item),
                      ));
                    },
                  )),
              ]);
            },
          );
        },
      ),
    );
  }

  Future<void> _categoryDialog(MenuData data) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('Add category'),
      content: TextField(controller: controller, autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Category name', hintText: 'e.g. BBQ, Drinks')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Save')),
      ],
    ));
    controller.dispose();
    if (name != null && name.trim().isNotEmpty) {
      try { await _repository!.addCategory(data.branchId, name); _reload(); }
      catch (e) { if (mounted) _message(e.toString()); }
    }
  }

  Future<void> _itemDialog(MenuData data, {MenuItem? item}) async {
    final name = TextEditingController(text: item?.name ?? '');
    final description = TextEditingController(text: item?.description ?? '');
    final channelControllers = {
      for (final channel in MenuRepository.channels)
        channel: TextEditingController(text: item?.channelPrices[channel] == null
          ? '' : (item!.channelPrices[channel]! / 100).toStringAsFixed(2)),
    };
    final variantsController = TextEditingController(text: item == null ? '' :
      item.variants.map((v) => '${v.name}=${(v.priceMinor / 100).toStringAsFixed(2)}').join('\n'));
    final addonsController = TextEditingController(text: item == null ? '' :
      item.addons.map((a) => '${a.name}=${(a.priceDeltaMinor / 100).toStringAsFixed(2)}').join('\n'));
    var categoryId = item?.categoryId ?? (data.categories.where((c) => c.active).isEmpty
      ? '' : data.categories.firstWhere((c) => c.active).id);
    var kitchenDepartmentId = item?.kitchenDepartmentId ??
      (data.departments.isEmpty ? null : data.departments.first.id);
    var available = item?.available ?? true;
    final prepTime = TextEditingController(text: (item?.prepTimeMinutes ?? 15).toString());
    final result = await showDialog<bool>(context: context, builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(item == null ? 'Add menu item' : 'Edit menu item'),
        content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Item name')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: categoryId.isEmpty ? null : categoryId,
              decoration: const InputDecoration(labelText: 'Category'),
              items: data.categories.where((c) => c.active).map((c) =>
                DropdownMenuItem(value: c.id, child: Text(c.name))).toList(),
              onChanged: (v) => setDialogState(() => categoryId = v ?? ''),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: kitchenDepartmentId,
              decoration: const InputDecoration(labelText: 'Kitchen department / KOT station'),
              items: data.departments.map((d) =>
                DropdownMenuItem(value: d.id, child: Text(d.name))).toList(),
              onChanged: (value) => setDialogState(() => kitchenDepartmentId = value),
            ),
            if (data.departments.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Align(alignment: Alignment.centerLeft,
                  child: Text('No kitchen departments yet. Add them from Dashboard → Kitchen departments.',
                    style: TextStyle(fontSize: 12))),
              ),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerLeft, child: Text('Sales channel prices',
              style: Theme.of(context).textTheme.titleSmall)),
            const SizedBox(height: 6),
            for (final entry in channelControllers.entries)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: TextField(
                controller: entry.value,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '${entry.key == 'dine_in' ? 'Dine-in' : entry.key == 'takeaway' ? 'Takeaway' : 'Delivery'} price (Rs)',
                  prefixText: 'Rs ',
                ),
              )),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerLeft, child: Text('Variants',
              style: Theme.of(context).textTheme.titleSmall)),
            TextField(controller: variantsController, minLines: 2, maxLines: 4,
              decoration: const InputDecoration(hintText: 'Small=250\nLarge=450',
                helperText: 'One per line: Variant name=price (Rs)')),
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: Text('Add-ons / modifiers',
              style: Theme.of(context).textTheme.titleSmall)),
            TextField(controller: addonsController, minLines: 2, maxLines: 4,
              decoration: const InputDecoration(hintText: 'Extra cheese=100\nExtra sauce=50',
                helperText: 'One per line: Add-on name=extra price (Rs)')),
            const SizedBox(height: 10),
            TextField(controller: prepTime, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Preparation time (minutes)', helperText: 'Kitchen KOT par required time show hoga.')),
            const SizedBox(height: 8),
            TextField(controller: description, maxLines: 2,
              decoration: const InputDecoration(labelText: 'Description (optional)')),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Available for sale'),
              value: available, onChanged: (v) => setDialogState(() => available = v)),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save')),
        ],
      ),
    ));
    if (result == true) {
      try {
        final prices = <String, int>{};
        for (final entry in channelControllers.entries) {
          if (entry.value.text.trim().isNotEmpty) prices[entry.key] = _toMinor(entry.value.text);
        }
        final variants = _parseLines(variantsController.text);
        final addons = _parseLines(addonsController.text);
        await _repository!.saveItem(id: item?.id, branchId: data.branchId, name: name.text,
          categoryId: categoryId, kitchenDepartmentId: kitchenDepartmentId,
          channelPrices: prices, description: description.text,
          available: available, prepTimeMinutes: int.parse(prepTime.text.trim()),
          variants: variants.map((v) => (name: v.$1, priceMinor: v.$2)).toList(),
          addons: addons.map((v) => (name: v.$1, priceDeltaMinor: v.$2)).toList());
        _reload();
      } catch (e) { if (mounted) _message('Please check item details. $e'); }
    }
    name.dispose(); description.dispose();
    for (final controller in channelControllers.values) { controller.dispose(); }
    variantsController.dispose(); addonsController.dispose(); prepTime.dispose();
  }

  int _toMinor(String value) {
    final parsed = double.parse(value.trim());
    if (parsed < 0) throw const FormatException('Price cannot be negative.');
    return (parsed * 100).round();
  }

  List<(String, int)> _parseLines(String value) {
    final result = <(String, int)>[];
    for (final line in value.split('\n')) {
      if (line.trim().isEmpty) continue;
      final separator = line.lastIndexOf('=');
      if (separator <= 0 || separator == line.length - 1) {
        throw FormatException('Use Name=Price on each line: $line');
      }
      result.add((line.substring(0, separator).trim(), _toMinor(line.substring(separator + 1))));
    }
    return result;
  }

  void _message(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
