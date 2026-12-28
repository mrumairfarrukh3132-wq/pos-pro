import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../billing/billing_repository.dart';
import '../sync/sync_outbox.dart';

class OrderEntryRepository {
  OrderEntryRepository(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();

  Future<int> sendToKitchen({
    required String branchId,
    required String userId,
    String? tableId,
    required List<CartLine> cart,
    String orderType = 'dine_in',
    String? customerId,
    String source = 'waiter',
  }) async {
    if (cart.isEmpty) throw ArgumentError('Pehle order mein items add karein.');
    if (!['dine_in', 'takeaway', 'delivery'].contains(orderType)) {
      throw ArgumentError('Invalid order type.');
    }
    if (orderType == 'dine_in' && tableId == null) {
      throw ArgumentError('Dine-in ke liye table select karein.');
    }
    if (!['waiter', 'pos'].contains(source)) throw ArgumentError('Invalid order source.');
    final now = DateTime.now().toUtc().toIso8601String();
    final orderId = _uuid.v4();
    return database.transaction((txn) async {
      final userRows = await txn.query(
        'users',
        where: 'id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [userId, branchId],
        limit: 1,
      );
      if (userRows.isEmpty) throw StateError('Staff login expire ho gaya. Dobara login karein.');
      final permissionRows = await txn.rawQuery("""
        SELECT 1 FROM user_roles ur
        JOIN role_permissions rp ON rp.role_id = ur.role_id
        JOIN permissions p ON p.id = rp.permission_id
        WHERE ur.user_id = ? AND p.code IN ('orders.create', 'sales.create')
        LIMIT 1
      """, [userId]);
      if (permissionRows.isEmpty) throw StateError('Aapko order create karne ki permission nahi hai.');
      final takerRows = source == 'waiter'
          ? await txn.query('order_takers',
              where: 'user_id = ? AND branch_id = ? AND is_active = 1',
              whereArgs: [userId, branchId], limit: 1)
          : <Map<String, Object?>>[];
      final takerSyncRow = takerRows.isEmpty ? null : Map<String, Object?>.from(takerRows.first);
      if (tableId != null) {
        final tableRows = await txn.rawQuery("""
          SELECT t.id FROM dining_tables t
          JOIN halls h ON h.id = t.hall_id
          WHERE t.id = ? AND h.branch_id = ? AND t.status != 'cleaning'
          LIMIT 1
        """, [tableId, branchId]);
        if (tableRows.isEmpty) throw StateError('Selected table is unavailable or belongs to another branch.');
      }
      var departments = await txn.query(
        'kitchen_departments',
        columns: ['id'],
        where: 'branch_id = ?',
        whereArgs: [branchId],
      );
      if (departments.isEmpty) {
        await txn.insert('kitchen_departments', {
          'id': _uuid.v4(), 'branch_id': branchId, 'name': 'Main Kitchen',
        });
        departments = await txn.query('kitchen_departments',
          columns: ['id'], where: 'branch_id = ?', whereArgs: [branchId]);
      }
      final departmentIds = departments.map((row) => row['id'] as String).toSet();
      final fallbackDepartment = departmentIds.first;
      final orderNumber = await txn.rawQuery(
        'SELECT COALESCE(MAX(order_no),0)+1 AS next_no FROM orders WHERE branch_id = ?',
        [branchId],
      );
      await txn.insert('orders', {
        'id': orderId,
        'branch_id': branchId,
        'order_no': orderNumber.first['next_no'],
        'order_type': orderType,
        'source': source,
        'table_id': tableId,
        'customer_id': customerId,
        'order_taker_id': takerRows.isEmpty ? null : takerRows.first['id'],
        'status': 'open',
        'opened_at': now,
        'updated_at': now,
      });

      final grouped = <String, List<({String itemId, int qty})>>{};
      for (final line in cart) {
        if (line.quantity < 1 || line.quantity > 1000 || line.effectiveUnitPriceMinor < 0) {
          throw ArgumentError('Order mein invalid quantity ya price hai.');
        }
        final itemId = _uuid.v4();
        await txn.insert('order_items', {
          'id': itemId,
          'order_id': orderId,
          'menu_item_id': line.item.id,
          'item_name_snapshot': line.item.name,
          'variant_name_snapshot': line.variant?.name,
          'qty_milli': line.quantity * 1000,
          'unit_price_minor': line.effectiveUnitPriceMinor,
          'discount_minor': 0,
          'tax_minor': 0,
          'status': 'new',
          'prep_time_minutes': line.item.prepTimeMinutes,
          'added_at': now,
          'added_by': userId,
        });
        for (final addon in line.selectedAddons) {
          await txn.insert('order_item_modifiers', {
            'id': _uuid.v4(),
            'order_item_id': itemId,
            'modifier_name_snapshot': addon.name,
            'price_delta_minor': addon.priceDeltaMinor,
          });
        }
        final requested = line.item.kitchenDepartmentId;
        final departmentId = requested != null && departmentIds.contains(requested)
            ? requested
            : fallbackDepartment;
        grouped.putIfAbsent(departmentId, () => []).add((itemId: itemId, qty: line.quantity * 1000));
      }

      final ticketIds = <String>[];
      for (final entry in grouped.entries) {
        final ticketNumber = await txn.rawQuery(
          'SELECT COALESCE(MAX(ticket_no),0)+1 AS next_no FROM kot_tickets WHERE department_id = ?',
          [entry.key],
        );
        final ticketId = _uuid.v4();
        ticketIds.add(ticketId);
        await txn.insert('kot_tickets', {
          'id': ticketId,
          'order_id': orderId,
          'ticket_no': ticketNumber.first['next_no'],
          'department_id': entry.key,
          'status': 'pending',
          'created_at': now,
          'sent_at': now,
        });
        for (final item in entry.value) {
          await txn.insert('kot_items', {
            'id': _uuid.v4(),
            'kot_ticket_id': ticketId,
            'order_item_id': item.itemId,
            'qty_milli': item.qty,
            'status': 'pending',
          });
        }
      }
      if (tableId != null) {
        await txn.update('dining_tables', {'status': 'occupied'},
          where: 'id = ?', whereArgs: [tableId]);
      }
      await SyncOutbox.enqueue(
        txn,
        branchId: branchId,
        aggregateType: 'order_created_by_taker',
        aggregateId: orderId,
        tables: {
          'orders': await txn.query('orders', where: 'id = ?', whereArgs: [orderId]),
          'menu_items': await txn.query('menu_items',
            where: 'id IN (SELECT menu_item_id FROM order_items WHERE order_id = ?)',
            whereArgs: [orderId]),
          'categories': await txn.rawQuery(
            'SELECT DISTINCT c.* FROM categories c JOIN menu_items m ON m.category_id=c.id JOIN order_items oi ON oi.menu_item_id=m.id WHERE oi.order_id=?',
            [orderId]),
          'kitchen_departments': await txn.query('kitchen_departments',
            where: 'branch_id = ?', whereArgs: [branchId]),
          'order_takers': takerSyncRow == null ? <Map<String, Object?>>[] : [takerSyncRow],
          'order_items': await txn.query('order_items', where: 'order_id = ?', whereArgs: [orderId]),
          'order_item_modifiers': await txn.query('order_item_modifiers',
            where: 'order_item_id IN (SELECT id FROM order_items WHERE order_id = ?)',
            whereArgs: [orderId]),
          'kot_tickets': await txn.query('kot_tickets', where: 'order_id = ?', whereArgs: [orderId]),
          'kot_items': [
            for (final id in ticketIds)
              ...await txn.query('kot_items', where: 'kot_ticket_id = ?', whereArgs: [id]),
          ],
          'halls': tableId == null ? <Map<String, Object?>>[] : await txn.rawQuery(
            'SELECT h.* FROM halls h JOIN dining_tables t ON t.hall_id=h.id WHERE t.id=?',
            [tableId],
          ),
          'dining_tables': tableId == null ? <Map<String, Object?>>[] :
            await txn.query('dining_tables', where: 'id = ?', whereArgs: [tableId]),
        },
      );
      return orderNumber.first['next_no'] as int;
    });
  }
}      final permissionRows = await txn.rawQuery("""
        SELECT 1 FROM user_roles ur
        JOIN role_permissions rp ON rp.role_id = ur.role_id
        JOIN permissions p ON p.id = rp.permission_id
        WHERE ur.user_id = ? AND p.code IN ('orders.create', 'sales.create')
        LIMIT 1
      """, [userId]);
      if (permissionRows.isEmpty) throw StateError('Aapko order create karne ki permission nahi hai.');
      final takerRows = source == 'waiter'
          ? await txn.query('order_takers',
              where: 'user_id = ? AND branch_id = ? AND is_active = 1',
              whereArgs: [userId, branchId], limit: 1)
          : <Map<String, Object?>>[];
      final takerSyncRow = takerRows.isEmpty ? null : Map<String, Object?>.from(takerRows.first);
      if (tableId != null) {
        final tableRows = await txn.rawQuery("""
          SELECT t.id FROM dining_tables t
          JOIN halls h ON h.id = t.hall_id
          WHERE t.id = ? AND h.branch_id = ? AND t.status != 'cleaning'
          LIMIT 1
        """, [tableId, branchId]);
        if (tableRows.isEmpty) throw StateError('Selected table is unavailable or belongs to another branch.');
      }
      var departments = await txn.query(
        'kitchen_departments',
        columns: ['id'],
        where: 'branch_id = ?',
        whereArgs: [branchId],
      );
      if (departments.isEmpty) {
        await txn.insert('kitchen_departments', {
          'id': _uuid.v4(), 'branch_id': branchId, 'name': 'Main Kitchen',
        });
        departments = await txn.query('kitchen_departments',
          columns: ['id'], where: 'branch_id = ?', whereArgs: [branchId]);
      }
      final departmentIds = departments.map((row) => row['id'] as String).toSet();
      final fallbackDepartment = departmentIds.first;
      final orderNumber = await txn.rawQuery(
        'SELECT COALESCE(MAX(order_no),0)+1 AS next_no FROM orders WHERE branch_id = ?',
        [branchId],
      );
      await txn.insert('orders', {
        'id': orderId,
        'branch_id': branchId,
        'order_no': orderNumber.first['next_no'],
        'order_type': orderType,
        'source': source,
        'table_id': tableId,
        'customer_id': customerId,
        'order_taker_id': takerRows.isEmpty ? null : takerRows.first['id'],
        'status': 'open',
        'opened_at': now,
        'updated_at': now,
      });

