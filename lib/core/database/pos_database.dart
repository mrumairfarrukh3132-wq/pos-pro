import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'database_migrations.dart';
import 'sync_change_tracking.dart';

class PosDatabase {
  PosDatabase._(this._db);

  @visibleForTesting
  PosDatabase.forTesting(Database database) : this._(database);

  final Database _db;
  Database get raw => _db;
  String get path => _db.path;
  bool _closed = false;

  static const int schemaVersion = 11;
  static Future<PosDatabase>? _instance;

  static Future<PosDatabase> open() async {
    final existing = _instance;
    if (existing != null) return existing;

    final opening = _open();
    _instance = opening;
    try {
      return await opening;
    } catch (_) {
      if (identical(_instance, opening)) _instance = null;
      rethrow;
    }
  }

  @visibleForTesting
  static Future<void> createSchemaForTesting(DatabaseExecutor database) async {
    final batch = database.batch();
    for (final statement in _schema) {
      batch.execute(statement);
    }
    await batch.commit(noResult: true);
    await SyncChangeTracking.install(database);
  }

  static Future<PosDatabase> _open() async {
    final directory = await getApplicationDocumentsDirectory();
    final db = await openDatabase(
      p.join(directory.path, 'pos_pro.db'),
      version: schemaVersion,
      onConfigure: (database) async {
        await database.execute('PRAGMA foreign_keys = ON');
        await database.execute('PRAGMA journal_mode = WAL');
        await database.execute('PRAGMA synchronous = FULL');
      },
      onCreate: (database, version) async {
        final batch = database.batch();
        for (final statement in _schema) {
          batch.execute(statement);
        }
        await batch.commit(noResult: true);
        await SyncChangeTracking.install(database);
      },
      onUpgrade: (database, oldVersion, newVersion) async {
        await DatabaseMigrations.upgrade(database, oldVersion, newVersion);
      },
    );
    return PosDatabase._(db);
  }

  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) {
    return _db.transaction(action, exclusive: true);
  }

  /// Ensures committed WAL pages are checkpointed before copying the DB file.
  Future<void> checkpoint() async {
    final result = await raw.rawQuery('PRAGMA wal_checkpoint(FULL)');
    if (result.isEmpty) return;
    final row = result.first;
    final busy = (row['busy'] as num?)?.toInt() ?? 0;
    final logFrames = (row['log'] as num?)?.toInt() ?? 0;
    final checkpointedFrames = (row['checkpointed'] as num?)?.toInt() ?? logFrames;
    if (busy != 0 || checkpointedFrames < logFrames) {
      throw StateError('Database backup checkpoint abhi complete nahi hua. Dobara try karein.');
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _db.close();
    _instance = null;
  }

  static const String _printerProfilesTable = '''CREATE TABLE printer_profiles (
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
  )''';

  static const List<String> _schema = [
    '''CREATE TABLE businesses (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, logo_path TEXT, address TEXT,
      phone TEXT, currency_code TEXT NOT NULL DEFAULT 'PKR',
      locale TEXT NOT NULL DEFAULT 'en_PK', created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE branches (
      id TEXT PRIMARY KEY, business_id TEXT NOT NULL REFERENCES businesses(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, code TEXT NOT NULL, address TEXT, is_active INTEGER NOT NULL DEFAULT 1,
      UNIQUE(business_id, code)
    )''',
    '''CREATE TABLE app_settings (
      id TEXT PRIMARY KEY, branch_id TEXT REFERENCES branches(id) ON DELETE CASCADE,
      setting_key TEXT NOT NULL, setting_value TEXT NOT NULL, updated_at TEXT NOT NULL,
      UNIQUE(branch_id, setting_key)
    )''',
    '''CREATE TABLE users (
      id TEXT PRIMARY KEY, branch_id TEXT REFERENCES branches(id) ON DELETE RESTRICT,
      display_name TEXT NOT NULL, username TEXT, pin_hash TEXT, password_hash TEXT,
      is_active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL
    )''',
    'CREATE UNIQUE INDEX idx_users_branch_username ON users(branch_id, username)',
    '''CREATE TABLE roles (id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE)''',
    '''CREATE TABLE permissions (id TEXT PRIMARY KEY, code TEXT NOT NULL UNIQUE, description TEXT)''',
    '''CREATE TABLE user_roles (
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      role_id TEXT NOT NULL REFERENCES roles(id) ON DELETE RESTRICT,
      PRIMARY KEY(user_id, role_id)
    )''',
    '''CREATE TABLE role_permissions (
      role_id TEXT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
      permission_id TEXT NOT NULL REFERENCES permissions(id) ON DELETE RESTRICT,
      PRIMARY KEY(role_id, permission_id)
    )''',
    '''CREATE TABLE audit_logs (
      id TEXT PRIMARY KEY, branch_id TEXT REFERENCES branches(id) ON DELETE RESTRICT,
      actor_id TEXT REFERENCES users(id) ON DELETE RESTRICT, action TEXT NOT NULL,
      entity_type TEXT NOT NULL, entity_id TEXT NOT NULL, reason TEXT,
      details_json TEXT, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE categories (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0, is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE menu_items (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      category_id TEXT REFERENCES categories(id) ON DELETE RESTRICT,
      kitchen_department_id TEXT REFERENCES kitchen_departments(id) ON DELETE SET NULL, name TEXT NOT NULL,
      description TEXT, image_path TEXT, is_available INTEGER NOT NULL DEFAULT 1, prep_time_minutes INTEGER NOT NULL DEFAULT 15
    )''',
    '''CREATE TABLE item_variants (
      id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
      name TEXT NOT NULL, price_minor INTEGER NOT NULL CHECK(price_minor >= 0),
      is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE modifier_groups (
      id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
      name TEXT NOT NULL, min_select INTEGER NOT NULL DEFAULT 0,
      max_select INTEGER NOT NULL DEFAULT 1, CHECK(max_select >= min_select)
    )''',
    '''CREATE TABLE modifiers (
      id TEXT PRIMARY KEY, group_id TEXT NOT NULL REFERENCES modifier_groups(id) ON DELETE CASCADE,
      name TEXT NOT NULL, price_delta_minor INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE item_prices (
      id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
      channel TEXT NOT NULL, price_minor INTEGER NOT NULL CHECK(price_minor >= 0),
      effective_from TEXT NOT NULL
    )''',
    '''CREATE TABLE halls (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
      table_count INTEGER NOT NULL DEFAULT 0 CHECK(table_count >= 0)
    )''',
    '''CREATE TABLE dining_tables (
      id TEXT PRIMARY KEY, hall_id TEXT NOT NULL REFERENCES halls(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, capacity INTEGER NOT NULL DEFAULT 4 CHECK(capacity > 0),
      shape TEXT NOT NULL DEFAULT 'rectangle', x REAL NOT NULL DEFAULT 0,
      y REAL NOT NULL DEFAULT 0, width REAL NOT NULL DEFAULT 100,
      height REAL NOT NULL DEFAULT 70, rotation REAL NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'free', is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE order_takers (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      user_id TEXT REFERENCES users(id) ON DELETE RESTRICT, display_name TEXT NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE customers (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, phone TEXT, notes TEXT, loyalty_points INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE kitchen_departments (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, printer_profile_id TEXT
    )''',
    '''CREATE TABLE orders (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      order_no INTEGER NOT NULL, order_type TEXT NOT NULL, table_id TEXT REFERENCES dining_tables(id) ON DELETE RESTRICT,
      customer_id TEXT REFERENCES customers(id) ON DELETE RESTRICT,
      order_taker_id TEXT REFERENCES order_takers(id) ON DELETE RESTRICT,
      created_by TEXT REFERENCES users(id) ON DELETE RESTRICT,
      status TEXT NOT NULL DEFAULT 'open', source TEXT NOT NULL DEFAULT 'pos', opened_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      UNIQUE(branch_id, order_no)
    )''',
    '''CREATE TABLE order_items (
      id TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
      menu_item_id TEXT REFERENCES menu_items(id) ON DELETE RESTRICT,
      item_name_snapshot TEXT NOT NULL, variant_name_snapshot TEXT,
      qty_milli INTEGER NOT NULL CHECK(qty_milli > 0),
      unit_price_minor INTEGER NOT NULL CHECK(unit_price_minor >= 0),
      discount_minor INTEGER NOT NULL DEFAULT 0 CHECK(discount_minor >= 0),
      tax_minor INTEGER NOT NULL DEFAULT 0 CHECK(tax_minor >= 0),
      notes TEXT, status TEXT NOT NULL DEFAULT 'new', prep_time_minutes INTEGER NOT NULL DEFAULT 15,
      added_at TEXT NOT NULL, added_by TEXT REFERENCES users(id) ON DELETE RESTRICT
    )''',
    '''CREATE TABLE order_item_modifiers (
      id TEXT PRIMARY KEY, order_item_id TEXT NOT NULL REFERENCES order_items(id) ON DELETE RESTRICT,
      modifier_name_snapshot TEXT NOT NULL, price_delta_minor INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE kot_tickets (
      id TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
      ticket_no INTEGER NOT NULL, department_id TEXT REFERENCES kitchen_departments(id) ON DELETE RESTRICT,
      status TEXT NOT NULL DEFAULT 'pending', created_at TEXT NOT NULL, sent_at TEXT,
      UNIQUE(department_id, ticket_no)
    )''',
    '''CREATE TABLE kot_items (
      id TEXT PRIMARY KEY, kot_ticket_id TEXT NOT NULL REFERENCES kot_tickets(id) ON DELETE RESTRICT,
      order_item_id TEXT NOT NULL REFERENCES order_items(id) ON DELETE RESTRICT,
      qty_milli INTEGER NOT NULL CHECK(qty_milli > 0), status TEXT NOT NULL DEFAULT 'pending', notes TEXT
    )''',
    '''CREATE TABLE cash_drawers (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE shifts (
      id TEXT PRIMARY KEY, drawer_id TEXT NOT NULL REFERENCES cash_drawers(id) ON DELETE RESTRICT,
      cashier_id TEXT NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
      opened_at TEXT NOT NULL, opening_cash_minor INTEGER NOT NULL CHECK(opening_cash_minor >= 0),
      closed_at TEXT, expected_cash_minor INTEGER, counted_cash_minor INTEGER,
      difference_minor INTEGER, status TEXT NOT NULL DEFAULT 'open',
      close_reason TEXT, approved_by TEXT REFERENCES users(id) ON DELETE RESTRICT
    )''',
    '''CREATE TABLE bills (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
      bill_no INTEGER NOT NULL, subtotal_minor INTEGER NOT NULL, discount_minor INTEGER NOT NULL DEFAULT 0,
      tax_minor INTEGER NOT NULL DEFAULT 0, service_charge_minor INTEGER NOT NULL DEFAULT 0,
      total_minor INTEGER NOT NULL CHECK(total_minor >= 0), status TEXT NOT NULL DEFAULT 'draft',
      created_at TEXT NOT NULL, posted_at TEXT, UNIQUE(branch_id, bill_no)
    )''',
    '''CREATE TABLE bill_items (
      id TEXT PRIMARY KEY, bill_id TEXT NOT NULL REFERENCES bills(id) ON DELETE RESTRICT,
      order_item_id TEXT REFERENCES order_items(id) ON DELETE RESTRICT,
      item_name_snapshot TEXT NOT NULL, qty_milli INTEGER NOT NULL,
      unit_price_minor INTEGER NOT NULL, line_total_minor INTEGER NOT NULL
    )''',
    '''CREATE TABLE bill_orders (
      id TEXT PRIMARY KEY, bill_id TEXT NOT NULL REFERENCES bills(id) ON DELETE RESTRICT,
      order_id TEXT NOT NULL REFERENCES orders(id) ON DELETE RESTRICT,
      UNIQUE(bill_id, order_id), UNIQUE(order_id)
    )''',
    '''CREATE TABLE payments (
      id TEXT PRIMARY KEY, bill_id TEXT NOT NULL REFERENCES bills(id) ON DELETE RESTRICT,
      shift_id TEXT REFERENCES shifts(id) ON DELETE RESTRICT, method TEXT NOT NULL,
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), reference TEXT,
      status TEXT NOT NULL DEFAULT 'captured', received_at TEXT NOT NULL
    )''',
    '''CREATE TABLE refunds (
      id TEXT PRIMARY KEY, bill_id TEXT NOT NULL REFERENCES bills(id) ON DELETE RESTRICT,
      payment_id TEXT REFERENCES payments(id) ON DELETE RESTRICT,
      shift_id TEXT REFERENCES shifts(id) ON DELETE RESTRICT,
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), reason TEXT NOT NULL,
      approved_by TEXT REFERENCES users(id) ON DELETE RESTRICT, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE bill_adjustments (
      id TEXT PRIMARY KEY, bill_id TEXT NOT NULL REFERENCES bills(id) ON DELETE RESTRICT,
      type TEXT NOT NULL, amount_minor INTEGER NOT NULL, reason TEXT NOT NULL,
      approved_by TEXT REFERENCES users(id) ON DELETE RESTRICT, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE cash_transactions (
      id TEXT PRIMARY KEY, drawer_id TEXT NOT NULL REFERENCES cash_drawers(id) ON DELETE RESTRICT,
      shift_id TEXT NOT NULL REFERENCES shifts(id) ON DELETE RESTRICT,
      type TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      payment_method TEXT NOT NULL DEFAULT 'cash', reference_type TEXT, reference_id TEXT,
      reason TEXT, actor_id TEXT REFERENCES users(id) ON DELETE RESTRICT, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE expense_categories (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL
    )''',
    '''CREATE TABLE expenses (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      shift_id TEXT REFERENCES shifts(id) ON DELETE RESTRICT,
      category_id TEXT REFERENCES expense_categories(id) ON DELETE RESTRICT,
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), payment_method TEXT NOT NULL,
      description TEXT, receipt_path TEXT,
      actor_id TEXT REFERENCES users(id) ON DELETE RESTRICT, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE ingredients (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, unit TEXT NOT NULL, reorder_level_milli INTEGER NOT NULL DEFAULT 0,
      current_stock_milli INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE recipes (
      id TEXT PRIMARY KEY, menu_item_id TEXT NOT NULL REFERENCES menu_items(id) ON DELETE RESTRICT,
      version INTEGER NOT NULL, is_active INTEGER NOT NULL DEFAULT 1
    )''',
    '''CREATE TABLE recipe_lines (
      id TEXT PRIMARY KEY, recipe_id TEXT NOT NULL REFERENCES recipes(id) ON DELETE RESTRICT,
      ingredient_id TEXT NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
      quantity_milli INTEGER NOT NULL CHECK(quantity_milli > 0)
    )''',
    '''CREATE TABLE stock_movements (
      id TEXT PRIMARY KEY, ingredient_id TEXT NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
      movement_type TEXT NOT NULL, quantity_milli INTEGER NOT NULL, unit_cost_minor INTEGER NOT NULL DEFAULT 0,
      reference_type TEXT, reference_id TEXT, actor_id TEXT REFERENCES users(id) ON DELETE RESTRICT,
      created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE suppliers (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      name TEXT NOT NULL, phone TEXT, notes TEXT
    )''',
    '''CREATE TABLE purchase_orders (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      supplier_id TEXT REFERENCES suppliers(id) ON DELETE RESTRICT,
      status TEXT NOT NULL DEFAULT 'draft', total_minor INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE purchase_lines (
      id TEXT PRIMARY KEY, purchase_order_id TEXT NOT NULL REFERENCES purchase_orders(id) ON DELETE RESTRICT,
      ingredient_id TEXT NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
      quantity_milli INTEGER NOT NULL CHECK(quantity_milli > 0), unit_cost_minor INTEGER NOT NULL
    )''',
    '''CREATE TABLE loyalty_transactions (
      id TEXT PRIMARY KEY, customer_id TEXT NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
      bill_id TEXT REFERENCES bills(id) ON DELETE RESTRICT, points_delta INTEGER NOT NULL,
      reason TEXT NOT NULL, created_at TEXT NOT NULL
    )''',
    '''CREATE TABLE devices (
      id TEXT PRIMARY KEY, branch_id TEXT NOT NULL REFERENCES branches(id) ON DELETE RESTRICT,
      device_name TEXT NOT NULL, device_role TEXT NOT NULL, last_seen_at TEXT
    )''',
    '''CREATE TABLE sync_outbox (
      id TEXT PRIMARY KEY, device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE RESTRICT,
      event_uuid TEXT NOT NULL UNIQUE, aggregate_type TEXT NOT NULL, aggregate_id TEXT NOT NULL,
      payload_json TEXT NOT NULL, created_at TEXT NOT NULL, synced_at TEXT, retry_count INTEGER NOT NULL DEFAULT 0
    )''',
    '''CREATE TABLE sync_inbox (
      id TEXT PRIMARY KEY, event_uuid TEXT NOT NULL UNIQUE, source_device_id TEXT NOT NULL,
      received_at TEXT NOT NULL, result TEXT NOT NULL,
      payload_json TEXT, aggregate_type TEXT, aggregate_id TEXT
    )''',
    '''CREATE TABLE sync_conflicts (
      id TEXT PRIMARY KEY, event_uuid TEXT NOT NULL, aggregate_type TEXT NOT NULL,
      aggregate_id TEXT NOT NULL, local_payload TEXT NOT NULL, remote_payload TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'open', resolved_at TEXT
    )''',
    '''CREATE TABLE backup_history (
      id TEXT PRIMARY KEY, file_path TEXT NOT NULL, schema_version INTEGER NOT NULL,
      created_at TEXT NOT NULL, checksum TEXT NOT NULL, status TEXT NOT NULL
    )''',
    _printerProfilesTable,
    'CREATE INDEX idx_orders_branch_status ON orders(branch_id, status)',
    'CREATE INDEX idx_orders_opened_at ON orders(opened_at)',
    'CREATE INDEX idx_order_items_order ON order_items(order_id)',
    'CREATE INDEX idx_bills_branch_posted ON bills(branch_id, posted_at)',
    'CREATE INDEX idx_payments_shift ON payments(shift_id)',
    'CREATE INDEX idx_cash_tx_shift ON cash_transactions(shift_id, created_at)',
    'CREATE INDEX idx_kot_order_status ON kot_tickets(order_id, status)',
    'CREATE INDEX idx_audit_entity ON audit_logs(entity_type, entity_id, created_at)',
    'CREATE INDEX idx_stock_ingredient ON stock_movements(ingredient_id, created_at)',
  ];
}
