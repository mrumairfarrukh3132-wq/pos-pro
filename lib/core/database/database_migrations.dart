import 'package:sqflite/sqflite.dart';

class DatabaseMigrations {
  static const int latestVersion = 9;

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
  }
}