      final grouped = <String, List<({String itemId, int qty})>>{};
      for (final line in cart) {
        if (line.quantity < 1 || line.quantity > 1000 || line.effectiveUnitPriceMinor < 0) {
          throw ArgumentError('Order mein invalid quantity ya price hai.');
        }
        final itemId = _uuid.v4();
        await txn.insert('order_items', {
          'id': itemId,
          'order_id': orderId,
          'menu_item_id': line.item.id,
          'item_name_snapshot': line.item.name,
          'variant_name_snapshot': line.variant?.name,
          'qty_milli': line.quantity * 1000,
          'unit_price_minor': line.effectiveUnitPriceMinor,
          'discount_minor': 0,
          'tax_minor': 0,
          'status': 'new',
          'prep_time_minutes': line.item.prepTimeMinutes,
          'added_at': now,
          'added_by': userId,
        });
        for (final addon in line.selectedAddons) {
          await txn.insert('order_item_modifiers', {
            'id': _uuid.v4(),
            'order_item_id': itemId,
            'modifier_name_snapshot': addon.name,
            'price_delta_minor': addon.priceDeltaMinor,
          });
        }
        final requested = line.item.kitchenDepartmentId;
        final departmentId = requested != null && departmentIds.contains(requested)
            ? requested
            : fallbackDepartment;
        grouped.putIfAbsent(departmentId, () => []).add((itemId: itemId, qty: line.quantity * 1000));
      }

