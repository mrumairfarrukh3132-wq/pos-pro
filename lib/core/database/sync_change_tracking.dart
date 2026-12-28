import 'package:sqflite/sqflite.dart';

/// Captures branch-scoped local changes (including hard deletes) in the same
/// SQLite transaction as the business mutation. Remote applies disable capture.
class SyncChangeTracking {
  static const _branchExpressions = <String, String>{
    'branches': r'{row}.id',
    'app_settings': r'{row}.branch_id',
    'categories': r'{row}.branch_id',
    'menu_items': r'{row}.branch_id',
    'item_variants': r'(SELECT branch_id FROM menu_items WHERE id = {row}.item_id)',
    'modifier_groups': r'(SELECT branch_id FROM menu_items WHERE id = {row}.item_id)',
    'modifiers': r'(SELECT mi.branch_id FROM menu_items mi JOIN modifier_groups mg ON mg.item_id = mi.id WHERE mg.id = {row}.group_id)',
    'item_prices': r'(SELECT branch_id FROM menu_items WHERE id = {row}.item_id)',
    'halls': r'{row}.branch_id',
    'dining_tables': r'(SELECT branch_id FROM halls WHERE id = {row}.hall_id)',
    'order_takers': r'{row}.branch_id',
    'customers': r'{row}.branch_id',
    'kitchen_departments': r'{row}.branch_id',
    'printer_profiles': r'{row}.branch_id',
    'ingredients': r'{row}.branch_id',
    'stock_movements': r'(SELECT branch_id FROM ingredients WHERE id = {row}.ingredient_id)',
    'suppliers': r'{row}.branch_id',
    'purchase_orders': r'{row}.branch_id',
    'purchase_lines': r'(SELECT branch_id FROM purchase_orders WHERE id = {row}.purchase_order_id)',
    'expense_categories': r'{row}.branch_id',
    'recipes': r'(SELECT branch_id FROM menu_items WHERE id = {row}.menu_item_id)',
    'recipe_lines': r'(SELECT mi.branch_id FROM menu_items mi JOIN recipes r ON r.menu_item_id = mi.id WHERE r.id = {row}.recipe_id)',
    'orders': r'{row}.branch_id',
    'order_items': r'(SELECT branch_id FROM orders WHERE id = {row}.order_id)',
    'order_item_modifiers': r'(SELECT o.branch_id FROM orders o JOIN order_items oi ON oi.order_id = o.id WHERE oi.id = {row}.order_item_id)',
    'kot_tickets': r'(SELECT branch_id FROM orders WHERE id = {row}.order_id)',
    'kot_items': r'(SELECT o.branch_id FROM orders o JOIN kot_tickets kt ON kt.order_id = o.id WHERE kt.id = {row}.kot_ticket_id)',
    'cash_drawers': r'{row}.branch_id',
    'bills': r'{row}.branch_id',
    'bill_items': r'(SELECT branch_id FROM bills WHERE id = {row}.bill_id)',
    'bill_orders': r'(SELECT branch_id FROM bills WHERE id = {row}.bill_id)',
    'payments': r'(SELECT branch_id FROM bills WHERE id = {row}.bill_id)',
    'refunds': r'(SELECT branch_id FROM bills WHERE id = {row}.bill_id)',
    'bill_adjustments': r'(SELECT branch_id FROM bills WHERE id = {row}.bill_id)',
    'expenses': r'{row}.branch_id',
    'loyalty_transactions': r'(SELECT branch_id FROM customers WHERE id = {row}.customer_id)',
  };

