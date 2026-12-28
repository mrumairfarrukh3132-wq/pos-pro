import 'package:sqflite/sqflite.dart';
import 'sync_change_tracking.dart';

class DatabaseMigrations {
  static const int latestVersion = 11;

  static Future<void> upgrade(
    DatabaseExecutor database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2 && newVersion >= 2) {
      await database.execute(
        'ALTER TABLE menu_items ADD COLUMN kitchen_department_id TEXT REFERENCES kitchen_departments(id) ON DELETE SET NULL',
      );
    }
    if (oldVersion < 3 && newVersion >= 3) {
      await database.execute('''CREATE TABLE printer_profiles (
        id TEXT PRIMARY KEY,
        branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
        name TEXT NOT NULL,
        connection_type TEXT NOT NULL CHECK(connection_type IN ('network','bluetooth','ble','usb')),
        address TEXT NOT NULL,
        port INTEGER NOT NULL DEFAULT 9100 CHECK(port > 0 AND port <= 65535),
        usb_platform TEXT,
        paper_width INTEGER NOT NULL DEFAULT 80 CHECK(paper_width IN (58,80)),
        document_type TEXT NOT NULL DEFAULT 'both' CHECK(document_type IN ('bill','kot','both')),
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        UNIQUE(branch_id, name)
      )''');
    }
    if (oldVersion < 4 && newVersion >= 4) {
      await database.execute(
        'ALTER TABLE kitchen_departments ADD COLUMN printer_profile_id TEXT',
      );
    }
    if (oldVersion < 5 && newVersion >= 5) {
      await database.execute('ALTER TABLE sync_inbox ADD COLUMN payload_json TEXT');
      await database.execute('ALTER TABLE sync_inbox ADD COLUMN aggregate_type TEXT');
      await database.execute('ALTER TABLE sync_inbox ADD COLUMN aggregate_id TEXT');
    }
    if (oldVersion < 6 && newVersion >= 6) {
      await database.execute('ALTER TABLE menu_items ADD COLUMN prep_time_minutes INTEGER NOT NULL DEFAULT 15');
      await database.execute('ALTER TABLE order_items ADD COLUMN prep_time_minutes INTEGER NOT NULL DEFAULT 15');
      await database.execute("ALTER TABLE orders ADD COLUMN source TEXT NOT NULL DEFAULT 'pos'");
      await database.execute('''CREATE TABLE bill_orders (
        id TEXT PRIMARY KEY, bill_id TEXT NOT NULL REFERENCES bills(id) ON DELETE RESTRICT,
        order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
        UNIQUE(bill_id, order_id), UNIQUE(order_id)
      )''');
      await database.execute('INSERT OR IGNORE INTO bill_orders (id, bill_id, order_id) SELECT lower(hex(randomblob(16))), id, order_id FROM bills');
    }
    if (oldVersion < 7 && newVersion >= 7) {
      await database.execute('ALTER TABLE users ADD COLUMN username TEXT');
      await database.execute("""
        UPDATE users
        SET username = lower(replace(trim(display_name), ' ', '_')) || '_' || substr(id, 1, 4)
        WHERE username IS NULL OR trim(username) = ''
      """);
      await database.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_users_branch_username ON users(branch_id, username)');
    }
    if (oldVersion < 9 && newVersion >= 9) {
      await database.execute('ALTER TABLE halls ADD COLUMN table_count INTEGER NOT NULL DEFAULT 0');
      await database.execute('ALTER TABLE dining_tables ADD COLUMN is_active INTEGER NOT NULL DEFAULT 1');
      await database.execute('UPDATE halls SET table_count = (SELECT COUNT(*) FROM dining_tables WHERE dining_tables.hall_id = halls.id)');
    }
    if (oldVersion < 8 && newVersion >= 8) {
      await database.execute('ALTER TABLE orders ADD COLUMN created_by TEXT REFERENCES users(id) ON DELETE RESTRICT');
      await database.execute('''
        UPDATE orders SET created_by = (
          SELECT ot.user_id FROM order_takers ot
          WHERE ot.id = orders.order_taker_id
        ) WHERE created_by IS NULL
      ''');
    }
    if (oldVersion < 10 && newVersion >= 10) {
      await _removeSeededDemoData(database);
    }
    if (oldVersion < 11 && newVersion >= 11) {
      await SyncChangeTracking.install(database);
    }
  }

  static Future<bool> _hasTable(DatabaseExecutor db, String name) async =>
      (await db.rawQuery("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", [name])).isNotEmpty;

  static Future<void> _deleteIds(DatabaseExecutor db, String table, String column, List<String> ids) async {
    if (ids.isEmpty || !await _hasTable(db, table)) return;
    await db.rawDelete('DELETE FROM $table WHERE $column IN (${List.filled(ids.length, '?').join(',')})', ids);
  }

  /// Only branches explicitly marked as seeded demo-only are cleaned.
  static Future<void> _removeSeededDemoData(DatabaseExecutor db) async {
    if (!await _hasTable(db, 'app_settings')) return;
    final markers = await db.query('app_settings', columns: ['branch_id'],
      where: "setting_key=? AND setting_value=? AND branch_id IS NOT NULL",
      whereArgs: ['demo_data_seeded_v1', 'seeded_demo_records']);
    for (final marker in markers) {
      final branch = marker['branch_id'] as String;
      final orders = await db.rawQuery("""SELECT DISTINCT o.id FROM orders o
        JOIN order_items oi ON oi.order_id=o.id
        WHERE o.branch_id=? AND oi.item_name_snapshot LIKE 'DEMO • %'""", [branch]);
      final orderIds = orders.map((r) => r['id'] as String).toList();
      if (orderIds.isNotEmpty) {
        final args = orderIds;
        final marks = List.filled(args.length, '?').join(',');
        final bills = await db.rawQuery('SELECT id FROM bills WHERE order_id IN ($marks)', args);
        final billIds = bills.map((r) => r['id'] as String).toList();
        await _deleteIds(db, 'refunds', 'bill_id', billIds);
        await _deleteIds(db, 'payments', 'bill_id', billIds);
        await _deleteIds(db, 'bill_items', 'bill_id', billIds);
        await _deleteIds(db, 'bill_orders', 'order_id', orderIds);
        await _deleteIds(db, 'bill_adjustments', 'bill_id', billIds);
        await _deleteIds(db, 'bills', 'id', billIds);
        await db.rawDelete('DELETE FROM kot_items WHERE kot_ticket_id IN (SELECT id FROM kot_tickets WHERE order_id IN ($marks))', args);
        await _deleteIds(db, 'kot_tickets', 'order_id', orderIds);
        final items = await db.rawQuery('SELECT id FROM order_items WHERE order_id IN ($marks)', args);
        final itemIds = items.map((r) => r['id'] as String).toList();
        await _deleteIds(db, 'order_item_modifiers', 'order_item_id', itemIds);
        await _deleteIds(db, 'order_items', 'id', itemIds);
        await _deleteIds(db, 'orders', 'id', orderIds);
      }

      final users = await db.query('users', columns: ['id'],
        where: "branch_id=? AND display_name LIKE 'DEMO • %'", whereArgs: [branch]);
      final userIds = users.map((r) => r['id'] as String).toList();
      await _deleteIds(db, 'order_takers', 'user_id', userIds);
      await _deleteIds(db, 'audit_logs', 'actor_id', userIds);
      await _deleteIds(db, 'user_roles', 'user_id', userIds);
      await _deleteIds(db, 'users', 'id', userIds);

      final menu = await db.query('menu_items', columns: ['id'],
        where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      final menuIds = menu.map((r) => r['id'] as String).toList();
      await _deleteIds(db, 'item_prices', 'item_id', menuIds);
      await _deleteIds(db, 'item_variants', 'item_id', menuIds);
      if (menuIds.isNotEmpty) {
        final marks = List.filled(menuIds.length, '?').join(',');
        final groups = await db.rawQuery('SELECT id FROM modifier_groups WHERE item_id IN ($marks)', menuIds);
        final groupIds = groups.map((r) => r['id'] as String).toList();
        await _deleteIds(db, 'modifiers', 'group_id', groupIds);
        await _deleteIds(db, 'modifier_groups', 'id', groupIds);
        final recipes = await db.rawQuery('SELECT id FROM recipes WHERE menu_item_id IN ($marks)', menuIds);
        final recipeIds = recipes.map((r) => r['id'] as String).toList();
        await _deleteIds(db, 'recipe_lines', 'recipe_id', recipeIds);
        await _deleteIds(db, 'recipes', 'id', recipeIds);
      }
      await _deleteIds(db, 'menu_items', 'id', menuIds);

      final ingredients = await db.query('ingredients', columns: ['id'],
        where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      final ingredientIds = ingredients.map((r) => r['id'] as String).toList();
      await _deleteIds(db, 'stock_movements', 'ingredient_id', ingredientIds);
      await _deleteIds(db, 'purchase_lines', 'ingredient_id', ingredientIds);
      await _deleteIds(db, 'ingredients', 'id', ingredientIds);

      final suppliers = await db.query('suppliers', columns: ['id'],
        where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      final supplierIds = suppliers.map((r) => r['id'] as String).toList();
      if (supplierIds.isNotEmpty) {
        final supplierMarks = List.filled(supplierIds.length, '?').join(',');
        final purchases = await db.rawQuery('SELECT id FROM purchase_orders WHERE supplier_id IN ($supplierMarks)', supplierIds);
        final purchaseIds = purchases.map((r) => r['id'] as String).toList();
        await _deleteIds(db, 'purchase_lines', 'purchase_order_id', purchaseIds);
        await _deleteIds(db, 'purchase_orders', 'id', purchaseIds);
      }
      await _deleteIds(db, 'suppliers', 'id', supplierIds);

      final expenseCats = await db.query('expense_categories', columns: ['id'],
        where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      final expenseIds = expenseCats.map((r) => r['id'] as String).toList();
      await _deleteIds(db, 'expenses', 'category_id', expenseIds);
      await _deleteIds(db, 'expense_categories', 'id', expenseIds);

      final customers = await db.query('customers', columns: ['id'],
        where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      final customerIds = customers.map((r) => r['id'] as String).toList();
      await _deleteIds(db, 'loyalty_transactions', 'customer_id', customerIds);
      await _deleteIds(db, 'customers', 'id', customerIds);

      final halls = await db.query('halls', columns: ['id'],
        where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      final hallIds = halls.map((r) => r['id'] as String).toList();
      await _deleteIds(db, 'dining_tables', 'hall_id', hallIds);
      await _deleteIds(db, 'halls', 'id', hallIds);
      await db.delete('categories', where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      await db.delete('kitchen_departments', where: "branch_id=? AND name LIKE 'DEMO • %'", whereArgs: [branch]);
      await db.update('app_settings', {'setting_value': 'cleaned_demo_records'},
        where: "branch_id=? AND setting_key='demo_data_seeded_v1'", whereArgs: [branch]);
    }
  }
}
