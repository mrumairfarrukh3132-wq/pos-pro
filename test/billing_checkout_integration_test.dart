import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/billing/billing_repository.dart';
import 'package:pos_pro/features/menu/menu_repository.dart';

void main() {
  late Directory temp;
  late Database raw;
  late PosDatabase database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('pos-pro-checkout-test-');
    raw = await openDatabase('${temp.path}/checkout.db', version: 1,
      onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        await db.execute('CREATE TABLE branches (id TEXT PRIMARY KEY)');
        await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, branch_id TEXT, display_name TEXT, is_active INTEGER NOT NULL DEFAULT 1)');
        await db.execute('CREATE TABLE roles (id TEXT PRIMARY KEY, name TEXT)');
        await db.execute('CREATE TABLE permissions (id TEXT PRIMARY KEY, code TEXT)');
        await db.execute('CREATE TABLE user_roles (user_id TEXT, role_id TEXT)');
        await db.execute('CREATE TABLE role_permissions (role_id TEXT, permission_id TEXT)');
        await db.execute('CREATE TABLE cash_drawers (id TEXT PRIMARY KEY, branch_id TEXT, name TEXT, is_active INTEGER)');
        await db.execute('CREATE TABLE shifts (id TEXT PRIMARY KEY, drawer_id TEXT REFERENCES cash_drawers(id), cashier_id TEXT REFERENCES users(id), opened_at TEXT, opening_cash_minor INTEGER, status TEXT)');
        await db.execute('CREATE TABLE kitchen_departments (id TEXT PRIMARY KEY, branch_id TEXT, name TEXT)');
        await db.execute('CREATE TABLE menu_items (id TEXT PRIMARY KEY, branch_id TEXT, category_id TEXT, kitchen_department_id TEXT REFERENCES kitchen_departments(id), name TEXT, description TEXT, image_path TEXT, is_available INTEGER)');
        await db.execute('CREATE TABLE ingredients (id TEXT PRIMARY KEY, branch_id TEXT, name TEXT, unit TEXT, reorder_level_milli INTEGER, current_stock_milli INTEGER)');
        await db.execute('CREATE TABLE recipes (id TEXT PRIMARY KEY, menu_item_id TEXT REFERENCES menu_items(id), version INTEGER, is_active INTEGER)');
        await db.execute('CREATE TABLE recipe_lines (id TEXT PRIMARY KEY, recipe_id TEXT REFERENCES recipes(id), ingredient_id TEXT REFERENCES ingredients(id), quantity_milli INTEGER)');
        await db.execute("CREATE TABLE orders (id TEXT PRIMARY KEY, branch_id TEXT, order_no INTEGER, order_type TEXT, source TEXT NOT NULL DEFAULT 'pos', table_id TEXT, customer_id TEXT, order_taker_id TEXT, created_by TEXT, status TEXT, opened_at TEXT, updated_at TEXT)");
        await db.execute('CREATE TABLE order_items (id TEXT PRIMARY KEY, order_id TEXT REFERENCES orders(id), menu_item_id TEXT REFERENCES menu_items(id), item_name_snapshot TEXT, variant_name_snapshot TEXT, qty_milli INTEGER, unit_price_minor INTEGER, discount_minor INTEGER, tax_minor INTEGER, notes TEXT, status TEXT, prep_time_minutes INTEGER NOT NULL DEFAULT 15, added_at TEXT, added_by TEXT REFERENCES users(id))');
        await db.execute('CREATE TABLE order_item_modifiers (id TEXT PRIMARY KEY, order_item_id TEXT REFERENCES order_items(id), modifier_name_snapshot TEXT, price_delta_minor INTEGER)');
        await db.execute('CREATE TABLE bills (id TEXT PRIMARY KEY, branch_id TEXT, order_id TEXT REFERENCES orders(id), bill_no INTEGER, subtotal_minor INTEGER, discount_minor INTEGER, tax_minor INTEGER, service_charge_minor INTEGER, total_minor INTEGER, status TEXT, created_at TEXT, posted_at TEXT)');
        await db.execute('CREATE TABLE bill_orders (id TEXT PRIMARY KEY, bill_id TEXT, order_id TEXT)');
        await db.execute('CREATE TABLE bill_items (id TEXT PRIMARY KEY, bill_id TEXT REFERENCES bills(id), order_item_id TEXT REFERENCES order_items(id), item_name_snapshot TEXT, qty_milli INTEGER, unit_price_minor INTEGER, line_total_minor INTEGER)');
        await db.execute('CREATE TABLE bill_adjustments (id TEXT PRIMARY KEY, bill_id TEXT REFERENCES bills(id), type TEXT, amount_minor INTEGER, reason TEXT, approved_by TEXT, created_at TEXT)');
        await db.execute('CREATE TABLE kot_tickets (id TEXT PRIMARY KEY, order_id TEXT REFERENCES orders(id), ticket_no INTEGER, department_id TEXT REFERENCES kitchen_departments(id), status TEXT, created_at TEXT, sent_at TEXT)');
        await db.execute('CREATE TABLE kot_items (id TEXT PRIMARY KEY, kot_ticket_id TEXT REFERENCES kot_tickets(id), order_item_id TEXT REFERENCES order_items(id), qty_milli INTEGER, status TEXT, notes TEXT)');
        await db.execute('CREATE TABLE payments (id TEXT PRIMARY KEY, bill_id TEXT REFERENCES bills(id), shift_id TEXT REFERENCES shifts(id), method TEXT, amount_minor INTEGER, reference TEXT, status TEXT, received_at TEXT)');
        await db.execute('CREATE TABLE stock_movements (id TEXT PRIMARY KEY, ingredient_id TEXT REFERENCES ingredients(id), movement_type TEXT, quantity_milli INTEGER, unit_cost_minor INTEGER, reference_type TEXT, reference_id TEXT, actor_id TEXT, created_at TEXT)');
        await db.execute('CREATE TABLE app_settings (id TEXT PRIMARY KEY, branch_id TEXT, setting_key TEXT, setting_value TEXT, updated_at TEXT)');
        await db.execute('CREATE TABLE devices (id TEXT PRIMARY KEY, branch_id TEXT, device_name TEXT, device_role TEXT, last_seen_at TEXT)');
        await db.execute('CREATE TABLE sync_outbox (id TEXT PRIMARY KEY, device_id TEXT REFERENCES devices(id), event_uuid TEXT UNIQUE, aggregate_type TEXT, aggregate_id TEXT, payload_json TEXT, created_at TEXT, synced_at TEXT, retry_count INTEGER)');
        await db.insert('branches', {'id': 'branch-1'});
        await db.insert('users', {'id': 'cashier-1', 'branch_id': 'branch-1', 'display_name': 'Cashier'});
        await db.insert('roles', {'id': 'cashier-role', 'name': 'Cashier'});
        await db.insert('permissions', {'id': 'sales.create', 'code': 'sales.create'});
        await db.insert('role_permissions', {'role_id': 'cashier-role', 'permission_id': 'sales.create'});
        await db.insert('user_roles', {'user_id': 'cashier-1', 'role_id': 'cashier-role'});
        await db.insert('cash_drawers', {'id': 'drawer-1', 'branch_id': 'branch-1', 'name': 'Main', 'is_active': 1});
        await db.insert('shifts', {'id': 'shift-1', 'drawer_id': 'drawer-1', 'cashier_id': 'cashier-1', 'opened_at': '2026-12-27T10:00:00Z', 'opening_cash_minor': 10000, 'status': 'open'});
        await db.insert('kitchen_departments', {'id': 'kitchen-1', 'branch_id': 'branch-1', 'name': 'Main Kitchen'});
        await db.insert('menu_items', {'id': 'item-1', 'branch_id': 'branch-1', 'name': 'Burger', 'description': '', 'is_available': 1, 'kitchen_department_id': 'kitchen-1'});
        await db.insert('ingredients', {'id': 'ingredient-1', 'branch_id': 'branch-1', 'name': 'Buns', 'unit': 'piece', 'reorder_level_milli': 0, 'current_stock_milli': 5000});
        await db.insert('recipes', {'id': 'recipe-1', 'menu_item_id': 'item-1', 'version': 1, 'is_active': 1});
        await db.insert('recipe_lines', {'id': 'recipe-line-1', 'recipe_id': 'recipe-1', 'ingredient_id': 'ingredient-1', 'quantity_milli': 1000});
      });
    database = PosDatabase.forTesting(raw);
  });

  tearDown(() async {
    await raw.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('checkout reconciles bill, payment, KOT, recipe stock and sync outbox atomically', () async {
    const item = MenuItem(
      id: 'item-1', name: 'Burger', categoryId: 'food', description: '',
      available: true, channelPrices: {'takeaway': 5000}, variants: [], addons: [],
      kitchenDepartmentId: 'kitchen-1',
    );
    final result = await BillingRepository(database).checkout(
      branchId: 'branch-1',
      cart: [CartLine(item: item, unitPriceMinor: 5000, quantity: 2)],
      orderType: 'takeaway',
      payments: [(method: 'cash', amountMinor: 10500)],
      discountMinor: 0,
      taxMinor: 500,
      serviceChargeMinor: 0,
      shiftId: 'shift-1',
      cashierUserId: 'cashier-1',
    );

    expect(result.totalMinor, 10500);
    expect(result.paidMinor, 10500);
    expect(result.status, 'paid');
    expect((await raw.query('bills')).single['total_minor'], 10500);
    expect((await raw.query('payments')).single['amount_minor'], 10500);
    expect((await raw.query('kot_tickets')), hasLength(1));
    expect((await raw.query('kot_items')), hasLength(1));
    expect((await raw.query('ingredients')).single['current_stock_milli'], 3000);
    expect((await raw.query('stock_movements')).single['quantity_milli'], -2000);

    final outbox = (await raw.query('sync_outbox')).single;
    expect(outbox['aggregate_type'], 'order_checkout');
    final payload = jsonDecode(outbox['payload_json']! as String) as Map<String, dynamic>;
    final tables = payload['tables'] as Map<String, dynamic>;
    expect(tables['orders'], hasLength(1));
    expect(tables['bills'], hasLength(1));
    expect(tables['payments'], hasLength(1));
    expect(tables['kot_tickets'], hasLength(1));
    expect(tables['stock_movements'], hasLength(1));
  });

  test('cashier without discount permission cannot apply a discount', () async {
    const item = MenuItem(
      id: 'item-1', name: 'Burger', categoryId: 'food', description: '',
      available: true, channelPrices: {'takeaway': 5000}, variants: [], addons: [],
      kitchenDepartmentId: 'kitchen-1',
    );
    await expectLater(
      BillingRepository(database).checkout(
        branchId: 'branch-1',
        cart: [CartLine(item: item, unitPriceMinor: 5000)],
        orderType: 'takeaway',
        payments: [],
        discountMinor: 100,
        taxMinor: 0,
        serviceChargeMinor: 0,
        shiftId: 'shift-1',
        cashierUserId: 'cashier-1',
      ),
      throwsA(isA<StateError>()),
    );
  });
}