  static Future<void> install(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_control (
      id INTEGER PRIMARY KEY CHECK(id = 1),
      applying_remote INTEGER NOT NULL DEFAULT 0
    )''');
    await db.insert('sync_control', {'id': 1, 'applying_remote': 0},
      conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_change_log (
      id TEXT PRIMARY KEY,
      branch_id TEXT NOT NULL,
      table_name TEXT NOT NULL,
      record_id TEXT NOT NULL,
      operation TEXT NOT NULL CHECK(operation IN ('upsert','delete')),
      payload_json TEXT NOT NULL,
      created_at TEXT NOT NULL,
      synced_at TEXT
    )''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sync_change_pending ON sync_change_log(branch_id, synced_at, created_at)');

    for (final entry in _branchExpressions.entries) {
      final columns = await db.rawQuery('PRAGMA table_info("${entry.key}")');
      final columnNames = columns.map((c) => c['name'] as String).toSet();
      final requiredColumns = RegExp(r'\{row\}\.([A-Za-z_][A-Za-z0-9_]*)')
          .allMatches(entry.value).map((match) => match.group(1)!).toSet();
      if (columns.isEmpty || !columnNames.contains('id') ||
          !columnNames.containsAll(requiredColumns)) continue;
      final jsonNew = _jsonObject(columns, 'NEW');
      final jsonOld = _jsonObject(columns, 'OLD');
      for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
        final isDelete = operation == 'DELETE';
        final row = isDelete ? 'OLD' : 'NEW';
        final expression = entry.value.replaceAll('{row}', row);
        final payload = isDelete ? jsonOld : jsonNew;
        final op = isDelete ? 'delete' : 'upsert';
        final trigger = 'pos_sync_${entry.key.toLowerCase()}_${operation.toLowerCase()}';
        await db.execute('''CREATE TRIGGER IF NOT EXISTS "$trigger"
          AFTER $operation ON "${entry.key}"
          WHEN COALESCE((SELECT applying_remote FROM sync_control WHERE id=1), 0) = 0
            AND ($expression) IS NOT NULL
          BEGIN
            INSERT INTO sync_change_log
              (id, branch_id, table_name, record_id, operation, payload_json, created_at)
            VALUES (
              lower(hex(randomblob(16))), $expression, '${entry.key}', $row.id,
              '$op', $payload, strftime('%Y-%m-%dT%H:%M:%fZ','now')
            );
          END''');
      }
    }

    // Business profile edits are shared with every existing branch. A branch
    // creation also emits its parent business row so first-time pairing works.
    final businessColumns = await db.rawQuery('PRAGMA table_info("businesses")');
    if (businessColumns.isNotEmpty) {
      final jsonNew = _jsonObject(businessColumns, 'NEW');
      final jsonOld = _jsonObject(businessColumns, 'OLD');
      for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
        final isDelete = operation == 'DELETE';
        final row = isDelete ? 'OLD' : 'NEW';
        final payload = isDelete ? jsonOld : jsonNew;
        final op = isDelete ? 'delete' : 'upsert';
        final trigger = 'pos_sync_businesses_${operation.toLowerCase()}';
        await db.execute('''CREATE TRIGGER IF NOT EXISTS "$trigger"
          AFTER $operation ON businesses
          WHEN COALESCE((SELECT applying_remote FROM sync_control WHERE id=1), 0) = 0
          BEGIN
            INSERT INTO sync_change_log
              (id, branch_id, table_name, record_id, operation, payload_json, created_at)
            SELECT lower(hex(randomblob(16))), id, 'businesses', $row.id,
              '$op', $payload, strftime('%Y-%m-%dT%H:%M:%fZ','now')
            FROM branches WHERE business_id = $row.id;
          END''');
      }
    }

    final branchColumns = await db.rawQuery('PRAGMA table_info("branches")');
    if (branchColumns.any((column) => column['name'] == 'business_id') && businessColumns.isNotEmpty) {
      final businessJson = _jsonObject(businessColumns, 'b');
      await db.execute('''CREATE TRIGGER IF NOT EXISTS pos_sync_branch_business_insert
        AFTER INSERT ON branches
        WHEN COALESCE((SELECT applying_remote FROM sync_control WHERE id=1), 0) = 0
        BEGIN
          INSERT INTO sync_change_log
            (id, branch_id, table_name, record_id, operation, payload_json, created_at)
          SELECT lower(hex(randomblob(16))), NEW.id, 'businesses', b.id, 'upsert',
            $businessJson, strftime('%Y-%m-%dT%H:%M:%fZ','now')
          FROM businesses b WHERE b.id = NEW.business_id;
        END''');
    }
  }

  static String _jsonObject(List<Map<String, Object?>> columns, String alias) {
    final args = <String>[];
    for (final column in columns) {
      final name = column['name'] as String;
      args.add("'$name'");
      args.add('$alias."$name"');
    }
    return 'json_object(${args.join(', ')})';
  }
}
