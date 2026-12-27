import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../../core/database/pos_database.dart';
import '../sync/sync_outbox.dart';

class QrOrderingService {
  QrOrderingService(this.database);
  final PosDatabase database;
  static const _uuid = Uuid();
  static HttpServer? _sharedServer;
  static String? _sharedBaseUrl;
  String? get baseUrl => _baseUrl ?? _sharedBaseUrl;
  HttpServer? _server;
  String? _baseUrl;
  bool get isRunning => _sharedServer != null;

  Future<String> start() async {
    if (_sharedServer != null && _sharedBaseUrl != null) {
      _server = _sharedServer;
      _baseUrl = _sharedBaseUrl;
      return _sharedBaseUrl!;
    }
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final addresses = interfaces
      .expand((network) => network.addresses)
      .where((address) => !address.isLoopback && address.type == InternetAddressType.IPv4)
      .toList();
    if (addresses.isEmpty) {
      throw StateError('Phone ka Wi-Fi/Hotspot IP nahi mila. Wi-Fi ya hotspot on karein.');
    }
    addresses.sort((a, b) {
      int rank(String value) {
        if (value.startsWith('192.168.')) return 0;
        if (value.startsWith('10.')) return 1;
        if (RegExp(r'^172\.(1[6-9]|2[0-9]|3[0-1])\.').hasMatch(value)) return 2;
        return 3;
      }
      return rank(a.address).compareTo(rank(b.address));
    });
    final address = addresses.first.address;
    _sharedServer = await HttpServer.bind(InternetAddress.anyIPv4, 8787, shared: true);
    _sharedBaseUrl = 'http://$address:8787';
    _server = _sharedServer;
    _baseUrl = _sharedBaseUrl;
    _sharedServer!.listen(_handle, onError: (_) {});
    return _sharedBaseUrl!;
  }

  Future<void> stop() async {
    await _sharedServer?.close(force: true);
    _sharedServer = null;
    _sharedBaseUrl = null;
    _server = null;
    _baseUrl = null;
  }

