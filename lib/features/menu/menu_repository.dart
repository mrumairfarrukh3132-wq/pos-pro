import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';

class MenuCategory {
  const MenuCategory({required this.id, required this.name, required this.active});
  final String id, name;
  final bool active;
}

class MenuVariant {
  const MenuVariant({required this.id, required this.name, required this.priceMinor});
  final String id, name;
  final int priceMinor;
}

class MenuAddon {
  const MenuAddon({required this.name, required this.priceDeltaMinor});
  final String name;
  final int priceDeltaMinor;
}

class MenuItem {
  const MenuItem({required this.id, required this.name, required this.categoryId,
    required this.description, required this.available, required this.channelPrices,
    required this.variants, required this.addons, this.prepTimeMinutes = 15, this.kitchenDepartmentId});
  final String id, name, categoryId, description;
  final String? kitchenDepartmentId;
  final int prepTimeMinutes;
  final bool available;
  final Map<String, int> channelPrices;
  final List<MenuVariant> variants;
  final List<MenuAddon> addons;
  int get displayPrice => channelPrices['dine_in'] ??
    (variants.isEmpty ? 0 : variants.first.priceMinor);
}

class MenuData {
  const MenuData({required this.categories, required this.items, required this.branchId, required this.departments});
  final List<MenuCategory> categories;
  final List<MenuItem> items;
  final List<({String id, String name})> departments;
  final String branchId;
}

class MenuRepository {
  MenuRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();
  static const channels = ['dine_in', 'takeaway', 'delivery'];

  Future<MenuData> load() async {
    final db = database.raw;
    final branchId = await ActiveBranch.resolve(database);
    await _ensureCategoryStations(branchId);
    final departmentRows = await db.query('kitchen_departments',
      where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'name COLLATE NOCASE');
    final categoryRows = await db.query('categories',
      where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'sort_order, name');
    final itemRows = await db.query('menu_items',
      where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'name');
    final items = <MenuItem>[];
    for (final row in itemRows) {
      final itemId = row['id']! as String;
      final priceRows = await db.rawQuery('''
        SELECT p.channel, p.price_minor FROM item_prices p
        WHERE p.item_id = ? AND p.effective_from = (
          SELECT MAX(p2.effective_from) FROM item_prices p2
          WHERE p2.item_id = p.item_id AND p2.channel = p.channel
        )
      ''', [itemId]);
      final variantRows = await db.query('item_variants',
        where: 'item_id = ? AND is_active = 1', whereArgs: [itemId]);
      final groupRows = await db.query('modifier_groups',
        where: 'item_id = ?', whereArgs: [itemId]);
      final addons = <MenuAddon>[];
      for (final group in groupRows) {
        final modifierRows = await db.query('modifiers',
          where: 'group_id = ?', whereArgs: [group['id']]);
        addons.addAll(modifierRows.map((m) => MenuAddon(
          name: m['name']! as String,
          priceDeltaMinor: m['price_delta_minor'] as int? ?? 0)));
      }
      items.add(MenuItem(
        id: itemId, name: row['name']! as String,
        kitchenDepartmentId: row['kitchen_department_id'] as String?,
        categoryId: row['category_id'] as String? ?? '',
        description: row['description'] as String? ?? '',
        prepTimeMinutes: row['prep_time_minutes'] as int? ?? 15,
        available: (row['is_available'] as int? ?? 1) == 1,
        channelPrices: {for (final p in priceRows) p['channel']! as String: p['price_minor']! as int},
        variants: variantRows.map((v) => MenuVariant(
          id: v['id']! as String, name: v['name']! as String,
          priceMinor: v['price_minor']! as int)).toList(),
        addons: addons,
      ));
    }
    return MenuData(
      branchId: branchId,
      categories: categoryRows.map((r) => MenuCategory(
        id: r['id']! as String, name: r['name']! as String,
        active: (r['is_active'] as int? ?? 1) == 1)).toList(),
      items: items,
      departments: departmentRows.map((r) => (id: r['id']! as String, name: r['name']! as String)).toList(),
    );
  }

  Future<void> addCategory(String branchId, String name) async {
    if (await ActiveBranch.resolve(database) != branchId) {
      throw StateError('Menu category action does not match the active branch.');
    }
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Category name is required.');
    await database.transaction((txn) async {
      final existing = await txn.query('categories',
        columns: ['id'], where: 'branch_id = ? AND name = ? COLLATE NOCASE',
        whereArgs: [branchId, clean], limit: 1);
      if (existing.isNotEmpty) throw ArgumentError('This category already exists.');
      final categoryId = _uuid.v4();
      final departmentId = _uuid.v4();
      await txn.insert('categories', {
        'id': categoryId, 'branch_id': branchId, 'name': clean,
        'sort_order': DateTime.now().millisecondsSinceEpoch, 'is_active': 1,
      });
      await txn.insert('kitchen_departments', {
        'id': departmentId, 'branch_id': branchId, 'name': clean,
      });
    });
  }

