import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';

class InventoryRepository {
  InventoryRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    final rows = await database.raw.query('branches', columns: ['id'], limit: 1);
    if (rows.isEmpty) throw StateError('Restaurant profile is not initialized.');
    return rows.first['id']! as String;
  }

  Future<Map<String, Object?>> load(String branchId) async {
    final db = database.raw;
    final ingredients = await db.query('ingredients', where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'name COLLATE NOCASE');
    final suppliers = await db.query('suppliers', where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'name COLLATE NOCASE');
    final categories = await db.query('expense_categories', where: 'branch_id = ?', whereArgs: [branchId], orderBy: 'name COLLATE NOCASE');
    final expenses = await db.rawQuery('''
      SELECT e.*, COALESCE(c.name, 'Uncategorised') AS category_name
      FROM expenses e LEFT JOIN expense_categories c ON c.id = e.category_id
      WHERE e.branch_id = ? ORDER BY e.created_at DESC LIMIT 100
    ''', [branchId]);
    final purchases = await db.rawQuery('''
      SELECT p.*, COALESCE(s.name, 'Walk-in supplier') AS supplier_name, COUNT(pl.id) AS line_count
      FROM purchase_orders p LEFT JOIN suppliers s ON s.id = p.supplier_id
      LEFT JOIN purchase_lines pl ON pl.purchase_order_id = p.id
      WHERE p.branch_id = ? GROUP BY p.id ORDER BY p.created_at DESC LIMIT 50
    ''', [branchId]);
    final menuItems = await db.rawQuery('SELECT id, name FROM menu_items WHERE branch_id = ? ORDER BY name COLLATE NOCASE', [branchId]);
    final recipes = await db.rawQuery('''
      SELECT r.id, r.menu_item_id, m.name AS menu_item_name, r.version, COUNT(rl.id) AS ingredient_count,
        COALESCE(SUM(rl.quantity_milli * COALESCE((SELECT sm.unit_cost_minor FROM stock_movements sm
          WHERE sm.ingredient_id = rl.ingredient_id AND sm.unit_cost_minor > 0
          ORDER BY sm.created_at DESC LIMIT 1), 0) / 1000), 0) AS estimated_cost_minor
      FROM recipes r JOIN menu_items m ON m.id = r.menu_item_id
      LEFT JOIN recipe_lines rl ON rl.recipe_id = r.id
      WHERE m.branch_id = ? AND r.is_active = 1 GROUP BY r.id ORDER BY m.name COLLATE NOCASE
    ''', [branchId]);
    final movements = await db.rawQuery('''
      SELECT sm.*, i.name AS ingredient_name, i.unit FROM stock_movements sm
      JOIN ingredients i ON i.id = sm.ingredient_id WHERE i.branch_id = ?
      ORDER BY sm.created_at DESC LIMIT 100
    ''', [branchId]);
    return {'ingredients': ingredients, 'suppliers': suppliers, 'categories': categories,
      'expenses': expenses, 'purchases': purchases, 'menuItems': menuItems,
      'recipes': recipes, 'movements': movements};
  }

  Future<void> saveIngredient({String? id, required String branchId, required String name,
    required String unit, required int reorderLevelMilli}) async {
    final clean = name.trim();
    final cleanUnit = unit.trim();
    if (clean.isEmpty || cleanUnit.isEmpty) throw ArgumentError('Ingredient name aur unit zaroori hain.');
    if (reorderLevelMilli < 0 || reorderLevelMilli > 1000000000000) throw ArgumentError('Reorder level valid nahi hai.');
    final duplicate = await database.raw.query('ingredients',
      where: 'branch_id = ? AND name = ? AND (? IS NULL OR id != ?)',
      whereArgs: [branchId, clean, id, id], limit: 1);
    if (duplicate.isNotEmpty) throw ArgumentError('Is naam ka ingredient pehle se mojood hai.');
    if (id == null) {
      await database.raw.insert('ingredients', {'id': _uuid.v4(), 'branch_id': branchId,
        'name': clean, 'unit': cleanUnit, 'reorder_level_milli': reorderLevelMilli, 'current_stock_milli': 0});
    } else {
      await database.raw.update('ingredients', {'name': clean, 'unit': cleanUnit,
        'reorder_level_milli': reorderLevelMilli}, where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId]);
    }
  }

  Future<void> adjustStock({required String ingredientId, required int quantityMilli,
    required String movementType, required String reason, int unitCostMinor = 0}) async {
    const allowed = {'opening', 'adjustment', 'wastage'};
    if (!allowed.contains(movementType)) throw ArgumentError('Invalid stock movement.');
    if (quantityMilli == 0 || quantityMilli.abs() > 1000000000000 || unitCostMinor < 0) throw ArgumentError('Quantity ya cost valid nahi.');
    if (movementType == 'wastage' && quantityMilli >= 0) throw ArgumentError('Wastage quantity negative honi chahiye.');
    if (reason.trim().isEmpty) throw ArgumentError('Reason zaroori hai.');
    await database.transaction((txn) async {
      final rows = await txn.query('ingredients', where: 'id = ?', whereArgs: [ingredientId], limit: 1);
      if (rows.isEmpty) throw StateError('Ingredient nahi mila.');
      final next = (rows.first['current_stock_milli']! as int) + quantityMilli;
      if (next < 0) throw StateError('Stock available quantity se kam nahi ho sakta.');
      await txn.update('ingredients', {'current_stock_milli': next}, where: 'id = ?', whereArgs: [ingredientId]);
      await txn.insert('stock_movements', {'id': _uuid.v4(), 'ingredient_id': ingredientId,
        'movement_type': movementType, 'quantity_milli': quantityMilli, 'unit_cost_minor': unitCostMinor,
        'reference_type': 'manual', 'reference_id': null, 'created_at': DateTime.now().toUtc().toIso8601String()});
    });
  }

  Future<void> saveSupplier({String? id, required String branchId, required String name,
    String phone = '', String notes = ''}) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Supplier name zaroori hai.');
    final values = {'name': clean, 'phone': phone.trim(), 'notes': notes.trim()};
    if (id == null) {
      await database.raw.insert('suppliers', {'id': _uuid.v4(), 'branch_id': branchId, ...values});
    } else {
      await database.raw.update('suppliers', values, where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId]);
    }
  }

  Future<void> receivePurchase({required String branchId, String? supplierId,
    required List<({String ingredientId, int quantityMilli, int unitCostMinor})> lines}) async {
    if (lines.isEmpty) throw ArgumentError('Purchase mein kam az kam aik item add karein.');
    if (lines.any((line) => line.quantityMilli <= 0 || line.quantityMilli > 1000000000000 || line.unitCostMinor < 0)) {
      throw ArgumentError('Purchase quantity ya cost valid nahi.');
    }
    final total = lines.fold<int>(0, (sum, line) => sum + (line.quantityMilli * line.unitCostMinor ~/ 1000));
    if (total <= 0 || total > 9000000000000000) throw ArgumentError('Purchase total valid nahi.');
    await database.transaction((txn) async {
      if (supplierId != null) {
        final supplier = await txn.query('suppliers', where: 'id = ? AND branch_id = ?', whereArgs: [supplierId, branchId], limit: 1);
        if (supplier.isEmpty) throw StateError('Supplier is not in this branch.');
      }
      for (final line in lines) {
        final ingredient = await txn.query('ingredients', where: 'id = ? AND branch_id = ?',
          whereArgs: [line.ingredientId, branchId], limit: 1);
        if (ingredient.isEmpty) throw StateError('Purchase ingredient is not in this branch.');
      }
      final purchaseId = _uuid.v4();
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.insert('purchase_orders', {'id': purchaseId, 'branch_id': branchId,
        'supplier_id': supplierId, 'status': 'received', 'total_minor': total, 'created_at': now});
      for (final line in lines) {
        await txn.insert('purchase_lines', {'id': _uuid.v4(), 'purchase_order_id': purchaseId,
          'ingredient_id': line.ingredientId, 'quantity_milli': line.quantityMilli, 'unit_cost_minor': line.unitCostMinor});
        final stockRows = await txn.query('ingredients', columns: ['current_stock_milli'],
          where: 'id = ?', whereArgs: [line.ingredientId], limit: 1);
        final current = stockRows.first['current_stock_milli']! as int;
        await txn.update('ingredients', {'current_stock_milli': current + line.quantityMilli},
          where: 'id = ?', whereArgs: [line.ingredientId]);
        await txn.insert('stock_movements', {'id': _uuid.v4(), 'ingredient_id': line.ingredientId,
          'movement_type': 'purchase', 'quantity_milli': line.quantityMilli, 'unit_cost_minor': line.unitCostMinor,
          'reference_type': 'purchase', 'reference_id': purchaseId, 'created_at': now});
      }
    });
  }

  Future<void> saveRecipe({required String menuItemId,
    required List<({String ingredientId, int quantityMilli})> lines}) async {
    if (lines.isEmpty || lines.any((line) => line.quantityMilli <= 0 || line.quantityMilli > 1000000000)) {
      throw ArgumentError('Recipe mein valid ingredients aur quantities zaroori hain.');
    }
    if (lines.map((line) => line.ingredientId).toSet().length != lines.length) throw ArgumentError('Recipe mein duplicate ingredient add na karein.');
    await database.transaction((txn) async {
      final item = await txn.query('menu_items', where: 'id = ?', whereArgs: [menuItemId], limit: 1);
      if (item.isEmpty) throw StateError('Menu item nahi mila.');
      for (final line in lines) {
        final ingredient = await txn.query('ingredients', where: 'id = ? AND branch_id = ?',
          whereArgs: [line.ingredientId, item.first['branch_id']], limit: 1);
        if (ingredient.isEmpty) throw StateError('Recipe ingredient is not in this branch.');
      }
      final old = await txn.query('recipes', where: 'menu_item_id = ? AND is_active = 1', whereArgs: [menuItemId]);
      final version = old.isEmpty ? 1 : (old.first['version']! as int) + 1;
      for (final recipe in old) {
        await txn.update('recipes', {'is_active': 0}, where: 'id = ?', whereArgs: [recipe['id']]);
      }
      final recipeId = _uuid.v4();
      await txn.insert('recipes', {'id': recipeId, 'menu_item_id': menuItemId, 'version': version, 'is_active': 1});
      for (final line in lines) {
        await txn.insert('recipe_lines', {'id': _uuid.v4(), 'recipe_id': recipeId,
          'ingredient_id': line.ingredientId, 'quantity_milli': line.quantityMilli});
      }
    });
  }

  Future<void> addExpenseCategory(String branchId, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Category name zaroori hai.');
    final existing = await database.raw.query('expense_categories',
      where: 'branch_id = ? AND name = ?', whereArgs: [branchId, clean], limit: 1);
    if (existing.isNotEmpty) throw ArgumentError('Expense category pehle se mojood hai.');
    await database.raw.insert('expense_categories', {'id': _uuid.v4(), 'branch_id': branchId, 'name': clean});
  }

  Future<void> addExpense({required String branchId, required int amountMinor,
    required String paymentMethod, required String description, String? categoryId, String? shiftId}) async {
    if (amountMinor <= 0 || amountMinor > 9000000000000000) throw ArgumentError('Expense amount valid nahi.');
    if (paymentMethod.trim().isEmpty || description.trim().isEmpty) throw ArgumentError('Payment method aur description zaroori hain.');
    await database.transaction((txn) async {
      if (categoryId != null) {
        final categories = await txn.query('expense_categories', where: 'id = ? AND branch_id = ?',
          whereArgs: [categoryId, branchId], limit: 1);
        if (categories.isEmpty) throw StateError('Expense category is not in this branch.');
      }
      String? effectiveShiftId = shiftId;
      if (effectiveShiftId != null) {
        final shifts = await txn.query('shifts', where: "id = ? AND status = 'open'", whereArgs: [effectiveShiftId], limit: 1);
        if (shifts.isEmpty) throw StateError('Selected shift is not open.');
      } else if (paymentMethod.trim().toLowerCase() == 'cash') {
        final openShifts = await txn.rawQuery("""
          SELECT s.id FROM shifts s JOIN cash_drawers d ON d.id = s.drawer_id
          WHERE d.branch_id = ? AND d.is_active = 1 AND s.status = 'open'
          ORDER BY s.opened_at DESC LIMIT 1
        """, [branchId]);
        if (openShifts.isNotEmpty) effectiveShiftId = openShifts.first['id'] as String;
      }
      final expenseId = _uuid.v4();
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.insert('expenses', {'id': expenseId, 'branch_id': branchId, 'shift_id': effectiveShiftId,
        'category_id': categoryId, 'amount_minor': amountMinor, 'payment_method': paymentMethod.trim(),
        'description': description.trim(), 'created_at': now});
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': null,
        'action': 'expense_recorded', 'entity_type': 'expense', 'entity_id': expenseId,
        'reason': description.trim(),
        'details_json': '{"amount_minor":$amountMinor,"payment_method":"$paymentMethod"}',
        'created_at': now,
      });
    });
  }
}