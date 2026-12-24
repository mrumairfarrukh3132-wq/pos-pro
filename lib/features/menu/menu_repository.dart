import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';

class MenuCategory {
  const MenuCategory({required this.id, required this.name, required this.active});
  final String id;
  final String name;
  final bool active;
}

class MenuItem {
  const MenuItem({required this.id, required this.name, required this.categoryId,
    required this.priceMinor, required this.available, this.description = ''});
  final String id, name, categoryId, description;
  final int priceMinor;
  final bool available;
}

class MenuData {
  const MenuData({required this.categories, required this.items, required this.branchId});
  final List<MenuCategory> categories;
  final List<MenuItem> items;
  final String branchId;
}

class MenuRepository {
  MenuRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<MenuData> load() async {
    final db = database.raw;
    final branches = await db.query('branches', limit: 1);
    if (branches.isEmpty) throw StateError('Restaurant profile is not initialized.');
    final branchId = branches.first['id']! as String;
    final categoryRows = await db.query('categories',
      where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'sort_order, name');
    final itemRows = await db.rawQuery('''
      SELECT m.id, m.name, m.category_id, m.description, m.is_available,
        COALESCE((SELECT ip.price_minor FROM item_prices ip
          WHERE ip.item_id = m.id AND ip.channel = 'dine_in'
          ORDER BY ip.effective_from DESC LIMIT 1),
          (SELECT iv.price_minor FROM item_variants iv
          WHERE iv.item_id = m.id AND iv.is_active = 1 LIMIT 1), 0) AS price_minor
      FROM menu_items m WHERE m.branch_id = ? ORDER BY m.name
    ''', [branchId]);
    return MenuData(
      branchId: branchId,
      categories: categoryRows.map((r) => MenuCategory(
        id: r['id']! as String, name: r['name']! as String,
        active: (r['is_active'] as int? ?? 1) == 1)).toList(),
      items: itemRows.map((r) => MenuItem(
        id: r['id']! as String, name: r['name']! as String,
        categoryId: r['category_id'] as String? ?? '',
        description: r['description'] as String? ?? '',
        priceMinor: r['price_minor'] as int? ?? 0,
        available: (r['is_available'] as int? ?? 1) == 1)).toList(),
    );
  }

  Future<void> addCategory(String branchId, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Category name is required.');
    await database.raw.insert('categories', {
      'id': _uuid.v4(), 'branch_id': branchId, 'name': clean,
      'sort_order': DateTime.now().millisecondsSinceEpoch, 'is_active': 1,
    });
  }

  Future<void> saveItem({String? id, required String branchId, required String name,
    required String categoryId, required int priceMinor, required String description,
    required bool available}) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Item name is required.');
    if (priceMinor < 0) throw ArgumentError('Price cannot be negative.');
    final itemId = id ?? _uuid.v4();
    await database.transaction((txn) async {
      if (id == null) {
        await txn.insert('menu_items', {
          'id': itemId, 'branch_id': branchId,
          'category_id': categoryId.isEmpty ? null : categoryId,
          'name': clean, 'description': description.trim(),
          'is_available': available ? 1 : 0,
        });
      } else {
        await txn.update('menu_items', {
          'category_id': categoryId.isEmpty ? null : categoryId,
          'name': clean, 'description': description.trim(),
          'is_available': available ? 1 : 0,
        }, where: 'id = ?', whereArgs: [id]);
      }
      await txn.insert('item_prices', {
        'id': _uuid.v4(), 'item_id': itemId, 'channel': 'dine_in',
        'price_minor': priceMinor,
        'effective_from': DateTime.now().toUtc().toIso8601String(),
      });
    });
  }
}