      final ticketIds = <String>[];
      for (final entry in grouped.entries) {
        final ticketNumber = await txn.rawQuery(
          'SELECT COALESCE(MAX(ticket_no),0)+1 AS next_no FROM kot_tickets WHERE department_id = ?',
          [entry.key],
        );
        final ticketId = _uuid.v4();
        ticketIds.add(ticketId);
        await txn.insert('kot_tickets', {
          'id': ticketId,
          'order_id': orderId,
          'ticket_no': ticketNumber.first['next_no'],
          'department_id': entry.key,
          'status': 'pending',
          'created_at': now,
          'sent_at': now,
        });
        for (final item in entry.value) {
          await txn.insert('kot_items', {
            'id': _uuid.v4(),
            'kot_ticket_id': ticketId,
            'order_item_id': item.itemId,
            'qty_milli': item.qty,
            'status': 'pending',
          });
        }
      }
      if (tableId != null) {
        await txn.update('dining_tables', {'status': 'occupied'},
          where: 'id = ?', whereArgs: [tableId]);
      }
      await SyncOutbox.enqueue(
        txn,
        branchId: branchId,
        aggregateType: 'order_created_by_taker',
        aggregateId: orderId,
        tables: {
          'orders': await txn.query('orders', where: 'id = ?', whereArgs: [orderId]),
          'menu_items': await txn.query('menu_items',
            where: 'id IN (SELECT menu_item_id FROM order_items WHERE order_id = ?)',
            whereArgs: [orderId]),
          'categories': await txn.rawQuery(
            'SELECT DISTINCT c.* FROM categories c JOIN menu_items m ON m.category_id=c.id JOIN order_items oi ON oi.menu_item_id=m.id WHERE oi.order_id=?',
            [orderId]),
          'kitchen_departments': await txn.query('kitchen_departments',
            where: 'branch_id = ?', whereArgs: [branchId]),
          'order_takers': takerSyncRow == null ? <Map<String, Object?>>[] : [takerSyncRow],
          'order_items': await txn.query('order_items', where: 'order_id = ?', whereArgs: [orderId]),
          'order_item_modifiers': await txn.query('order_item_modifiers',
            where: 'order_item_id IN (SELECT id FROM order_items WHERE order_id = ?)',
            whereArgs: [orderId]),
          'kot_tickets': await txn.query('kot_tickets', where: 'order_id = ?', whereArgs: [orderId]),
          'kot_items': [
            for (final id in ticketIds)
              ...await txn.query('kot_items', where: 'kot_ticket_id = ?', whereArgs: [id]),
          ],
          'halls': tableId == null ? <Map<String, Object?>>[] : await txn.rawQuery(
            'SELECT h.* FROM halls h JOIN dining_tables t ON t.hall_id=h.id WHERE t.id=?',
            [tableId],
          ),
          'dining_tables': tableId == null ? <Map<String, Object?>>[] :
            await txn.query('dining_tables', where: 'id = ?', whereArgs: [tableId]),
        },
      );
      return orderNumber.first['next_no'] as int;
    });
  }
}
