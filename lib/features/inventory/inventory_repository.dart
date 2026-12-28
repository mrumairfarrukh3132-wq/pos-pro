import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../../core/database/active_branch.dart';
import '../sync/sync_outbox.dart';

class InventoryRepository {
  InventoryRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<String> branchId() async {
    return ActiveBranch.resolve(database);
  }

  Future<void> _requireActiveBranch(String branchId) async {
    if (await ActiveBranch.resolve(database) != branchId) {
      throw StateError('Inventory action does not match the active branch.');
    }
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
    await _requireActiveBranch(branchId);
    final clean = name.trim();
    final cleanUnit = unit.trim();
    if (clean.isEmpty || cleanUnit.isEmpty) throw ArgumentError('Ingredient name aur unit zaroori hain.');
    if (reorderLevelMilli < 0 || reorderLevelMilli > 1000000000000) throw ArgumentError('Reorder level valid nahi hai.');
    final duplicate = await database.raw.query('ingredients',
      where: 'branch_id = ? AND name = ? AND (? IS NULL OR id != ?)',
      whereArgs: [branchId, clean, id, id], limit: 1);
    if (duplicate.isNotEmpty) throw ArgumentError('Is naam ka ingredient pehle se mojood hai.');
    final ingredientId = id ?? _uuid.v4();
    await database.transaction((txn) async {
      if (id == null) {
        await txn.insert('ingredients', {'id': ingredientId, 'branch_id': branchId,
          'name': clean, 'unit': cleanUnit, 'reorder_level_milli': reorderLevelMilli, 'current_stock_milli': 0});
      } else {
        final changed = await txn.update('ingredients', {
          'name': clean, 'unit': cleanUnit,
          'reorder_level_milli': reorderLevelMilli,
        }, where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId]);
        if (changed != 1) throw StateError('Ingredient is not in the active branch.');
      }
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_ingredient', aggregateId: ingredientId,
        tables: {'ingredients': await txn.query('ingredients',
          where: 'id = ? AND branch_id = ?', whereArgs: [ingredientId, branchId])});
    });
  }

  Future<void> adjustStock({required String ingredientId, required int quantityMilli,
    required String movementType, required String reason, int unitCostMinor = 0}) async {
    const allowed = {'opening', 'adjustment', 'wastage'};
    if (!allowed.contains(movementType)) throw ArgumentError('Invalid stock movement.');
    if (quantityMilli == 0 || quantityMilli.abs() > 1000000000000 || unitCostMinor < 0 || unitCostMinor > 9000000000000000) throw ArgumentError('Quantity ya cost valid nahi.');
    if (movementType == 'wastage' && quantityMilli >= 0) throw ArgumentError('Wastage quantity negative honi chahiye.');
    if (reason.trim().isEmpty) throw ArgumentError('Reason zaroori hai.');
    final activeBranch = await ActiveBranch.resolve(database);
    await database.transaction((txn) async {
      final rows = await txn.query(
        'ingredients',
        where: 'id = ? AND branch_id = ?',
        whereArgs: [ingredientId, activeBranch],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Ingredient nahi mila ya active branch ka nahi hai.');
      final ingredient = rows.first;
      final branchId = ingredient['branch_id']! as String;
      final nextBig = BigInt.from(ingredient['current_stock_milli']! as int) +
          BigInt.from(quantityMilli);
      if (nextBig < BigInt.zero) {
        throw StateError('Stock available quantity se kam nahi ho sakta.');
      }
      if (nextBig > BigInt.from(9000000000000000)) {
        throw ArgumentError('Stock quantity exceeds the supported range.');
      }
      final next = nextBig.toInt();
      await txn.update('ingredients', {'current_stock_milli': next}, where: 'id = ?', whereArgs: [ingredientId]);
      final movementId = _uuid.v4();
      await txn.insert('stock_movements', {'id': movementId, 'ingredient_id': ingredientId,
        'movement_type': movementType, 'quantity_milli': quantityMilli, 'unit_cost_minor': unitCostMinor,
        'reference_type': 'manual', 'reference_id': null, 'created_at': DateTime.now().toUtc().toIso8601String()});
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_stock_movement', aggregateId: movementId,
        tables: {
          'ingredients': await txn.query('ingredients', where: 'id = ?', whereArgs: [ingredientId]),
          'stock_movements': await txn.query('stock_movements', where: 'id = ?', whereArgs: [movementId]),
        });
    });
  }

  Future<void> saveSupplier({String? id, required String branchId, required String name,
    String phone = '', String notes = ''}) async {
    await _requireActiveBranch(branchId);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Supplier name zaroori hai.');
    final supplierId = id ?? _uuid.v4();
    final values = {'name': clean, 'phone': phone.trim(), 'notes': notes.trim()};
    await database.transaction((txn) async {
      if (id == null) {
        await txn.insert('suppliers', {'id': supplierId, 'branch_id': branchId, ...values});
      } else {
        final changed = await txn.update(
          'suppliers', values,
          where: 'id = ? AND branch_id = ?', whereArgs: [id, branchId],
        );
        if (changed != 1) throw StateError('Supplier is not in the active branch.');
      }
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_supplier', aggregateId: supplierId,
        tables: {'suppliers': await txn.query('suppliers',
          where: 'id = ? AND branch_id = ?', whereArgs: [supplierId, branchId])});
    });
  }

  Future<void> receivePurchase({required String branchId, String? supplierId,
    required List<({String ingredientId, int quantityMilli, int unitCostMinor})> lines}) async {
    await _requireActiveBranch(branchId);
    if (lines.isEmpty) throw ArgumentError('Purchase mein kam az kam aik item add karein.');
    if (lines.any((line) => line.quantityMilli <= 0 ||
        line.quantityMilli > 1000000000000 ||
        line.unitCostMinor < 0 || line.unitCostMinor > 9000000000000000)) {
      throw ArgumentError('Purchase quantity ya cost valid nahi.');
    }
    final totalBig = lines.fold<BigInt>(
      BigInt.zero,
      (sum, line) => sum +
          (BigInt.from(line.quantityMilli) * BigInt.from(line.unitCostMinor) ~/
              BigInt.from(1000)),
    );
    if (totalBig <= BigInt.zero ||
        totalBig > BigInt.from(9000000000000000)) {
      throw ArgumentError('Purchase total valid nahi.');
    }
    final total = totalBig.toInt();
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
      final lineIds = <String>[];
      final movementIds = <String>[];
      for (final line in lines) {
        final lineId = _uuid.v4();
        final movementId = _uuid.v4();
        lineIds.add(lineId);
        movementIds.add(movementId);
        await txn.insert('purchase_lines', {'id': lineId, 'purchase_order_id': purchaseId,
          'ingredient_id': line.ingredientId, 'quantity_milli': line.quantityMilli, 'unit_cost_minor': line.unitCostMinor});
        final stockRows = await txn.query('ingredients', columns: ['current_stock_milli'],
          where: 'id = ?', whereArgs: [line.ingredientId], limit: 1);
        final current = stockRows.first['current_stock_milli']! as int;
        final nextStock = BigInt.from(current) + BigInt.from(line.quantityMilli);
        if (nextStock > BigInt.from(9000000000000000)) {
          throw ArgumentError('Purchase stock exceeds the supported range.');
        }
        await txn.update('ingredients', {'current_stock_milli': nextStock.toInt()},
          where: 'id = ?', whereArgs: [line.ingredientId]);
        await txn.insert('stock_movements', {'id': movementId, 'ingredient_id': line.ingredientId,
          'movement_type': 'purchase', 'quantity_milli': line.quantityMilli, 'unit_cost_minor': line.unitCostMinor,
          'reference_type': 'purchase', 'reference_id': purchaseId, 'created_at': now});
      }
      final ingredientIds = lines.map((line) => line.ingredientId).toSet().toList();
      final ingredientRows = <Map<String, Object?>>[];
      final movementRows = <Map<String, Object?>>[];
      for (final ingredientId in ingredientIds) {
        ingredientRows.addAll(await txn.query('ingredients', where: 'id = ?', whereArgs: [ingredientId]));
      }
      for (final movementId in movementIds) {
        movementRows.addAll(await txn.query('stock_movements', where: 'id = ?', whereArgs: [movementId]));
      }
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_purchase', aggregateId: purchaseId,
        tables: {
          if (supplierId != null) 'suppliers': await txn.query('suppliers', where: 'id = ?', whereArgs: [supplierId]),
          'ingredients': ingredientRows,
          'purchase_orders': await txn.query('purchase_orders', where: 'id = ?', whereArgs: [purchaseId]),
          'purchase_lines': await txn.query('purchase_lines', where: 'purchase_order_id = ?', whereArgs: [purchaseId]),
          'stock_movements': movementRows,
        });
    });
  }

  Future<void> saveRecipe({required String menuItemId,
    required List<({String ingredientId, int quantityMilli})> lines}) async {
    if (lines.isEmpty || lines.any((line) => line.quantityMilli <= 0 || line.quantityMilli > 1000000000)) {
      throw ArgumentError('Recipe mein valid ingredients aur quantities zaroori hain.');
    }
    if (lines.map((line) => line.ingredientId).toSet().length != lines.length) throw ArgumentError('Recipe mein duplicate ingredient add na karein.');
    final activeBranch = await ActiveBranch.resolve(database);
    await database.transaction((txn) async {
      final item = await txn.query(
        'menu_items',
        where: 'id = ? AND branch_id = ?',
        whereArgs: [menuItemId, activeBranch],
        limit: 1,
      );
      if (item.isEmpty) throw StateError('Menu item nahi mila ya active branch ka nahi hai.');
      final branchId = item.first['branch_id']! as String;
      for (final line in lines) {
        final ingredient = await txn.query('ingredients', where: 'id = ? AND branch_id = ?',
          whereArgs: [line.ingredientId, branchId], limit: 1);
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
      final ingredientRows = <Map<String, Object?>>[];
      for (final line in lines) {
        ingredientRows.addAll(await txn.query('ingredients',
          where: 'id = ?', whereArgs: [line.ingredientId]));
      }
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_recipe', aggregateId: recipeId,
        tables: {
          'menu_items': item,
          'ingredients': ingredientRows,
          'recipes': await txn.query('recipes', where: 'menu_item_id = ?', whereArgs: [menuItemId]),
          'recipe_lines': await txn.query('recipe_lines', where: 'recipe_id = ?', whereArgs: [recipeId]),
        });
    });
  }

  Future<void> addExpenseCategory(String branchId, String name) async {
    await _requireActiveBranch(branchId);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Category name zaroori hai.');
    final existing = await database.raw.query('expense_categories',
      where: 'branch_id = ? AND name = ?', whereArgs: [branchId, clean], limit: 1);
    if (existing.isNotEmpty) throw ArgumentError('Expense category pehle se mojood hai.');
    final categoryId = _uuid.v4();
    await database.transaction((txn) async {
      await txn.insert('expense_categories', {'id': categoryId, 'branch_id': branchId, 'name': clean});
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_expense_category', aggregateId: categoryId,
        tables: {'expense_categories': await txn.query('expense_categories',
          where: 'id = ?', whereArgs: [categoryId])});
    });
  }

  Future<void> addExpense({required String branchId, required int amountMinor,
    required String paymentMethod, required String description, String? categoryId, String? shiftId}) async {
    await _requireActiveBranch(branchId);
    if (amountMinor <= 0 || amountMinor > 9000000000000000) throw ArgumentError('Expense amount valid nahi.');
    final normalizedPaymentMethod = paymentMethod.trim().toLowerCase();
    final cleanCategoryId = categoryId?.trim().isEmpty == true ? null : categoryId?.trim();
    if (!const {'cash', 'card', 'bank', 'other'}.contains(normalizedPaymentMethod) ||
        description.trim().isEmpty) {
      throw ArgumentError('Payment method aur description valid hone chahiye.');
    }
    await database.transaction((txn) async {
      if (cleanCategoryId != null) {
        final categories = await txn.query('expense_categories', where: 'id = ? AND branch_id = ?',
          whereArgs: [cleanCategoryId, branchId], limit: 1);
        if (categories.isEmpty) throw StateError('Expense category is not in this branch.');
      }
      String? effectiveShiftId = shiftId;
      if (effectiveShiftId != null) {
        final shifts = await txn.rawQuery("""
          SELECT s.id FROM shifts s
          JOIN cash_drawers d ON d.id = s.drawer_id
          WHERE s.id = ? AND d.branch_id = ? AND d.is_active = 1
            AND s.status = 'open'
          LIMIT 1
        """, [effectiveShiftId, branchId]);
        if (shifts.isEmpty) throw StateError('Selected shift is not open in this branch.');
      } else if (normalizedPaymentMethod == 'cash') {
        final openShifts = await txn.rawQuery("""
          SELECT s.id FROM shifts s JOIN cash_drawers d ON d.id = s.drawer_id
          WHERE d.branch_id = ? AND d.is_active = 1 AND s.status = 'open'
          ORDER BY s.opened_at DESC LIMIT 1
        """, [branchId]);
        if (openShifts.isNotEmpty) {
          effectiveShiftId = openShifts.first['id'] as String;
        } else {
          throw StateError('Cash expense record karne ke liye active cashier shift open karein.');
        }
      }
      final expenseId = _uuid.v4();
      final now = DateTime.now().toUtc().toIso8601String();
      await txn.insert('expenses', {'id': expenseId, 'branch_id': branchId, 'shift_id': effectiveShiftId,
        'category_id': cleanCategoryId, 'amount_minor': amountMinor, 'payment_method': normalizedPaymentMethod,
        'description': description.trim(), 'created_at': now});
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': null,
        'action': 'expense_recorded', 'entity_type': 'expense', 'entity_id': expenseId,
        'reason': description.trim(),
        'details_json': '{"amount_minor":$amountMinor,"payment_method":"$normalizedPaymentMethod"}',
        'created_at': now,
      });
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'inventory_expense', aggregateId: expenseId,
        tables: {
          if (categoryId != null) 'expense_categories': await txn.query('expense_categories', where: 'id = ?', whereArgs: [categoryId]),
          'expenses': await txn.query('expenses', where: 'id = ?', whereArgs: [expenseId]),
        });
    });
  }
}