  Future<void> _ensureCategoryStations(String branchId) async {
    await database.transaction((txn) async {
      final categories = await txn.query('categories',
        where: 'branch_id = ? AND is_active = 1', whereArgs: [branchId]);
      for (final category in categories) {
        final name = (category['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        var departments = await txn.query('kitchen_departments',
          columns: ['id'], where: 'branch_id = ? AND name = ? COLLATE NOCASE',
          whereArgs: [branchId, name], limit: 1);
        if (departments.isEmpty) {
          final id = _uuid.v4();
          await txn.insert('kitchen_departments', {
            'id': id, 'branch_id': branchId, 'name': name,
          });
          departments = [{'id': id}];
        }
        await txn.update('menu_items',
          {'kitchen_department_id': departments.first['id']},
          where: 'branch_id = ? AND category_id = ? AND kitchen_department_id IS NULL',
          whereArgs: [branchId, category['id']]);
      }
    });
  }

  Future<void> saveItem({
    String? id, required String branchId, required String name,
    required String categoryId, String? kitchenDepartmentId, required Map<String, int> channelPrices,
    required String description, required bool available, required int prepTimeMinutes,
    required List<({String name, int priceMinor})> variants,
    required List<({String name, int priceDeltaMinor})> addons,
  }) async {
    if (await ActiveBranch.resolve(database) != branchId) {
      throw StateError('Menu item action does not match the active branch.');
    }
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Item name is required.');
    if (prepTimeMinutes < 1 || prepTimeMinutes > 1440) throw ArgumentError('Preparation time 1 se 1440 minutes ke darmiyan hona chahiye.');
    if (channelPrices.values.any((price) => price < 0 || price > 9000000000000000) ||
        variants.any((v) => v.priceMinor < 0 || v.priceMinor > 9000000000000000) ||
        addons.any((a) => a.priceDeltaMinor < 0 || a.priceDeltaMinor > 9000000000000000)) {
      throw ArgumentError('Prices must be within the supported range.');
    }
    final itemId = id ?? _uuid.v4();
    await database.transaction((txn) async {
      String? resolvedDepartmentId;
      if (kitchenDepartmentId != null) {
        final selectedDepartment = await txn.query(
          'kitchen_departments',
          columns: ['id'],
          where: 'id = ? AND branch_id = ?',
          whereArgs: [kitchenDepartmentId, branchId],
          limit: 1,
        );
        if (selectedDepartment.isEmpty) {
          throw ArgumentError('Selected kitchen department does not belong to this branch.');
        }
        resolvedDepartmentId = kitchenDepartmentId;
      } else if (categoryId.isNotEmpty) {
        final categoryRows = await txn.query('categories',
          columns: ['name'], where: 'id = ? AND branch_id = ?', whereArgs: [categoryId, branchId], limit: 1);
        if (categoryRows.isEmpty) throw ArgumentError('Selected category does not belong to this branch.');
        final categoryName = categoryRows.first['name']! as String;
        final stationRows = await txn.query('kitchen_departments',
          columns: ['id'], where: 'branch_id = ? AND name = ? COLLATE NOCASE',
          whereArgs: [branchId, categoryName], limit: 1);
        if (stationRows.isEmpty) {
          resolvedDepartmentId = _uuid.v4();
          await txn.insert('kitchen_departments', {
            'id': resolvedDepartmentId, 'branch_id': branchId, 'name': categoryName,
          });
        } else {
          resolvedDepartmentId = stationRows.first['id']! as String;
        }
      }
      if (id == null) {
        await txn.insert('menu_items', {
          'id': itemId, 'branch_id': branchId,
          'category_id': categoryId.isEmpty ? null : categoryId,
          'kitchen_department_id': resolvedDepartmentId ?? kitchenDepartmentId,
          'name': clean, 'description': description.trim(),
          'is_available': available ? 1 : 0,
          'prep_time_minutes': prepTimeMinutes,
        });
      } else {
        final changed = await txn.update('menu_items', {
          'category_id': categoryId.isEmpty ? null : categoryId,
          'kitchen_department_id': resolvedDepartmentId ?? kitchenDepartmentId,
          'name': clean, 'description': description.trim(),
          'is_available': available ? 1 : 0,
          'prep_time_minutes': prepTimeMinutes,
        }, where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId]);
        if (changed != 1) {
          throw StateError('Menu item was not found in the active branch.');
        }
      }
      final timestamp = DateTime.now().toUtc().toIso8601String();
      for (final channel in channels) {
        final price = channelPrices[channel];
        if (price != null) {
          await txn.insert('item_prices', {
            'id': _uuid.v4(), 'item_id': itemId, 'channel': channel,
            'price_minor': price, 'effective_from': timestamp,
          });
        }
      }
      await txn.delete('item_variants', where: 'item_id = ?', whereArgs: [itemId]);
      for (final variant in variants) {
        if (variant.name.trim().isEmpty) continue;
        await txn.insert('item_variants', {
          'id': _uuid.v4(), 'item_id': itemId, 'name': variant.name.trim(),
          'price_minor': variant.priceMinor, 'is_active': 1,
        });
      }
      final oldGroups = await txn.query('modifier_groups',
        columns: ['id'], where: 'item_id = ?', whereArgs: [itemId]);
      for (final group in oldGroups) {
        await txn.delete('modifiers', where: 'group_id = ?', whereArgs: [group['id']]);
      }
      await txn.delete('modifier_groups', where: 'item_id = ?', whereArgs: [itemId]);
      final validAddons = addons.where((a) => a.name.trim().isNotEmpty).toList();
      if (validAddons.isNotEmpty) {
        final groupId = _uuid.v4();
        await txn.insert('modifier_groups', {
          'id': groupId, 'item_id': itemId, 'name': 'Add-ons',
          'min_select': 0, 'max_select': validAddons.length,
        });
        for (final addon in validAddons) {
          await txn.insert('modifiers', {
            'id': _uuid.v4(), 'group_id': groupId, 'name': addon.name.trim(),
            'price_delta_minor': addon.priceDeltaMinor,
          });
        }
      }
    });
  }
}
