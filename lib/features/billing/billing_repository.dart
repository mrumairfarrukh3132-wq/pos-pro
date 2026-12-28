import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';
import '../menu/menu_repository.dart';
import '../sync/sync_outbox.dart';

class CartLine {
  CartLine({
    required this.item,
    required this.unitPriceMinor,
    this.variant,
    List<MenuAddon> selectedAddons = const [],
    this.quantity = 1,
  }) : selectedAddons = List.unmodifiable(selectedAddons);

  final MenuItem item;
  final int unitPriceMinor;
  final MenuVariant? variant;
  final List<MenuAddon> selectedAddons;
  int quantity;

  int get modifierTotalMinor =>
      selectedAddons.fold<int>(0, (sum, addon) => sum + addon.priceDeltaMinor);
  int get effectiveUnitPriceMinor => unitPriceMinor + modifierTotalMinor;
  int get lineTotalMinor => effectiveUnitPriceMinor * quantity;
}

class CheckoutResult {
  const CheckoutResult({required this.billId, required this.orderId, required this.billNo, required this.totalMinor, required this.paidMinor, required this.status});
  final String billId, orderId;
  final int billNo, totalMinor, paidMinor;
  final String status;
}

class BillingRepository {
  BillingRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<CheckoutResult> checkout({
    required String branchId,
    required List<CartLine> cart,
    required String orderType,
    String? tableId,
    required List<({String method, int amountMinor})> payments,
    required int discountMinor,
    required int taxMinor,
    required int serviceChargeMinor,
    String? shiftId,
    String? cashierUserId,
    String? customerId,
  }) async {
    if (cart.isEmpty) throw ArgumentError('Cart is empty.');
    if (!['dine_in', 'takeaway', 'delivery'].contains(orderType)) throw ArgumentError('Invalid order type.');
    if (orderType == 'dine_in' && tableId == null) {
      throw ArgumentError('Select a table for dine-in.');
    }
    if (orderType != 'dine_in' && tableId != null) {
      throw ArgumentError('A table can only be selected for dine-in orders.');
    }
    if (shiftId == null || shiftId.trim().isEmpty) {
      throw StateError('Open an active cashier shift before checkout.');
    }
    if (cart.any((line) => line.quantity < 1 || line.quantity > 1000000 ||
        line.unitPriceMinor < 0 || line.unitPriceMinor > 9000000000000000 ||
        line.selectedAddons.any((addon) =>
          addon.priceDeltaMinor < 0 || addon.priceDeltaMinor > 9000000000000000))) {
      throw ArgumentError('Cart contains an invalid quantity or price.');
    }
    if (payments.any((payment) => payment.amountMinor < 0)) {
      throw ArgumentError('Payment cannot be negative.');
    }
    final subtotalBig = cart.fold<BigInt>(
      BigInt.zero,
      (sum, line) => sum +
          (BigInt.from(line.unitPriceMinor) +
              line.selectedAddons.fold<BigInt>(
                BigInt.zero,
                (addonSum, addon) => addonSum + BigInt.from(addon.priceDeltaMinor),
              )) *
              BigInt.from(line.quantity),
    );
    if (subtotalBig > BigInt.from(9000000000000000)) {
      throw ArgumentError('Cart total exceeds the supported amount range.');
    }
    final subtotal = subtotalBig.toInt();
    if (discountMinor < 0 || discountMinor > subtotal || taxMinor < 0 || serviceChargeMinor < 0) throw ArgumentError('Invalid bill adjustments.');
    final totalBig = BigInt.from(subtotal) - BigInt.from(discountMinor) +
        BigInt.from(taxMinor) + BigInt.from(serviceChargeMinor);
    if (totalBig < BigInt.zero || totalBig > BigInt.from(9000000000000000)) {
      throw ArgumentError('Bill total exceeds the supported amount range.');
    }
    final total = totalBig.toInt();
    final paymentBig = payments.fold<BigInt>(
      BigInt.zero, (sum, payment) => sum + BigInt.from(payment.amountMinor));
    if (paymentBig > BigInt.from(total)) {
      throw ArgumentError('Payments cannot exceed bill total.');
    }
    final paymentMinor = paymentBig.toInt();
    if (payments.any((payment) => payment.amountMinor > 0 && payment.method.trim().isEmpty)) {
      throw ArgumentError('Select a method for every payment.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final orderId = _uuid.v4();
    final billId = _uuid.v4();
    return database.transaction((txn) async {
      final actorRows = cashierUserId == null ? <Map<String, Object?>>[] : await txn.rawQuery("""
        SELECT u.id FROM users u
        WHERE u.id=? AND u.branch_id=? AND u.is_active=1
          AND EXISTS (
            SELECT 1 FROM user_roles ur JOIN role_permissions rp ON rp.role_id=ur.role_id
            JOIN permissions p ON p.id=rp.permission_id
            WHERE ur.user_id=u.id AND p.code='sales.create'
          )
        LIMIT 1
      """, [cashierUserId, branchId]);
      if (actorRows.isEmpty) throw StateError('Aapko cashier checkout ki permission nahi hai.');
      if (discountMinor > 0) {
        final discountRows = await txn.rawQuery("""
          SELECT 1 FROM user_roles ur JOIN role_permissions rp ON rp.role_id=ur.role_id
          JOIN permissions p ON p.id=rp.permission_id
          WHERE ur.user_id=? AND p.code='sales.discount' LIMIT 1
        """, [cashierUserId]);
        if (discountRows.isEmpty) throw StateError('Aapko discount dene ki permission nahi hai.');
      }
      final shiftRows = await txn.rawQuery('''
        SELECT s.id FROM shifts s
        JOIN cash_drawers d ON d.id = s.drawer_id
        WHERE s.id = ? AND d.branch_id = ? AND d.is_active = 1 AND s.status = 'open'
          AND (? IS NULL OR s.cashier_id = ?)
        LIMIT 1
      ''', [shiftId, branchId, cashierUserId, cashierUserId]);
      if (shiftRows.isEmpty) throw StateError('Selected cashier shift is not open for this branch.');
      if (customerId != null) {
        final customers = await txn.query('customers',
          where: 'id = ? AND branch_id = ?', whereArgs: [customerId, branchId], limit: 1);
        if (customers.isEmpty) throw StateError('Selected customer was not found in this branch.');
      }
      if (tableId != null) {
        final tables = await txn.rawQuery('''
          SELECT t.id FROM dining_tables t
          JOIN halls h ON h.id = t.hall_id
          WHERE t.id = ? AND h.branch_id = ? AND t.status = 'free'
          LIMIT 1
        ''', [tableId, branchId]);
        if (tables.isEmpty) throw StateError('Selected table is not free or does not belong to this branch.');
      }
      final orderRows = await txn.rawQuery(
        'SELECT COALESCE(MAX(order_no), 0) + 1 AS next_no FROM orders WHERE branch_id = ?', [branchId]);
      final billRows = await txn.rawQuery(
        'SELECT COALESCE(MAX(bill_no), 0) + 1 AS next_no FROM bills WHERE branch_id = ?', [branchId]);
      final orderNo = orderRows.first['next_no']! as int;
      final billNo = billRows.first['next_no']! as int;
      await txn.insert('orders', {
        'id': orderId, 'branch_id': branchId, 'order_no': orderNo,
        'order_type': orderType, 'source': 'pos', 'table_id': tableId, 'customer_id': customerId, 'created_by': cashierUserId, 'status': 'open',
        'opened_at': now, 'updated_at': now,
      });
      final status = paymentMinor == 0 ? 'unpaid' : paymentMinor == total ? 'paid' : 'partial';
      await txn.insert('bills', {
        'id': billId, 'branch_id': branchId, 'order_id': orderId,
        'bill_no': billNo, 'subtotal_minor': subtotal, 'discount_minor': discountMinor,
        'tax_minor': taxMinor, 'service_charge_minor': serviceChargeMinor, 'total_minor': total,
        'status': status, 'created_at': now, 'posted_at': now,
      });
      await txn.insert('bill_orders', {'id': _uuid.v4(), 'bill_id': billId, 'order_id': orderId});
      for (final adjustment in <({String type, int amount, String reason})>[
        if (discountMinor > 0) (type: 'discount', amount: discountMinor, reason: 'Manual checkout discount'),
        if (taxMinor > 0) (type: 'tax', amount: taxMinor, reason: 'Checkout tax'),
        if (serviceChargeMinor > 0) (type: 'service_charge', amount: serviceChargeMinor, reason: 'Checkout service charge'),
      ]) {
        await txn.insert('bill_adjustments', {'id': _uuid.v4(), 'bill_id': billId, 'type': adjustment.type, 'amount_minor': adjustment.amount, 'reason': adjustment.reason, 'created_at': now});
      }
      final departmentRows = await txn.query(
        'kitchen_departments',
        where: 'branch_id = ?',
        whereArgs: [branchId],
        orderBy: 'name',
      );
      if (departmentRows.isEmpty) {
        await txn.insert('kitchen_departments', {
          'id': _uuid.v4(), 'branch_id': branchId, 'name': 'Main Kitchen',
        });
      }
      final availableDepartmentIds = (await txn.query(
        'kitchen_departments', columns: ['id'],
        where: 'branch_id = ?', whereArgs: [branchId],
      )).map((row) => row['id']! as String).toSet();
      final fallbackDepartmentId = availableDepartmentIds.first;
      final kotItemsByDepartment = <String, List<({String orderItemId, int qtyMilli})>>{};
      for (final line in cart) {
        final menuRows = await txn.query(
          'menu_items',
          columns: ['id'],
          where: 'id = ? AND branch_id = ? AND is_available = 1',
          whereArgs: [line.item.id, branchId],
          limit: 1,
        );
        if (menuRows.isEmpty) {
          throw StateError('Selected menu item is unavailable in this branch.');
        }
        if (line.variant != null) {
          final variantRows = await txn.query(
            'item_variants',
            columns: ['id'],
            where: 'id = ? AND item_id = ? AND is_active = 1',
            whereArgs: [line.variant!.id, line.item.id],
            limit: 1,
          );
          if (variantRows.isEmpty) {
            throw StateError('Selected menu variant is no longer available.');
          }
        }
        final lineTotal = line.lineTotalMinor;
        final orderItemId = _uuid.v4();
        await txn.insert('order_items', {
          'id': orderItemId, 'order_id': orderId, 'menu_item_id': line.item.id,
          'item_name_snapshot': line.item.name,
          'variant_name_snapshot': line.variant?.name,
          'qty_milli': line.quantity * 1000,
          'unit_price_minor': line.effectiveUnitPriceMinor, 'discount_minor': 0,
          'tax_minor': 0, 'status': 'new', 'prep_time_minutes': line.item.prepTimeMinutes, 'added_at': now,
        });
        for (final addon in line.selectedAddons) {
          await txn.insert('order_item_modifiers', {
            'id': _uuid.v4(),
            'order_item_id': orderItemId,
            'modifier_name_snapshot': addon.name,
            'price_delta_minor': addon.priceDeltaMinor,
          });
        }
        final requestedDepartment = line.item.kitchenDepartmentId;
        final departmentId = requestedDepartment != null &&
                availableDepartmentIds.contains(requestedDepartment)
            ? requestedDepartment
            : fallbackDepartmentId;
        kotItemsByDepartment.putIfAbsent(departmentId, () => []).add((
          orderItemId: orderItemId,
          qtyMilli: line.quantity * 1000,
        ));
        await txn.insert('bill_items', {
          'id': _uuid.v4(), 'bill_id': billId, 'order_item_id': orderItemId,
          'item_name_snapshot': line.item.name, 'qty_milli': line.quantity * 1000,
          'unit_price_minor': line.effectiveUnitPriceMinor, 'line_total_minor': lineTotal,
        });
        final recipeRows = await txn.query('recipes',
          where: 'menu_item_id = ? AND is_active = 1',
          whereArgs: [line.item.id], limit: 1);
        if (recipeRows.isNotEmpty) {
          final recipeId = recipeRows.first['id']! as String;
          final recipeLines = await txn.query('recipe_lines',
            where: 'recipe_id = ?', whereArgs: [recipeId]);
          for (final recipeLine in recipeLines) {
            final ingredientId = recipeLine['ingredient_id']! as String;
            final requiredQty = (recipeLine['quantity_milli']! as int) * line.quantity;
            final stockRows = await txn.query('ingredients',
              where: 'id = ? AND branch_id = ?', whereArgs: [ingredientId, branchId], limit: 1);
            if (stockRows.isEmpty) {
              throw StateError('Recipe ingredient is missing from this branch.');
            }
            final availableQty = stockRows.first['current_stock_milli']! as int;
            if (availableQty < requiredQty) {
              throw StateError('Insufficient stock for ' + (stockRows.first['name'] as String) +
                '. Available: ' + availableQty.toString() + ', required: ' + requiredQty.toString());
            }
            await txn.update('ingredients',
              {'current_stock_milli': availableQty - requiredQty},
              where: 'id = ?', whereArgs: [ingredientId]);
            await txn.insert('stock_movements', {
              'id': _uuid.v4(), 'ingredient_id': ingredientId,
              'movement_type': 'sale_usage', 'quantity_milli': -requiredQty,
              'unit_cost_minor': 0, 'reference_type': 'bill',
              'reference_id': billId, 'created_at': now,
            });
          }
        }
      }
      for (final entry in kotItemsByDepartment.entries) {
        final ticketRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(ticket_no), 0) + 1 AS next_no FROM kot_tickets WHERE department_id = ?',
          [entry.key],
        );
        final ticketId = _uuid.v4();
        await txn.insert('kot_tickets', {
          'id': ticketId,
          'order_id': orderId,
          'ticket_no': ticketRows.first['next_no']! as int,
          'department_id': entry.key,
          'status': 'pending',
          'created_at': now,
          'sent_at': now,
        });
        for (final kotItem in entry.value) {
          await txn.insert('kot_items', {
            'id': _uuid.v4(),
            'kot_ticket_id': ticketId,
            'order_item_id': kotItem.orderItemId,
            'qty_milli': kotItem.qtyMilli,
            'status': 'pending',
          });
        }
      }
      for (final payment in payments.where((payment) => payment.amountMinor > 0)) {
        await txn.insert('payments', {
          'id': _uuid.v4(), 'bill_id': billId, 'shift_id': shiftId, 'method': payment.method,
          'amount_minor': payment.amountMinor, 'status': 'captured', 'received_at': now,
        });
      }
      String? loyaltyCustomerId;
      if (status == 'paid') {
        final primaryOrder = await txn.query(
          'orders',
          columns: ['customer_id'],
          where: 'id = ? AND branch_id = ?',
          whereArgs: [orderIds.first, branchId],
          limit: 1,
        );
        loyaltyCustomerId = primaryOrder.isEmpty
            ? null : primaryOrder.first['customer_id'] as String?;
        if (loyaltyCustomerId != null) {
          final customerRows = await txn.query(
            'customers',
            where: 'id = ? AND branch_id = ?',
            whereArgs: [loyaltyCustomerId, branchId],
            limit: 1,
          );
          if (customerRows.isEmpty) {
            throw StateError('Order customer does not belong to this branch.');
          }
          final existingPoints = await txn.query(
            'loyalty_transactions',
            columns: ['id'],
            where: 'bill_id = ? AND customer_id = ?',
            whereArgs: [billId, loyaltyCustomerId],
            limit: 1,
          );
          final earnedPoints = total ~/ 10000;
          if (existingPoints.isEmpty && earnedPoints > 0) {
            final current = customerRows.first['loyalty_points']! as int;
            await txn.update(
              'customers',
              {'loyalty_points': current + earnedPoints},
              where: 'id = ? AND branch_id = ?',
              whereArgs: [loyaltyCustomerId, branchId],
            );
            await txn.insert('loyalty_transactions', {
              'id': _uuid.v4(),
              'customer_id': loyaltyCustomerId,
              'bill_id': billId,
              'points_delta': earnedPoints,
              'reason': 'Earned on bill #$billNo',
              'created_at': now,
            });
          }
        }
        await txn.update('orders', {'status': 'completed', 'updated_at': now},
          where: 'id = ?', whereArgs: [orderId]);
        if (tableId != null) {
          final otherOrders = await txn.query('orders',
            where: "table_id = ? AND id != ? AND status = 'open'",
            whereArgs: [tableId, orderId], limit: 1);
          if (otherOrders.isEmpty) {
            await txn.update('dining_tables', {'status': 'free'},
              where: 'id = ?', whereArgs: [tableId]);
          }
        }
      }
      if (customerId != null && status == 'paid') {
        final earnedPoints = total ~/ 10000;
        if (earnedPoints > 0) {
          final customerRows = await txn.query('customers',
            where: 'id = ? AND branch_id = ?', whereArgs: [customerId, branchId], limit: 1);
          if (customerRows.isEmpty) throw StateError('Selected customer was not found.');
          final current = customerRows.first['loyalty_points']! as int;
          await txn.update('customers', {'loyalty_points': current + earnedPoints},
            where: 'id = ? AND branch_id = ?', whereArgs: [customerId, branchId]);
          await txn.insert('loyalty_transactions', {
            'id': _uuid.v4(), 'customer_id': customerId, 'bill_id': billId,
            'points_delta': earnedPoints, 'reason': 'Earned on bill #$billNo',
            'created_at': now,
          });
        }
      }
      if (tableId != null) {
        var tableStatus = 'occupied';
        if (status == 'paid') {
          final otherOpenOrders = await txn.query('orders',
            where: "table_id = ? AND id != ? AND status = 'open'",
            whereArgs: [tableId, orderId], limit: 1);
          tableStatus = otherOpenOrders.isEmpty ? 'free' : 'occupied';
        }
        await txn.update('dining_tables', {'status': tableStatus},
          where: 'id = ?', whereArgs: [tableId]);
      }
      final orderItems = await txn.query('order_items', where: 'order_id = ?', whereArgs: [orderId]);
      final orderItemIds = orderItems.map((row) => row['id']! as String).toList();
      final modifiers = <Map<String, Object?>>[];
      for (final itemId in orderItemIds) {
        modifiers.addAll(await txn.query('order_item_modifiers',
          where: 'order_item_id = ?', whereArgs: [itemId]));
      }
      final tickets = await txn.query('kot_tickets', where: 'order_id = ?', whereArgs: [orderId]);
      final kotItems = <Map<String, Object?>>[];
      for (final ticket in tickets) {
        kotItems.addAll(await txn.query('kot_items',
          where: 'kot_ticket_id = ?', whereArgs: [ticket['id']]));
      }
      final movements = await txn.query('stock_movements',
        where: "reference_type = 'bill' AND reference_id = ?", whereArgs: [billId]);
      final ingredientIds = movements.map((row) => row['ingredient_id'] as String).toSet().toList();
      final ingredients = <Map<String, Object?>>[];
      for (final ingredientId in ingredientIds) {
        ingredients.addAll(await txn.query('ingredients',
          where: 'id = ? AND branch_id = ?', whereArgs: [ingredientId, branchId]));
      }
      final tables = <String, List<Map<String, Object?>>>{
        if (tableId != null) 'halls': await txn.rawQuery('SELECT h.* FROM halls h JOIN dining_tables t ON t.hall_id=h.id WHERE t.id=?', [tableId]),
        if (tableId != null) 'dining_tables': await txn.query('dining_tables',
          where: 'id = ?', whereArgs: [tableId]),
        if (customerId != null) 'customers': await txn.query('customers',
          where: 'id = ? AND branch_id = ?', whereArgs: [customerId, branchId]),
        'orders': await txn.query('orders', where: 'id = ?', whereArgs: [orderId]),
        'order_items': orderItems,
        'order_item_modifiers': modifiers,
        'bills': await txn.query('bills', where: 'id = ?', whereArgs: [billId]),
        'bill_orders': await txn.query('bill_orders', where: 'bill_id = ?', whereArgs: [billId]),
        'bill_items': await txn.query('bill_items', where: 'bill_id = ?', whereArgs: [billId]),
        'bill_adjustments': await txn.query('bill_adjustments', where: 'bill_id = ?', whereArgs: [billId]),
        'payments': await txn.query('payments', where: 'bill_id = ?', whereArgs: [billId]),
        'kot_tickets': tickets,
        'kot_items': kotItems,
        'ingredients': ingredients,
        'stock_movements': movements,
        if (customerId != null) 'loyalty_transactions': await txn.query(
          'loyalty_transactions', where: 'bill_id = ?', whereArgs: [billId]),
      };
      await SyncOutbox.enqueue(txn,
        branchId: branchId, aggregateType: 'order_checkout',
        aggregateId: orderId, tables: tables);
      return CheckoutResult(billId: billId, orderId: orderId, billNo: billNo, totalMinor: total,
        paidMinor: paymentMinor, status: status);
    });
  }