  Future<String> tokenForTable(String branchId, String tableId) async {
    final key = 'qr_table_token:$tableId';
    final rows = await database.raw.query(
      'app_settings',
      where: 'branch_id = ? AND setting_key = ?',
      whereArgs: [branchId, key],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first['setting_value'] as String;
    final token = '${_uuid.v4()}${_uuid.v4().replaceAll('-', '')}';
    await database.raw.insert('app_settings', {
      'id': _uuid.v4(),
      'branch_id': branchId,
      'setting_key': key,
      'setting_value': token,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    return token;
  }

  Future<Map<String, Object?>?> _tableForToken(String token) async {
    final rows = await database.raw.rawQuery("""
      SELECT h.branch_id, t.id AS table_id, t.name AS table_name, h.name AS hall_name
      FROM app_settings s
      JOIN dining_tables t ON s.setting_key = 'qr_table_token:' || t.id
      JOIN halls h ON h.id = t.hall_id AND h.branch_id = s.branch_id
      WHERE s.setting_value = ? LIMIT 1
    """, [token]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> _handle(HttpRequest request) async {
    final remoteAddress = request.connectionInfo?.remoteAddress.address ?? '';
    if (!_isPrivateIpv4(remoteAddress)) {
      _respond(request, HttpStatus.forbidden,
        _html('Local network only', '<h1>Local network only</h1><p>Connect to the restaurant Wi-Fi or hotspot.</p>'));
      return;
    }
    try {
      if (request.uri.pathSegments.length != 2 || request.uri.pathSegments.first != 't') {
        _respond(request, HttpStatus.notFound, _html('Not found', '<h1>Page not found</h1>'));
        return;
      }
      final token = request.uri.pathSegments[1];
      if (token.length < 60) {
        _respond(request, HttpStatus.notFound, _html('Invalid table QR', '<h1>Invalid table QR</h1>'));
        return;
      }
      final table = await _tableForToken(token);
      if (table == null) {
        _respond(request, HttpStatus.notFound, _html('Invalid table QR', '<h1>This table QR is not valid.</h1>'));
        return;
      }
      if (request.method == 'GET') {
        await _showMenu(request, table);
      } else if (request.method == 'POST') {
        await _placeOrder(request, table, token);
      } else {
        _respond(request, HttpStatus.methodNotAllowed, _html('Method not allowed', '<h1>Method not allowed</h1>'));
      }
    } catch (error) {
      _respond(request, HttpStatus.internalServerError,
        _html('Order error', '<h1>Order could not be processed</h1><p>${_escape(error.toString())}</p>'));
    }
  }

  Future<String> _warning(String branchId, String language, String fallback) async {
    final rows = await database.raw.query('app_settings',
      columns: ['setting_value'],
      where: 'branch_id = ? AND setting_key = ?',
      whereArgs: [branchId, 'qr_warning_$language'], limit: 1);
    return rows.isEmpty ? fallback : rows.first['setting_value'] as String;
  }

  Future<void> _showMenu(HttpRequest request, Map<String, Object?> table) async {
    final branchId = table['branch_id'] as String;
    final rows = await database.raw.rawQuery("""
      SELECT m.id, m.name, m.description, m.prep_time_minutes, c.name AS category_name,
        COALESCE(
          (SELECT p.price_minor FROM item_prices p
           WHERE p.item_id=m.id AND p.channel='dine_in'
           ORDER BY p.effective_from DESC LIMIT 1),
          (SELECT v.price_minor FROM item_variants v
           WHERE v.item_id=m.id AND v.is_active=1 LIMIT 1),
          0
        ) AS price_minor
      FROM menu_items m
      LEFT JOIN categories c ON c.id=m.category_id
      WHERE m.branch_id=? AND m.is_available=1
      ORDER BY c.sort_order, c.name, m.name
    """, [branchId]);
    final items = rows.where((row) => (row['price_minor'] as int) > 0).toList();
    final body = StringBuffer()
      ..write('<header><h1>Restaurant Menu</h1><p>Table ${_escape(table['table_name'].toString())} • ${_escape(table['hall_name'].toString())}</p></header>')
      ..write('<div class="notice"><b>⚠️ اہم ہدایت / Important</b><p lang="ur" dir="rtl">${_escape(await _warning(branchId, 'ur', 'آرڈر جمع کروانے سے پہلے اسے اچھی طرح چیک کر لیں۔ آرڈر جمع ہونے کے بعد آپ خود اسے منسوخ یا تبدیل نہیں کر سکیں گے۔ کسی درستگی کے لیے ریسٹورنٹ کے عملے سے رابطہ کریں۔'))}</p><p>${_escape(await _warning(branchId, 'en', 'Please review your order carefully before submitting. Once placed, you cannot cancel or change it yourself. Contact restaurant staff if a correction is needed.'))}</p></div>')
      ..write("""<form method="POST" onsubmit='return confirm("کیا آپ اپنا آرڈر جمع کروانے کی تصدیق کرتے ہیں؟ جمع ہونے کے بعد آپ اسے منسوخ یا تبدیل نہیں کر سکیں گے۔"+String.fromCharCode(10)+"Do you confirm? This order cannot be cancelled or changed after submission.")'><input type="hidden" name="request_id" value="${_uuid.v4()}">""");
    var category = '';
    for (final item in items) {
      final nextCategory = item['category_name'] as String? ?? 'Menu';
      if (nextCategory != category) {
        category = nextCategory;
        body.write('<h2>${_escape(category)}</h2>');
      }
      final id = _escape(item['id'] as String);
      final name = _escape(item['name'] as String);
      final description = _escape(item['description'] as String? ?? '');
      final price = (item['price_minor'] as int) / 100;
      body.write('<div class="item"><div><b>$name</b><small>$description</small><strong>Rs ${price.toStringAsFixed(2)}</strong></div><input aria-label="Quantity for $name" type="number" name="qty_$id" min="0" max="10" value="0"></div>');
    }
    body.write('<button type="submit">Place order • Order submit karein</button></form>');
    if (items.isEmpty) body.write('<p>Menu abhi available nahi hai. Please staff se rabta karein.</p>');
    _respond(request, HttpStatus.ok, _html('Restaurant Menu', body.toString()));
  }

  Future<void> _placeOrder(HttpRequest request, Map<String, Object?> table, String token) async {
    final body = await utf8.decoder.bind(request).join();
    if (body.length > 100000) throw StateError('Order form bohat bara hai.');
    final fields = Uri.splitQueryString(body);
    final selections = <({String id, int qty})>[];
    for (final entry in fields.entries) {
      if (!entry.key.startsWith('qty_')) continue;
      final qty = int.tryParse(entry.value) ?? 0;
      if (qty < 0 || qty > 10) throw ArgumentError('Quantity 0 se 10 ke darmiyan honi chahiye.');
      if (qty > 0) selections.add((id: entry.key.substring(4), qty: qty));
    }
    if (selections.isEmpty) throw StateError('Kam az kam aik menu item select karein.');
    final branchId = table['branch_id'] as String;
    final tableId = table['table_id'] as String;
    final requestId = fields['request_id'] ?? '';
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(requestId)) {
      throw ArgumentError('Order form expire ho gaya. Menu refresh karke dobara try karein.');
    }
    final orderId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    final orderNo = await database.transaction((txn) async {
      final duplicate = await txn.query(
        'app_settings',
        where: 'branch_id = ? AND setting_key = ?',
        whereArgs: [branchId, 'qr_request:$requestId'],
        limit: 1,
      );
      if (duplicate.isNotEmpty) {
        return int.tryParse(duplicate.first['setting_value'] as String? ?? '') ?? 0;
      }
      final tableRows = await txn.rawQuery("""
        SELECT t.id FROM dining_tables t JOIN halls h ON h.id=t.hall_id
        WHERE t.id=? AND h.branch_id=? AND t.status!='cleaning' LIMIT 1
      """, [tableId, branchId]);
      if (tableRows.isEmpty) throw StateError('Table no longer exists.');
      final next = await txn.rawQuery(
        'SELECT COALESCE(MAX(order_no),0)+1 AS next_no FROM orders WHERE branch_id=?',
        [branchId],
      );
      final number = next.first['next_no'] as int;
      var departmentRows = await txn.query(
        'kitchen_departments', columns: ['id'],
        where: 'branch_id=?', whereArgs: [branchId],
      );
      if (departmentRows.isEmpty) {
        await txn.insert('kitchen_departments', {
          'id': _uuid.v4(), 'branch_id': branchId, 'name': 'Main Kitchen',
        });
        departmentRows = await txn.query('kitchen_departments',
          columns: ['id'], where: 'branch_id=?', whereArgs: [branchId]);
      }
      final departments = departmentRows.map((row) => row['id'] as String).toSet();
      final fallback = departments.first;
      await txn.insert('orders', {
        'id': orderId, 'branch_id': branchId, 'order_no': number,
        'order_type': 'dine_in', 'table_id': tableId,
        'status': 'open', 'source': 'qr', 'opened_at': now, 'updated_at': now,
      });
      final grouped = <String, List<({String id, int qty})>>{};
      for (final selection in selections) {
        final menuRows = await txn.rawQuery("""
          SELECT m.id, m.name, m.kitchen_department_id, m.prep_time_minutes,
            COALESCE(
              (SELECT p.price_minor FROM item_prices p
               WHERE p.item_id=m.id AND p.channel='dine_in'
               ORDER BY p.effective_from DESC LIMIT 1),
              (SELECT v.price_minor FROM item_variants v
               WHERE v.item_id=m.id AND v.is_active=1 LIMIT 1),
              0
            ) AS price_minor
          FROM menu_items m WHERE m.id=? AND m.branch_id=? AND m.is_available=1
          LIMIT 1
        """, [selection.id, branchId]);
        if (menuRows.isEmpty || (menuRows.first['price_minor'] as int) <= 0) {
          throw StateError('Menu item unavailable. Please refresh the menu.');
        }
        final item = menuRows.first;
        final itemId = _uuid.v4();
        await txn.insert('order_items', {
          'id': itemId, 'order_id': orderId, 'menu_item_id': item['id'],
          'item_name_snapshot': item['name'], 'qty_milli': selection.qty * 1000,
          'unit_price_minor': item['price_minor'], 'discount_minor': 0,
          'tax_minor': 0, 'status': 'new', 'prep_time_minutes': item['prep_time_minutes'] as int? ?? 15, 'added_at': now,
        });
        final requested = item['kitchen_department_id'] as String?;
        final department = requested != null && departments.contains(requested) ? requested : fallback;
        grouped.putIfAbsent(department, () => []).add((id: itemId, qty: selection.qty * 1000));
      }
      final ticketIds = <String>[];
      for (final entry in grouped.entries) {
        final ticketNumber = await txn.rawQuery(
          'SELECT COALESCE(MAX(ticket_no),0)+1 AS next_no FROM kot_tickets WHERE department_id=?',
          [entry.key],
        );
        final ticketId = _uuid.v4();
        ticketIds.add(ticketId);
        await txn.insert('kot_tickets', {
          'id': ticketId, 'order_id': orderId,
          'ticket_no': ticketNumber.first['next_no'],
          'department_id': entry.key, 'status': 'pending',
          'created_at': now, 'sent_at': now,
        });
        for (final item in entry.value) {
          await txn.insert('kot_items', {
            'id': _uuid.v4(), 'kot_ticket_id': ticketId,
            'order_item_id': item.id, 'qty_milli': item.qty, 'status': 'pending',
          });
        }
      }
      await txn.update('dining_tables', {'status': 'occupied'}, where: 'id=?', whereArgs: [tableId]);
      await txn.insert('app_settings', {
        'id': _uuid.v4(), 'branch_id': branchId,
        'setting_key': 'qr_request:$requestId', 'setting_value': number.toString(),
        'updated_at': now,
      });
      await SyncOutbox.enqueue(
        txn, branchId: branchId, aggregateType: 'qr_self_order',
        aggregateId: orderId,
        tables: {
          'orders': await txn.query('orders', where: 'id=?', whereArgs: [orderId]),
          'menu_items': await txn.query('menu_items',
            where: 'id IN (SELECT menu_item_id FROM order_items WHERE order_id=?)',
            whereArgs: [orderId]),
          'categories': await txn.rawQuery(
            'SELECT DISTINCT c.* FROM categories c JOIN menu_items m ON m.category_id=c.id JOIN order_items oi ON oi.menu_item_id=m.id WHERE oi.order_id=?',
            [orderId]),
          'kitchen_departments': await txn.query('kitchen_departments',
            where: 'branch_id=?', whereArgs: [branchId]),
          'order_items': await txn.query('order_items', where: 'order_id=?', whereArgs: [orderId]),
          'kot_tickets': await txn.query('kot_tickets', where: 'order_id=?', whereArgs: [orderId]),
          'kot_items': [
            for (final id in ticketIds)
              ...await txn.query('kot_items', where: 'kot_ticket_id=?', whereArgs: [id]),
          ],
          'halls': await txn.rawQuery('SELECT h.* FROM halls h JOIN dining_tables t ON t.hall_id=h.id WHERE t.id=?', [tableId]),
          'dining_tables': await txn.query('dining_tables', where: 'id=?', whereArgs: [tableId]),
        },
      );
      return number;
    });

    final confirmation = orderNo == 0
      ? '<h1>Order already received</h1><p>Aap ka order pehle hi receive ho chuka hai. Your order was already received.</p>'
      : '<h1>Order received • #$orderNo</h1><p>Aap ka order kitchen ko bhej diya gaya hai. Ab aap khud isay cancel ya change nahi kar sakte.</p><p>Your order has been sent to the kitchen. You cannot cancel or change it yourself after submission.</p>';
    _respond(request, HttpStatus.ok, _html('Order confirmation', confirmation));
  }

  void _respond(HttpRequest request, int status, String html) {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.html;
    request.response.headers.set('X-Content-Type-Options', 'nosniff');
    request.response.headers.set('Cache-Control', 'no-store');
    request.response.write(html);
    request.response.close();
  }

  String _html(String title, String body) => '''
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${_escape(title)}</title><style>
:root{color-scheme:light}body{font-family:system-ui,Arial,sans-serif;background:#f4f4f8;color:#20202a;margin:0;padding:16px}
main{max-width:680px;margin:0 auto;background:white;padding:20px;border-radius:18px;box-shadow:0 5px 25px #0001}
header{background:#28234f;color:white;padding:18px;border-radius:14px;margin-bottom:16px}
header h1{margin:0 0 6px}header p{margin:0;color:#dedcff}
.notice{background:#fff4dc;border:1px solid #e8c36d;border-radius:12px;padding:14px;margin:14px 0;line-height:1.5}
h2{font-size:18px;margin-top:22px}.item{display:flex;align-items:center;justify-content:space-between;gap:12px;border-bottom:1px solid #eee;padding:12px 0}
.item small{display:block;color:#666;margin:4px 0}.item strong{display:block;margin-top:4px}
input[type=number]{width:64px;padding:10px;border:1px solid #bbb;border-radius:8px;font-size:16px}
button{width:100%;margin-top:20px;padding:15px;border:0;border-radius:10px;background:#5146b8;color:white;font-size:17px;font-weight:700}
</style></head><body><main>$body</main></body></html>
''';

  bool _isPrivateIpv4(String address) {
    final parts = address.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((part) => part == null || part < 0 || part > 255)) {
      return false;
    }
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 10 || (a == 192 && b == 168) ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 100 && b >= 64 && b <= 127);
  }

  String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}
).hasMatch(requestId)) {
      throw ArgumentError('Order form expire ho gaya. Menu refresh karke dobara try karein.');
    }
    final orderId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    final orderNo = await database.transaction((txn) async {
      final duplicate = await txn.query(
        'app_settings',
        where: 'branch_id = ? AND setting_key = ?',
        whereArgs: [branchId, 'qr_request:$requestId'],
        limit: 1,
      );
      if (duplicate.isNotEmpty) {
        return int.tryParse(duplicate.first['setting_value'] as String? ?? '') ?? 0;
      }
      final tableRows = await txn.rawQuery("""
        SELECT t.id FROM dining_tables t JOIN halls h ON h.id=t.hall_id
        WHERE t.id=? AND h.branch_id=? AND t.status!='cleaning' LIMIT 1
      """, [tableId, branchId]);
      if (tableRows.isEmpty) throw StateError('Table no longer exists.');
      final next = await txn.rawQuery(
        'SELECT COALESCE(MAX(order_no),0)+1 AS next_no FROM orders WHERE branch_id=?',
        [branchId],
      );
      final number = next.first['next_no'] as int;
      var departmentRows = await txn.query(
        'kitchen_departments', columns: ['id'],
        where: 'branch_id=?', whereArgs: [branchId],
      );
      if (departmentRows.isEmpty) {
        await txn.insert('kitchen_departments', {
          'id': _uuid.v4(), 'branch_id': branchId, 'name': 'Main Kitchen',
        });
        departmentRows = await txn.query('kitchen_departments',
          columns: ['id'], where: 'branch_id=?', whereArgs: [branchId]);
      }
      final departments = departmentRows.map((row) => row['id'] as String).toSet();
      final fallback = departments.first;
      await txn.insert('orders', {
        'id': orderId, 'branch_id': branchId, 'order_no': number,
        'order_type': 'dine_in', 'table_id': tableId,
        'status': 'open', 'source': 'qr', 'opened_at': now, 'updated_at': now,
      });
      final grouped = <String, List<({String id, int qty})>>{};
      for (final selection in selections) {
        final menuRows = await txn.rawQuery("""
          SELECT m.id, m.name, m.kitchen_department_id, m.prep_time_minutes,
            COALESCE(
              (SELECT p.price_minor FROM item_prices p
               WHERE p.item_id=m.id AND p.channel='dine_in'
               ORDER BY p.effective_from DESC LIMIT 1),
              (SELECT v.price_minor FROM item_variants v
               WHERE v.item_id=m.id AND v.is_active=1 LIMIT 1),
              0
            ) AS price_minor
          FROM menu_items m WHERE m.id=? AND m.branch_id=? AND m.is_available=1
          LIMIT 1
        """, [selection.id, branchId]);
        if (menuRows.isEmpty || (menuRows.first['price_minor'] as int) <= 0) {
          throw StateError('Menu item unavailable. Please refresh the menu.');
        }
        final item = menuRows.first;
        final itemId = _uuid.v4();
        await txn.insert('order_items', {
          'id': itemId, 'order_id': orderId, 'menu_item_id': item['id'],
          'item_name_snapshot': item['name'], 'qty_milli': selection.qty * 1000,
          'unit_price_minor': item['price_minor'], 'discount_minor': 0,
          'tax_minor': 0, 'status': 'new', 'prep_time_minutes': item['prep_time_minutes'] as int? ?? 15, 'added_at': now,
        });
        final requested = item['kitchen_department_id'] as String?;
        final department = requested != null && departments.contains(requested) ? requested : fallback;
        grouped.putIfAbsent(department, () => []).add((id: itemId, qty: selection.qty * 1000));
      }
      final ticketIds = <String>[];
      for (final entry in grouped.entries) {
        final ticketNumber = await txn.rawQuery(
          'SELECT COALESCE(MAX(ticket_no),0)+1 AS next_no FROM kot_tickets WHERE department_id=?',
          [entry.key],
        );
        final ticketId = _uuid.v4();
        ticketIds.add(ticketId);
        await txn.insert('kot_tickets', {
          'id': ticketId, 'order_id': orderId,
          'ticket_no': ticketNumber.first['next_no'],
          'department_id': entry.key, 'status': 'pending',
          'created_at': now, 'sent_at': now,
        });
        for (final item in entry.value) {
          await txn.insert('kot_items', {
            'id': _uuid.v4(), 'kot_ticket_id': ticketId,
            'order_item_id': item.id, 'qty_milli': item.qty, 'status': 'pending',
          });
        }
      }
      await txn.update('dining_tables', {'status': 'occupied'}, where: 'id=?', whereArgs: [tableId]);
      await txn.insert('app_settings', {
        'id': _uuid.v4(), 'branch_id': branchId,
        'setting_key': 'qr_request:$requestId', 'setting_value': number.toString(),
        'updated_at': now,
      });
      await SyncOutbox.enqueue(
        txn, branchId: branchId, aggregateType: 'qr_self_order',
        aggregateId: orderId,
        tables: {
          'orders': await txn.query('orders', where: 'id=?', whereArgs: [orderId]),
          'menu_items': await txn.query('menu_items',
            where: 'id IN (SELECT menu_item_id FROM order_items WHERE order_id=?)',
            whereArgs: [orderId]),
          'categories': await txn.rawQuery(
            'SELECT DISTINCT c.* FROM categories c JOIN menu_items m ON m.category_id=c.id JOIN order_items oi ON oi.menu_item_id=m.id WHERE oi.order_id=?',
            [orderId]),
          'kitchen_departments': await txn.query('kitchen_departments',
            where: 'branch_id=?', whereArgs: [branchId]),
          'order_items': await txn.query('order_items', where: 'order_id=?', whereArgs: [orderId]),
          'kot_tickets': await txn.query('kot_tickets', where: 'order_id=?', whereArgs: [orderId]),
          'kot_items': [
            for (final id in ticketIds)
              ...await txn.query('kot_items', where: 'kot_ticket_id=?', whereArgs: [id]),
          ],
          'halls': await txn.rawQuery('SELECT h.* FROM halls h JOIN dining_tables t ON t.hall_id=h.id WHERE t.id=?', [tableId]),
          'dining_tables': await txn.query('dining_tables', where: 'id=?', whereArgs: [tableId]),
        },
      );
      return number;
    });

    final confirmation = orderNo == 0
      ? '<h1>Order already received</h1><p>Aap ka order pehle hi receive ho chuka hai. Your order was already received.</p>'
      : '<h1>Order received • #$orderNo</h1><p>Aap ka order kitchen ko bhej diya gaya hai. Ab aap khud isay cancel ya change nahi kar sakte.</p><p>Your order has been sent to the kitchen. You cannot cancel or change it yourself after submission.</p>';
    _respond(request, HttpStatus.ok, _html('Order confirmation', confirmation));
  }

  void _respond(HttpRequest request, int status, String html) {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.html;
    request.response.headers.set('X-Content-Type-Options', 'nosniff');
    request.response.headers.set('Cache-Control', 'no-store');
    request.response.write(html);
    request.response.close();
  }

  String _html(String title, String body) => '''
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${_escape(title)}</title><style>
:root{color-scheme:light}body{font-family:system-ui,Arial,sans-serif;background:#f4f4f8;color:#20202a;margin:0;padding:16px}
main{max-width:680px;margin:0 auto;background:white;padding:20px;border-radius:18px;box-shadow:0 5px 25px #0001}
header{background:#28234f;color:white;padding:18px;border-radius:14px;margin-bottom:16px}
header h1{margin:0 0 6px}header p{margin:0;color:#dedcff}
.notice{background:#fff4dc;border:1px solid #e8c36d;border-radius:12px;padding:14px;margin:14px 0;line-height:1.5}
h2{font-size:18px;margin-top:22px}.item{display:flex;align-items:center;justify-content:space-between;gap:12px;border-bottom:1px solid #eee;padding:12px 0}
.item small{display:block;color:#666;margin:4px 0}.item strong{display:block;margin-top:4px}
input[type=number]{width:64px;padding:10px;border:1px solid #bbb;border-radius:8px;font-size:16px}
button{width:100%;margin-top:20px;padding:15px;border:0;border-radius:10px;background:#5146b8;color:white;font-size:17px;font-weight:700}
</style></head><body><main>$body</main></body></html>
''';

  bool _isPrivateIpv4(String address) {
    final parts = address.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((part) => part == null || part < 0 || part > 255)) {
      return false;
    }
    final a = parts[0]!;
    final b = parts[1]!;
    return a == 10 || (a == 192 && b == 168) ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 100 && b >= 64 && b <= 127);
  }

  String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}
