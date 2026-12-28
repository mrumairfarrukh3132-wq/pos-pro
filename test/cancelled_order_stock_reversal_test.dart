import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/billing/billing_repository.dart';
import 'package:pos_pro/features/menu/menu_repository.dart';

void main() {
  late Directory directory;
  late Database raw;
  late PosDatabase database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('pos-pro-cancel-stock-');
    raw = await openDatabase(
      '\${directory.path}/cancel.db',
      version: PosDatabase.schemaVersion,
      onCreate: (db, version) => PosDatabase.createSchemaForTesting(db),
    );
    database = PosDatabase.forTesting(raw);

    final now = DateTime.now().toUtc().toIso8601String();
    await raw.insert('businesses', {
      'id': 'business-1', 'name': 'Test', 'currency_code': 'PKR',
      'locale': 'en_PK', 'created_at': now,
    });
    await raw.insert('branches', {
      'id': 'branch-1', 'business_id': 'business-1',
      'name': 'Main', 'code': 'MAIN', 'is_active': 1,
    });
    await raw.insert('users', {
      'id': 'cashier-1', 'branch_id': 'branch-1', 'display_name': 'Cashier',
      'username': 'cashier', 'pin_hash': 'unused', 'is_active': 1, 'created_at': now,
    });
    await raw.insert('roles', {'id': 'cashier-role', 'name': 'Cashier'});
    for (final code in ['sales.create', 'sales.cancel']) {
      await raw.insert('permissions', {
        'id': code, 'code': code, 'description': code,
      });
      await raw.insert('role_permissions', {
        'role_id': 'cashier-role', 'permission_id': code,
      });
    }
    await raw.insert('user_roles', {
      'user_id': 'cashier-1', 'role_id': 'cashier-role',
    });
    await raw.insert('cash_drawers', {
      'id': 'drawer-1', 'branch_id': 'branch-1',
      'name': 'Main', 'is_active': 1,
    });
    await raw.insert('shifts', {
      'id': 'shift-1', 'drawer_id': 'drawer-1', 'cashier_id': 'cashier-1',
      'opened_at': now, 'opening_cash_minor': 0, 'status': 'open',
    });
    await raw.insert('devices', {
      'id': 'device-1', 'branch_id': 'branch-1',
      'device_name': 'This device', 'device_role': 'pos',
      'last_seen_at': now,
    });
    await raw.insert('kitchen_departments', {
      'id': 'kitchen-1', 'branch_id': 'branch-1', 'name': 'Kitchen',
    });
    await raw.insert('menu_items', {
      'id': 'item-1', 'branch_id': 'branch-1', 'name': 'Burger',
      'description': '', 'is_available': 1, 'prep_time_minutes': 15,
      'kitchen_department_id': 'kitchen-1',
    });
    await raw.insert('ingredients', {
      'id': 'ingredient-1', 'branch_id': 'branch-1', 'name': 'Bun',
      'unit': 'piece', 'reorder_level_milli': 0,
      'current_stock_milli': 5000,
    });
    await raw.insert('recipes', {
      'id': 'recipe-1', 'menu_item_id': 'item-1',
      'version': 1, 'is_active': 1,
    });
    await raw.insert('recipe_lines', {
      'id': 'recipe-line-1', 'recipe_id': 'recipe-1',
      'ingredient_id': 'ingredient-1', 'quantity_milli': 1000,
    });
  });

  tearDown(() async {
    await database.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('cancelling an unpaid order reverses recipe stock and syncs the reversal', () async {
    const item = MenuItem(
      id: 'item-1',
      name: 'Burger',
      categoryId: '',
      description: '',
      available: true,
      channelPrices: {'takeaway': 5000},
      variants: [],
      addons: [],
      kitchenDepartmentId: 'kitchen-1',
    );
    final billing = BillingRepository(database);
    final result = await billing.checkout(
      branchId: 'branch-1',
      cart: [CartLine(item: item, unitPriceMinor: 5000, quantity: 2)],
      orderType: 'takeaway',
      payments: const [],
      discountMinor: 0,
      taxMinor: 0,
      serviceChargeMinor: 0,
      shiftId: 'shift-1',
      cashierUserId: 'cashier-1',
    );

    expect((await raw.query('ingredients')).single['current_stock_milli'], 3000);
    expect((await raw.query('stock_movements')).single['quantity_milli'], -2000);

    await billing.cancelOpenOrder(
      branchId: 'branch-1',
      orderId: result.orderId,
      userId: 'cashier-1',
      reason: 'Customer cancelled before payment',
    );

    expect((await raw.query('ingredients')).single['current_stock_milli'], 5000);
    final movements = await raw.query('stock_movements', orderBy: 'created_at, rowid');
    expect(movements, hasLength(2));
    expect(movements.last['movement_type'], 'sale_cancellation_reversal');
    expect(movements.last['quantity_milli'], 2000);
    expect((await raw.query('bills')).single['status'], 'cancelled');
    expect((await raw.query('orders')).single['status'], 'cancelled');
    final outbox = await raw.query('sync_outbox', orderBy: 'created_at, rowid');
    expect(outbox, hasLength(2));
    expect((outbox.last['payload_json'] as String), contains('sale_cancellation_reversal'));
  });
}
