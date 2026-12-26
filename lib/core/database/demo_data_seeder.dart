import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../../features/security/security_repository.dart';

/// Inserts clearly-labelled sample records only into a genuinely empty branch.
/// Existing restaurant data is never overwritten or mixed with demo records.
class DemoDataSeeder {
  static const _uuid = Uuid();

  static Future<void> seedIfEmpty(PosDatabase database, String branchId) async {
    final db = database.raw;
    final marker = await db.query(
      'app_settings',
      where: 'branch_id = ? AND setting_key = ?',
      whereArgs: [branchId, 'demo_data_seeded_v1'],
      limit: 1,
    );
    if (marker.isNotEmpty) return;

    final counts = await Future.wait([
      db.rawQuery('SELECT COUNT(*) AS n FROM categories WHERE branch_id = ?', [branchId]),
      db.rawQuery('SELECT COUNT(*) AS n FROM customers WHERE branch_id = ?', [branchId]),
      db.rawQuery('SELECT COUNT(*) AS n FROM orders WHERE branch_id = ?', [branchId]),
      db.rawQuery('SELECT COUNT(*) AS n FROM menu_items WHERE branch_id = ?', [branchId]),
    ]);
    final hasRealData = counts.any((rows) => (rows.first['n'] as int) > 0);
    final now = DateTime.now().toUtc().toIso8601String();
    if (hasRealData) {
      await db.insert('app_settings', {
        'id': _uuid.v4(),
        'branch_id': branchId,
        'setting_key': 'demo_data_seeded_v1',
        'setting_value': 'skipped_existing_data',
        'updated_at': now,
      });
      return;
    }

    final ids = List<String>.generate(80, (_) => _uuid.v4());
    await database.transaction((txn) async {
      final categoryIds = ids.sublist(0, 5);
      final departmentIds = ids.sublist(5, 8);
      final itemIds = ids.sublist(8, 16);
      final customerIds = ids.sublist(16, 20);
      final takerIds = ids.sublist(20, 23);
      final hallIds = ids.sublist(23, 25);
      final tableIds = ids.sublist(25, 33);
      final ingredientIds = ids.sublist(33, 41);
      final recipeIds = ids.sublist(41, 49);
      final supplierIds = ids.sublist(49, 52);
      final orderIds = ids.sublist(52, 55);
      final orderItemIds = ids.sublist(55, 58);
      final kotIds = ids.sublist(58, 61);
      final billId = ids[61];
      final expenseCategoryId = ids[62];
      final expenseId = ids[63];
      final purchaseId = ids[64];
      final demoWaiterUserId = ids[65];
      final demoWaiter2UserId = ids[66];
      final demoWaiter3UserId = ids[67];
      final demoKitchenUserId = ids[68];
      final demoCashierUserId = ids[69];
      final demoOwnerUserId = ids[70];

      const categoryNames = ['Sajji & BBQ', 'Karahi', 'Fast Food', 'Rice & Biryani', 'Drinks'];
      for (var i = 0; i < categoryNames.length; i++) {
        await txn.insert('categories', {
          'id': categoryIds[i], 'branch_id': branchId,
          'name': 'DEMO • ${categoryNames[i]}', 'sort_order': i, 'is_active': 1,
        });
      }

      const departmentNames = ['Main Kitchen', 'BBQ Station', 'Drinks Counter'];
      for (var i = 0; i < departmentNames.length; i++) {
        await txn.insert('kitchen_departments', {
          'id': departmentIds[i], 'branch_id': branchId,
          'name': 'DEMO • ${departmentNames[i]}',
        });
      }

      const menu = <({String name, String description, int category, int department, int price})>[
        (name: 'Chicken Sajji (Full)', description: 'Whole roasted chicken with house spices', category: 0, department: 1, price: 185000),
        (name: 'Chicken Sajji (Half)', description: 'Half roasted chicken with house spices', category: 0, department: 1, price: 95000),
        (name: 'Chicken Karahi', description: 'Traditional tomato and ginger karahi', category: 1, department: 0, price: 145000),
        (name: 'Mutton Karahi', description: 'Traditional mutton karahi', category: 1, department: 0, price: 265000),
        (name: 'Zinger Burger', description: 'Crispy chicken burger', category: 2, department: 0, price: 65000),
        (name: 'Chicken Biryani', description: 'Fragrant basmati rice and chicken', category: 3, department: 0, price: 48000),
        (name: 'Fresh Lime', description: 'Fresh lemon drink', category: 4, department: 2, price: 18000),
        (name: 'Mineral Water', description: 'Chilled bottled water', category: 4, department: 2, price: 10000),
      ];
      for (var i = 0; i < menu.length; i++) {
        final item = menu[i];
        await txn.insert('menu_items', {
          'id': itemIds[i], 'branch_id': branchId,
          'category_id': categoryIds[item.category],
          'kitchen_department_id': departmentIds[item.department],
          'name': 'DEMO • ${item.name}', 'description': item.description,
          'is_available': 1,
        });
        for (final channel in ['dine_in', 'takeaway', 'delivery']) {
          final surcharge = channel == 'delivery' ? 5000 : 0;
          await txn.insert('item_prices', {
            'id': _uuid.v4(), 'item_id': itemIds[i], 'channel': channel,
            'price_minor': item.price + surcharge, 'effective_from': now,
          });
        }
        await txn.insert('item_variants', {
          'id': _uuid.v4(), 'item_id': itemIds[i],
          'name': 'Regular', 'price_minor': item.price, 'is_active': 1,
        });
      }

      await txn.insert('item_variants', {
        'id': _uuid.v4(), 'item_id': itemIds[0],
        'name': 'Full', 'price_minor': 185000, 'is_active': 1,
      });
      await txn.insert('item_variants', {
        'id': _uuid.v4(), 'item_id': itemIds[0],
        'name': 'Half', 'price_minor': 95000, 'is_active': 1,
      });

      for (var i = 0; i < customerIds.length; i++) {
        await txn.insert('customers', {
          'id': customerIds[i], 'branch_id': branchId,
          'name': ['DEMO • Ahmed Khan', 'DEMO • Ayesha Malik', 'DEMO • Bilal Ahmed', 'DEMO • Sara Ali'][i],
          'phone': ['03000000001', '03000000002', '03000000003', '03000000004'][i],
          'notes': 'Sample customer record — safe to edit or delete.',
          'loyalty_points': i * 25,
        });
      }

      final roleRows = await txn.query('roles');
      String roleId(String name) => roleRows.firstWhere((row) => row['name'] == name)['id'] as String;
      final demoUsers = [
        (id: demoOwnerUserId, name: 'DEMO • Owner', pin: '0000', role: roleId('Owner')),
        (id: demoWaiterUserId, name: 'DEMO • Ali (Waiter)', pin: '1111', role: roleId('Order Taker')),
        (id: demoWaiter2UserId, name: 'DEMO • Sara (Waiter)', pin: '1112', role: roleId('Order Taker')),
        (id: demoWaiter3UserId, name: 'DEMO • Bilal (Waiter)', pin: '1113', role: roleId('Order Taker')),
        (id: demoKitchenUserId, name: 'DEMO • Kitchen Staff', pin: '2222', role: roleId('Kitchen')),
        (id: demoCashierUserId, name: 'DEMO • Sara (Cashier)', pin: '3333', role: roleId('Cashier')),
      ];
      for (final user in demoUsers) {
        await txn.insert('users', {
          'id': user.id, 'branch_id': branchId, 'display_name': user.name,
          'pin_hash': PinHasher.hash(user.pin), 'is_active': 1, 'created_at': now,
        });
        await txn.insert('user_roles', {'user_id': user.id, 'role_id': user.role});
      }
      for (var i = 0; i < takerIds.length; i++) {
        await txn.insert('order_takers', {
          'id': takerIds[i], 'branch_id': branchId,
          'user_id': [demoWaiterUserId, demoWaiter2UserId, demoWaiter3UserId][i],
          'display_name': ['DEMO • Ali (Waiter)', 'DEMO • Sara (Waiter)', 'DEMO • Bilal (Waiter)'][i],
          'is_active': 1,
        });
      }

      for (var i = 0; i < hallIds.length; i++) {
        await txn.insert('halls', {
          'id': hallIds[i], 'branch_id': branchId,
          'name': i == 0 ? 'DEMO • Main Hall' : 'DEMO • Family Hall',
          'sort_order': i,
        });
      }
      for (var i = 0; i < tableIds.length; i++) {
        await txn.insert('dining_tables', {
          'id': tableIds[i], 'hall_id': hallIds[i < 4 ? 0 : 1],
          'name': 'T${i + 1}', 'capacity': i % 2 == 0 ? 4 : 6,
          'shape': i % 3 == 0 ? 'circle' : 'rectangle',
          'x': 30.0 + (i % 4) * 150.0, 'y': 30.0 + (i ~/ 4) * 130.0,
          'width': 110.0, 'height': 75.0, 'rotation': 0.0,
          'status': i == 0 ? 'occupied' : 'free',
        });
      }

      const ingredientNames = ['Chicken', 'Mutton', 'Basmati Rice', 'Cooking Oil', 'Tomatoes', 'Lemons', 'Burger Buns', 'Potatoes'];
      const ingredientUnits = ['g', 'g', 'g', 'ml', 'g', 'piece', 'piece', 'g'];
      for (var i = 0; i < ingredientIds.length; i++) {
        await txn.insert('ingredients', {
          'id': ingredientIds[i], 'branch_id': branchId,
          'name': 'DEMO • ${ingredientNames[i]}', 'unit': ingredientUnits[i],
          'reorder_level_milli': 5000, 'current_stock_milli': 25000 + i * 2500,
        });
        await txn.insert('stock_movements', {
          'id': _uuid.v4(), 'ingredient_id': ingredientIds[i],
          'movement_type': 'opening', 'quantity_milli': 25000 + i * 2500,
          'unit_cost_minor': 100, 'reference_type': 'demo_seed',
          'reference_id': 'DEMO-OPENING-STOCK', 'created_at': now,
        });
      }
      for (var i = 0; i < itemIds.length; i++) {
        await txn.insert('recipes', {
          'id': recipeIds[i], 'menu_item_id': itemIds[i],
          'version': 1, 'is_active': 1,
        });
        await txn.insert('recipe_lines', {
          'id': _uuid.v4(), 'recipe_id': recipeIds[i],
          'ingredient_id': ingredientIds[i % ingredientIds.length],
          'quantity_milli': 1000,
        });
      }

      for (var i = 0; i < supplierIds.length; i++) {
        await txn.insert('suppliers', {
          'id': supplierIds[i], 'branch_id': branchId,
          'name': ['DEMO • Fresh Poultry Supplier', 'DEMO • City Meat Traders', 'DEMO • General Store'][i],
          'phone': '0300000000${i + 5}', 'notes': 'Sample supplier — edit before real use.',
        });
      }
      await txn.insert('purchase_orders', {
        'id': purchaseId, 'branch_id': branchId,
        'supplier_id': supplierIds[0], 'status': 'received',
        'total_minor': 250000, 'created_at': now,
      });
      await txn.insert('purchase_lines', {
        'id': _uuid.v4(), 'purchase_order_id': purchaseId,
        'ingredient_id': ingredientIds[0], 'quantity_milli': 10000,
        'unit_cost_minor': 25000,
      });

      await txn.insert('expense_categories', {
        'id': expenseCategoryId, 'branch_id': branchId, 'name': 'DEMO • Cleaning & supplies',
      });
      await txn.insert('expenses', {
        'id': expenseId, 'branch_id': branchId,
        'category_id': expenseCategoryId, 'amount_minor': 350000,
        'payment_method': 'cash', 'description': 'DEMO • Initial cleaning supplies expense',
        'created_at': now,
      });

      // A live dine-in order with a pending kitchen ticket.
      await txn.insert('orders', {
        'id': orderIds[0], 'branch_id': branchId, 'order_no': 1,
        'order_type': 'dine_in', 'table_id': tableIds[0],
        'customer_id': customerIds[0], 'order_taker_id': takerIds[0],
        'status': 'open', 'opened_at': now, 'updated_at': now,
      });
      await txn.insert('order_items', {
        'id': orderItemIds[0], 'order_id': orderIds[0], 'menu_item_id': itemIds[2],
        'item_name_snapshot': 'DEMO • Chicken Karahi', 'variant_name_snapshot': 'Regular',
        'qty_milli': 1000, 'unit_price_minor': 145000,
        'discount_minor': 0, 'tax_minor': 0, 'notes': 'DEMO • Medium spice',
        'status': 'new', 'added_at': now,
      });
      await txn.insert('kot_tickets', {
        'id': kotIds[0], 'order_id': orderIds[0], 'ticket_no': 1,
        'department_id': departmentIds[0], 'status': 'pending',
        'created_at': now, 'sent_at': now,
      });
      await txn.insert('kot_items', {
        'id': _uuid.v4(), 'kot_ticket_id': kotIds[0],
        'order_item_id': orderItemIds[0], 'qty_milli': 1000,
        'status': 'pending', 'notes': 'DEMO • Medium spice',
      });

      // A cancelled takeaway order and its cancelled KOT remain visible for testing.
      await txn.insert('orders', {
        'id': orderIds[1], 'branch_id': branchId, 'order_no': 2,
        'order_type': 'takeaway', 'customer_id': customerIds[1],
        'order_taker_id': takerIds[1], 'status': 'cancelled',
        'opened_at': now, 'updated_at': now,
      });
      await txn.insert('order_items', {
        'id': orderItemIds[1], 'order_id': orderIds[1], 'menu_item_id': itemIds[4],
        'item_name_snapshot': 'DEMO • Zinger Burger', 'variant_name_snapshot': 'Regular',
        'qty_milli': 1000, 'unit_price_minor': 65000,
        'discount_minor': 0, 'tax_minor': 0, 'notes': 'DEMO • Cancelled sample',
        'status': 'cancelled', 'added_at': now,
      });
      await txn.insert('kot_tickets', {
        'id': kotIds[1], 'order_id': orderIds[1], 'ticket_no': 2,
        'department_id': departmentIds[0], 'status': 'cancelled',
        'created_at': now, 'sent_at': now,
      });
      await txn.insert('kot_items', {
        'id': _uuid.v4(), 'kot_ticket_id': kotIds[1],
        'order_item_id': orderItemIds[1], 'qty_milli': 1000,
        'status': 'cancelled', 'notes': 'DEMO • Cancelled order',
      });

      // A completed order with a posted sample bill and recorded payment.
      await txn.insert('orders', {
        'id': orderIds[2], 'branch_id': branchId, 'order_no': 3,
        'order_type': 'dine_in', 'table_id': tableIds[1],
        'customer_id': customerIds[2], 'order_taker_id': takerIds[2],
        'status': 'completed', 'opened_at': now, 'updated_at': now,
      });
      await txn.insert('order_items', {
        'id': orderItemIds[2], 'order_id': orderIds[2], 'menu_item_id': itemIds[5],
        'item_name_snapshot': 'DEMO • Chicken Biryani', 'variant_name_snapshot': 'Regular',
        'qty_milli': 1000, 'unit_price_minor': 48000,
        'discount_minor': 0, 'tax_minor': 0, 'notes': 'DEMO • Sample completed sale',
        'status': 'served', 'added_at': now,
      });
      await txn.insert('kot_tickets', {
        'id': kotIds[2], 'order_id': orderIds[2], 'ticket_no': 3,
        'department_id': departmentIds[0], 'status': 'completed',
        'created_at': now, 'sent_at': now,
      });
      await txn.insert('kot_items', {
        'id': _uuid.v4(), 'kot_ticket_id': kotIds[2],
        'order_item_id': orderItemIds[2], 'qty_milli': 1000,
        'status': 'served', 'notes': 'DEMO • Completed sample',
      });
      await txn.insert('bills', {
        'id': billId, 'branch_id': branchId, 'order_id': orderIds[2],
        'bill_no': 1, 'subtotal_minor': 48000, 'discount_minor': 0,
        'tax_minor': 0, 'service_charge_minor': 0, 'total_minor': 48000,
        'status': 'posted', 'created_at': now, 'posted_at': now,
      });
      await txn.insert('bill_items', {
        'id': _uuid.v4(), 'bill_id': billId, 'order_item_id': orderItemIds[2],
        'item_name_snapshot': 'DEMO • Chicken Biryani', 'qty_milli': 1000,
        'unit_price_minor': 48000, 'line_total_minor': 48000,
      });
      await txn.insert('payments', {
        'id': _uuid.v4(), 'bill_id': billId, 'method': 'cash',
        'amount_minor': 48000, 'status': 'captured', 'received_at': now,
        'reference': 'DEMO-SAMPLE-PAYMENT',
      });

      await txn.insert('app_settings', {
        'id': _uuid.v4(), 'branch_id': branchId,
        'setting_key': 'demo_data_seeded_v1',
        'setting_value': 'seeded_demo_records',
        'updated_at': now,
      });
    });
  }
}