  Future<CheckoutResult> settleOpenOrder({
    required String branchId,
    required String orderId,
    required String shiftId,
    required String userId,
    required List<({String method, int amountMinor})> payments,
    int discountMinor = 0,
  }) async {
    if (discountMinor < 0 || discountMinor > 9000000000000000) throw ArgumentError('Discount invalid hai.');
    if (payments.isEmpty || payments.every((payment) => payment.amountMinor == 0)) {
      throw ArgumentError('Payment amount enter karein.');
    }
    if (payments.any((payment) => payment.amountMinor < 0 || payment.amountMinor > 9000000000000000 || payment.method.trim().isEmpty)) {
      throw ArgumentError('Payment method ya amount invalid hai.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    return database.transaction((txn) async {
      final actorRows = await txn.rawQuery("""
        SELECT u.id FROM users u
        WHERE u.id=? AND u.branch_id=? AND u.is_active=1
          AND EXISTS (
            SELECT 1 FROM user_roles ur
            JOIN role_permissions rp ON rp.role_id=ur.role_id
            JOIN permissions p ON p.id=rp.permission_id
            WHERE ur.user_id=u.id AND p.code='sales.create'
          )
        LIMIT 1
      """, [userId, branchId]);
      if (actorRows.isEmpty) throw StateError('Aapko pending order settle karne ki permission nahi hai.');
      final shiftRows = await txn.rawQuery("""
        SELECT s.id FROM shifts s JOIN cash_drawers d ON d.id=s.drawer_id
        WHERE s.id=? AND s.cashier_id=? AND d.branch_id=? AND d.is_active=1 AND s.status='open'
        LIMIT 1
      """, [shiftId, userId, branchId]);
      if (shiftRows.isEmpty) throw StateError('Cashier shift open nahi hai.');

      final selectedRows = await txn.query('orders',
        where: "id=? AND branch_id=? AND status='open'",
        whereArgs: [orderId, branchId], limit: 1);
      if (selectedRows.isEmpty) throw StateError('Open order nahi mila ya pehle settle ho chuka hai.');
      final selected = selectedRows.first;
      final tableId = selected['table_id'] as String?;
      final openOrders = tableId == null
          ? selectedRows
          : await txn.query('orders',
              where: "branch_id=? AND table_id=? AND status='open'",
              whereArgs: [branchId, tableId], orderBy: 'opened_at ASC');
      final orderIds = openOrders.map((row) => row['id'] as String).toList();
      if (orderIds.isEmpty) throw StateError('Is table par koi pending order nahi hai.');
      final placeholders = List.filled(orderIds.length, '?').join(',');

      final linkedBills = await txn.rawQuery("""
        SELECT DISTINCT b.* FROM bills b
        JOIN bill_orders bo ON bo.bill_id=b.id
        WHERE bo.order_id IN ($placeholders)
        ORDER BY b.created_at DESC LIMIT 1
      """, orderIds);
      late String billId;
      late int billNo;
      late int total;
      final newlyAddedItems = <Map<String, Object?>>[];
      if (linkedBills.isEmpty) {
        final allItems = await txn.rawQuery(
          'SELECT * FROM order_items WHERE order_id IN ($placeholders) ORDER BY added_at',
          orderIds);
        if (allItems.isEmpty) throw StateError('Pending table orders mein items nahi hain.');
        final subtotalBig = allItems.fold<BigInt>(BigInt.zero, (sum, item) =>
          sum + (BigInt.from(item['unit_price_minor'] as int) *
            BigInt.from(item['qty_milli'] as int) ~/ BigInt.from(1000)));
        if (subtotalBig > BigInt.from(9000000000000000)) {
          throw ArgumentError('Order total supported limit se zyada hai.');
        }
        final subtotal = subtotalBig.toInt();
        final nextBill = await txn.rawQuery(
          'SELECT COALESCE(MAX(bill_no),0)+1 AS next_no FROM bills WHERE branch_id=?',
          [branchId]);
        billId = _uuid.v4();
        billNo = nextBill.first['next_no'] as int;
        total = subtotal;
        await txn.insert('bills', {
          'id': billId, 'branch_id': branchId, 'order_id': orderIds.first,
          'bill_no': billNo, 'subtotal_minor': subtotal, 'discount_minor': 0,
          'tax_minor': 0, 'service_charge_minor': 0, 'total_minor': total,
          'status': 'unpaid', 'created_at': now, 'posted_at': now,
        });
        for (final id in orderIds) {
          await txn.insert('bill_orders', {'id': _uuid.v4(), 'bill_id': billId, 'order_id': id});
        }
        newlyAddedItems.addAll(allItems);
      } else {
        final bill = linkedBills.first;
        if (bill['status'] == 'paid') throw StateError('Ye table bill pehle hi paid hai.');
        billId = bill['id'] as String;
        billNo = bill['bill_no'] as int;
        final linkedRows = await txn.query('bill_orders',
          columns: ['order_id'], where: 'bill_id=?', whereArgs: [billId]);
        final linkedIds = linkedRows.map((row) => row['order_id'] as String).toSet();
        final newOrderIds = orderIds.where((id) => !linkedIds.contains(id)).toList();
        if (newOrderIds.isNotEmpty) {
          final newPlaceholders = List.filled(newOrderIds.length, '?').join(',');
          newlyAddedItems.addAll(await txn.rawQuery(
            'SELECT * FROM order_items WHERE order_id IN ($newPlaceholders) ORDER BY added_at',
            newOrderIds));
          for (final id in newOrderIds) {
            await txn.insert('bill_orders', {'id': _uuid.v4(), 'bill_id': billId, 'order_id': id});
          }
        }
        final currentSubtotal = bill['subtotal_minor'] as int;
        final addedSubtotalBig = newlyAddedItems.fold<BigInt>(BigInt.zero, (sum, item) =>
          sum + (BigInt.from(item['unit_price_minor'] as int) *
            BigInt.from(item['qty_milli'] as int) ~/ BigInt.from(1000)));
        final updatedTotal = BigInt.from(bill['total_minor'] as int) + addedSubtotalBig;
        if (updatedTotal > BigInt.from(9000000000000000)) {
          throw ArgumentError('Updated bill total exceeds the supported amount range.');
        }
        final addedSubtotal = addedSubtotalBig.toInt();
        total = updatedTotal.toInt();
        final updatedSubtotal = BigInt.from(currentSubtotal) + addedSubtotalBig;
        if (updatedSubtotal > BigInt.from(9000000000000000)) {
          throw ArgumentError('Updated bill subtotal exceeds the supported amount range.');
        }
        await txn.update('bills', {
          'subtotal_minor': updatedSubtotal.toInt(),
          'total_minor': total,
        }, where: 'id=?', whereArgs: [billId]);
      }

      for (final item in newlyAddedItems) {
        final lineTotal = (BigInt.from(item['unit_price_minor'] as int) *
          BigInt.from(item['qty_milli'] as int) ~/ BigInt.from(1000)).toInt();
        await txn.insert('bill_items', {
          'id': _uuid.v4(), 'bill_id': billId,
          'order_item_id': item['id'], 'item_name_snapshot': item['item_name_snapshot'],
          'qty_milli': item['qty_milli'], 'unit_price_minor': item['unit_price_minor'],
          'line_total_minor': lineTotal,
        });
        final menuItemId = item['menu_item_id'] as String?;
        if (menuItemId == null) continue;
        final recipes = await txn.query('recipes',
          where: 'menu_item_id=? AND is_active=1', whereArgs: [menuItemId], limit: 1);
        if (recipes.isEmpty) continue;
        final recipeLines = await txn.query('recipe_lines',
          where: 'recipe_id=?', whereArgs: [recipes.first['id']]);
        for (final line in recipeLines) {
          final ingredientId = line['ingredient_id'] as String;
          final requiredQtyBig = (BigInt.from(line['quantity_milli'] as int) *
            BigInt.from(item['qty_milli'] as int) + BigInt.from(999)) ~/
            BigInt.from(1000);
          if (requiredQtyBig > BigInt.from(9000000000000000)) {
            throw ArgumentError('Recipe quantity exceeds the supported stock range.');
          }
          final requiredQty = requiredQtyBig.toInt();
          final stock = await txn.query('ingredients',
            where: 'id=? AND branch_id=?', whereArgs: [ingredientId, branchId], limit: 1);
          if (stock.isEmpty || (stock.first['current_stock_milli'] as int) < requiredQty) {
            throw StateError('Recipe stock kam hai. Billing se pehle inventory check karein.');
          }
          await txn.update('ingredients',
            {'current_stock_milli': (stock.first['current_stock_milli'] as int) - requiredQty},
            where: 'id=?', whereArgs: [ingredientId]);
          await txn.insert('stock_movements', {
            'id': _uuid.v4(), 'ingredient_id': ingredientId,
            'movement_type': 'sale_usage', 'quantity_milli': -requiredQty,
            'unit_cost_minor': 0, 'reference_type': 'bill', 'reference_id': billId,
            'created_at': now,
          });
        }
      }

      if (discountMinor > 0) {
        final discountPermission = await txn.rawQuery("""
          SELECT 1 FROM user_roles ur
          JOIN role_permissions rp ON rp.role_id=ur.role_id
          JOIN permissions p ON p.id=rp.permission_id
          WHERE ur.user_id=? AND p.code='sales.discount' LIMIT 1
        """, [userId]);
        if (discountPermission.isEmpty) throw StateError('Aapko discount dene ki permission nahi hai.');
        if (discountMinor >= total) throw ArgumentError('Discount bill total se kam hona chahiye.');
        final billRows = await txn.query('bills', where: 'id=?', whereArgs: [billId], limit: 1);
        final previousDiscount = billRows.first['discount_minor'] as int;
        total -= discountMinor;
        await txn.update('bills', {
          'discount_minor': previousDiscount + discountMinor,
          'total_minor': total,
        }, where: 'id=?', whereArgs: [billId]);
        await txn.insert('bill_adjustments', {
          'id': _uuid.v4(), 'bill_id': billId, 'type': 'discount',
          'amount_minor': discountMinor, 'reason': 'Discount at pending-order settlement',
          'approved_by': userId, 'created_at': now,
        });
      }
      final paidRows = await txn.rawQuery("""
        SELECT COALESCE(SUM(amount_minor),0) AS paid
        FROM payments WHERE bill_id=? AND status='captured'
      """, [billId]);
      final alreadyPaid = paidRows.first['paid'] as int;
      final paymentTotalBig = payments.fold<BigInt>(
        BigInt.zero, (sum, payment) => sum + BigInt.from(payment.amountMinor));
      if (paymentTotalBig <= BigInt.zero ||
          paymentTotalBig > BigInt.from(total - alreadyPaid)) {
        throw ArgumentError('Payment remaining bill se zyada ya zero hai.');
      }
      final paymentTotal = paymentTotalBig.toInt();
      for (final payment in payments.where((payment) => payment.amountMinor > 0)) {
        await txn.insert('payments', {
          'id': _uuid.v4(), 'bill_id': billId, 'shift_id': shiftId,
          'method': payment.method, 'amount_minor': payment.amountMinor,
          'status': 'captured', 'received_at': now,
        });
      }
      final paidNow = alreadyPaid + paymentTotal;
      final status = paidNow >= total ? 'paid' : 'partial';
      await txn.update('bills', {'status': status, 'posted_at': now},
        where: 'id=?', whereArgs: [billId]);
      await txn.update('orders', {'updated_at': now},
        where: 'id IN ($placeholders)', whereArgs: orderIds);
      if (status == 'paid') {
        await txn.update('orders', {'status': 'completed', 'updated_at': now},
          where: 'id IN ($placeholders)', whereArgs: orderIds);
        if (tableId != null) {
          final otherOrders = await txn.query('orders',
            where: "table_id=? AND id NOT IN ($placeholders) AND status='open'",
            whereArgs: [tableId, ...orderIds], limit: 1);
          if (otherOrders.isEmpty) {
            await txn.update('dining_tables', {'status': 'free'},
              where: 'id=?', whereArgs: [tableId]);
          }
        }
      }
      final allItems = await txn.rawQuery(
        'SELECT * FROM order_items WHERE order_id IN ($placeholders) ORDER BY added_at',
        orderIds);
      await SyncOutbox.enqueue(txn,
        branchId: branchId, aggregateType: 'table_order_settlement',
        aggregateId: billId,
        tables: {
          'orders': await txn.query('orders', where: 'id IN ($placeholders)', whereArgs: orderIds),
          'order_items': allItems,
          'bills': await txn.query('bills', where: 'id=?', whereArgs: [billId]),
          'bill_orders': await txn.query('bill_orders', where: 'bill_id=?', whereArgs: [billId]),
          'bill_items': await txn.query('bill_items', where: 'bill_id=?', whereArgs: [billId]),
          'payments': await txn.query('payments', where: 'bill_id=?', whereArgs: [billId]),
          if (tableId != null) 'dining_tables': await txn.query('dining_tables', where: 'id=?', whereArgs: [tableId]),
          'stock_movements': await txn.query('stock_movements',
            where: "reference_type='bill' AND reference_id=?", whereArgs: [billId]),
          'ingredients': await txn.rawQuery('SELECT i.* FROM ingredients i JOIN stock_movements sm ON sm.ingredient_id=i.id WHERE sm.reference_type=? AND sm.reference_id=?', ['bill', billId]),
          if (loyaltyCustomerId != null) 'customers': await txn.query(
            'customers', where: 'id = ? AND branch_id = ?',
            whereArgs: [loyaltyCustomerId, branchId]),
          if (loyaltyCustomerId != null) 'loyalty_transactions': await txn.query(
            'loyalty_transactions', where: 'bill_id = ? AND customer_id = ?',
            whereArgs: [billId, loyaltyCustomerId]),
        });
      return CheckoutResult(
        billId: billId, orderId: orderIds.first, billNo: billNo,
        totalMinor: total, paidMinor: paidNow, status: status);
    });
  }

  Future<void> cancelOpenOrder({
    required String branchId,
    required String orderId,
    required String userId,
    required String reason,
  }) async {
    if (reason.trim().length < 3) throw ArgumentError('Cancellation reason likhein.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final permission = await txn.rawQuery("""
        SELECT 1 FROM user_roles ur
        JOIN role_permissions rp ON rp.role_id=ur.role_id
        JOIN permissions p ON p.id=rp.permission_id
        JOIN users u ON u.id=ur.user_id
        WHERE ur.user_id=? AND u.branch_id=? AND u.is_active=1
          AND p.code='sales.cancel' LIMIT 1
      """, [userId, branchId]);
      if (permission.isEmpty) throw StateError('Aapko order cancel karne ki permission nahi hai.');
      final selectedRows = await txn.query('orders',
        where: "id=? AND branch_id=? AND status='open'",
        whereArgs: [orderId, branchId], limit: 1);
      if (selectedRows.isEmpty) throw StateError('Pending order nahi mila.');
      final tableId = selectedRows.first['table_id'] as String?;
      final orders = tableId == null ? selectedRows : await txn.query('orders',
        where: "branch_id=? AND table_id=? AND status='open'",
        whereArgs: [branchId, tableId], orderBy: 'opened_at ASC');
      final orderIds = orders.map((row) => row['id'] as String).toList();
      final placeholders = List.filled(orderIds.length, '?').join(',');
      final payments = await txn.rawQuery("""
        SELECT COALESCE(SUM(p.amount_minor),0) AS paid
        FROM payments p JOIN bill_orders bo ON bo.bill_id=p.bill_id
        WHERE bo.order_id IN ($placeholders) AND p.status='captured'
      """, orderIds);
      if ((payments.first['paid'] as num).toInt() > 0) {
        throw StateError('Payment receive ho chuki hai; refund workflow use karein.');
      }
      final cancelledBills = await txn.rawQuery("""
        SELECT DISTINCT b.id FROM bills b
        JOIN bill_orders bo ON bo.bill_id = b.id
        WHERE bo.order_id IN ($placeholders) AND b.status != 'paid'
      """, orderIds);
      final cancelledBillIds = cancelledBills.map((row) => row['id']! as String).toList();
      final affectedIngredientIds = <String>{};
      for (final billId in cancelledBillIds) {
        final movements = await txn.query(
          'stock_movements',
          where: "reference_type = 'bill' AND reference_id = ?",
          whereArgs: [billId],
        );
        for (final movement in movements) {
          final originalQuantity = movement['quantity_milli']! as int;
          final reversalQuantity = -originalQuantity;
          final ingredientId = movement['ingredient_id']! as String;
          final ingredientRows = await txn.query(
            'ingredients',
            where: 'id = ? AND branch_id = ?',
            whereArgs: [ingredientId, branchId],
            limit: 1,
          );
          if (ingredientRows.isEmpty) {
            throw StateError('Cancellation stock ingredient is missing from this branch.');
          }
          final restoredStock = BigInt.from(
            ingredientRows.first['current_stock_milli']! as int,
          ) + BigInt.from(reversalQuantity);
          if (restoredStock < BigInt.zero ||
              restoredStock > BigInt.from(9000000000000000)) {
            throw StateError('Cancellation stock reversal exceeds the supported range.');
          }
          await txn.update(
            'ingredients',
            {'current_stock_milli': restoredStock.toInt()},
            where: 'id = ? AND branch_id = ?',
            whereArgs: [ingredientId, branchId],
          );
          final reversalId = _uuid.v4();
          await txn.insert('stock_movements', {
            'id': reversalId,
            'ingredient_id': ingredientId,
            'movement_type': 'sale_cancellation_reversal',
            'quantity_milli': reversalQuantity,
            'unit_cost_minor': movement['unit_cost_minor'] as int? ?? 0,
            'reference_type': 'bill_cancel',
            'reference_id': billId,
            'actor_id': userId,
            'created_at': now,
          });
          affectedIngredientIds.add(ingredientId);
        }
      }
      final tickets = await txn.query('kot_tickets',
        where: 'order_id IN ($placeholders)', whereArgs: orderIds);
      final ticketIds = tickets.map((row) => row['id'] as String).toList();
      for (final ticketId in ticketIds) {
        await txn.update('kot_tickets', {'status': 'cancelled'},
          where: 'id=?', whereArgs: [ticketId]);
        await txn.update('kot_items', {'status': 'cancelled'},
          where: 'kot_ticket_id=?', whereArgs: [ticketId]);
      }
      await txn.update('bills', {'status': 'cancelled', 'posted_at': now},
        where: "id IN (SELECT bill_id FROM bill_orders WHERE order_id IN ($placeholders)) AND status!='paid'",
        whereArgs: orderIds);
      await txn.update('orders', {'status': 'cancelled', 'updated_at': now},
        where: 'id IN ($placeholders)', whereArgs: orderIds);
      if (tableId != null) {
        final remaining = await txn.query('orders',
          where: "table_id=? AND status='open'", whereArgs: [tableId], limit: 1);
        if (remaining.isEmpty) {
          await txn.update('dining_tables', {'status': 'free'},
            where: 'id=?', whereArgs: [tableId]);
        }
      }
      for (final id in orderIds) {
        await txn.insert('audit_logs', {
          'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': userId,
          'action': 'order_cancelled', 'entity_type': 'order', 'entity_id': id,
          'reason': reason.trim(), 'created_at': now,
        });
      }
      await SyncOutbox.enqueue(txn, branchId: branchId,
        aggregateType: 'orders_cancelled', aggregateId: orderIds.first,
        tables: {
          'orders': await txn.query('orders', where: 'id IN ($placeholders)', whereArgs: orderIds),
          'kot_tickets': await txn.query('kot_tickets', where: 'order_id IN ($placeholders)', whereArgs: orderIds),
          'kot_items': ticketIds.isEmpty ? <Map<String,Object?>>[] : await txn.query(
            'kot_items', where: 'kot_ticket_id IN (${List.filled(ticketIds.length, '?').join(',')})',
            whereArgs: ticketIds),
          'bills': await txn.rawQuery(
            'SELECT b.* FROM bills b JOIN bill_orders bo ON bo.bill_id=b.id WHERE bo.order_id IN ($placeholders)',
            orderIds),
          if (cancelledBillIds.isNotEmpty) 'stock_movements': await txn.query(
            'stock_movements',
            where: "reference_type = 'bill_cancel' AND reference_id IN (${List.filled(cancelledBillIds.length, '?').join(',')})",
            whereArgs: cancelledBillIds,
          ),
          if (affectedIngredientIds.isNotEmpty) 'ingredients': await txn.query(
            'ingredients',
            where: 'id IN (${List.filled(affectedIngredientIds.length, '?').join(',')})',
            whereArgs: affectedIngredientIds.toList(),
          ),
          if (tableId != null) 'dining_tables': await txn.query('dining_tables', where: 'id=?', whereArgs: [tableId]),
        });
    });
  }

  Future<List<Map<String, Object?>>> availableTables(String branchId) async {
    return database.raw.rawQuery('''
      SELECT t.id, t.name, h.name AS hall_name, t.capacity
      FROM dining_tables t JOIN halls h ON h.id = t.hall_id
      WHERE h.branch_id = ? AND t.is_active = 1 AND t.status != 'cleaning'
      ORDER BY h.sort_order, t.name
    ''', [branchId]);
  }
}
