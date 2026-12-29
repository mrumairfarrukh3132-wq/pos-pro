import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

import '../../core/database/pos_database.dart';
import 'printer_repository.dart';

class PrinterAutoPrintService {
  PrinterAutoPrintService(this.database);

  final PosDatabase database;

  Future<List<String>> printAfterOrder(String branchId, int orderNo) async {
    final warnings = <String>[];
    final rows = await database.raw.rawQuery("""
      SELECT o.id, o.order_no, o.order_type, o.opened_at, t.name AS table_name,
        br.id AS branch_id, bus.name AS restaurant_name, bus.address AS restaurant_address,
        bus.phone AS restaurant_phone, COALESCE(ot.display_name, u.display_name, 'Staff') AS order_taker_name
      FROM orders o JOIN branches br ON br.id=o.branch_id JOIN businesses bus ON bus.id=br.business_id
      LEFT JOIN dining_tables t ON t.id=o.table_id LEFT JOIN order_takers ot ON ot.id=o.order_taker_id
      LEFT JOIN users u ON u.id=o.created_by WHERE o.branch_id=? AND o.order_no=? LIMIT 1
    """, [branchId, orderNo]);
    if (rows.isEmpty) return ['Order print data nahi mila.'];
    final order = rows.first;
    final tickets = await database.raw.rawQuery("""
      SELECT k.id, k.ticket_no, k.department_id, d.name AS department_name, d.printer_profile_id,
        o.order_no AS ticket_order_no, o.opened_at AS order_opened_at, k.sent_at, o.order_type,
        t.name AS table_name, COALESCE(ot.display_name, u.display_name, 'Staff') AS order_taker_name
      FROM kot_tickets k JOIN orders o ON o.id=k.order_id LEFT JOIN dining_tables t ON t.id=o.table_id
      LEFT JOIN kitchen_departments d ON d.id=k.department_id LEFT JOIN order_takers ot ON ot.id=o.order_taker_id
      LEFT JOIN users u ON u.id=o.created_by WHERE o.id=? ORDER BY k.ticket_no
    """, [order['id']]);
    if (tickets.isEmpty) return ['KOT ticket nahi mila.'];
    final profiles = (await database.raw.query('printer_profiles', where: 'branch_id=? AND is_active=1', whereArgs: [branchId])).map(PrinterProfile.fromMap).toList();
    final settings = await database.raw.query('app_settings', where: 'branch_id=? AND setting_key IN (?,?)', whereArgs: [branchId, 'print_kot_show_times', 'print_kot_show_prep_time']);
    final options = {for (final row in settings) row['setting_key'] as String: row['setting_value']=='1'};
    final billLike = <String,Object?>{'restaurant_name':order['restaurant_name'],'restaurant_address':order['restaurant_address'],'restaurant_phone':order['restaurant_phone'],'order_type':order['order_type'],'table_name':order['table_name'],'order_taker_name':order['order_taker_name']};
    for (final ticket in tickets) {
      // Waiter and QR KOTs are printed immediately when the order is sent.
      if (ticket['order_source'] == 'waiter' || ticket['order_source'] == 'qr') continue;
      final assignedId = ticket['printer_profile_id'] as String?;
      PrinterProfile? printer;
      if (assignedId != null) { for (final candidate in profiles) { if (candidate.id == assignedId) { printer = candidate; break; } } }
      if (printer != null && printer.documentType != 'kot' && printer.documentType != 'both') printer = null;
      printer ??= _findPrinter(profiles, (p) => p.documentType == 'kot' || p.documentType == 'both');
      if (printer == null) { warnings.add('KOT printer configured nahi hai (' + (ticket['department_name']?.toString() ?? 'Kitchen') + ').'); continue; }
      try {
        final items = await database.raw.rawQuery("""
          SELECT ki.qty_milli, oi.item_name_snapshot, oi.variant_name_snapshot, oi.notes AS item_notes,
            oi.prep_time_minutes, oi.added_at, ki.notes AS kot_notes
          FROM kot_items ki JOIN order_items oi ON oi.id=ki.order_item_id
          WHERE ki.kot_ticket_id=? ORDER BY oi.added_at, oi.item_name_snapshot
        """, [ticket['id']]);
        await _printKot(printer, billLike, ticket, items, showTimes: options['print_kot_show_times'] ?? true, showPrepTime: options['print_kot_show_prep_time'] ?? true);
      } catch (error) { warnings.add('KOT printer ' + printer.name + ': ' + error.toString()); }
    }
    return warnings;
  }

  Future<List<String>> printAfterCheckout(String billId) async {
    final warnings = <String>[];
    final billRows = await database.raw.rawQuery('''
      SELECT b.id, b.bill_no, b.order_id, b.subtotal_minor, b.discount_minor,
        b.tax_minor, b.service_charge_minor, b.total_minor, b.created_at,
        o.order_no, o.order_type, t.name AS table_name,
        COALESCE(ot.display_name, u.display_name, 'Staff') AS order_taker_name,
        (SELECT GROUP_CONCAT(o2.order_no, ', ') FROM bill_orders bo2 JOIN orders o2 ON o2.id=bo2.order_id WHERE bo2.bill_id=b.id) AS order_numbers,
        br.id AS branch_id, bus.name AS restaurant_name,
        bus.address AS restaurant_address, bus.phone AS restaurant_phone,
        bus.currency_code
      FROM bills b
      JOIN orders o ON o.id = b.order_id
      JOIN branches br ON br.id = b.branch_id
      JOIN businesses bus ON bus.id = br.business_id
      LEFT JOIN dining_tables t ON t.id = o.table_id
      LEFT JOIN order_takers ot ON ot.id = o.order_taker_id
      LEFT JOIN users u ON u.id = o.created_by
      WHERE b.id = ?
      LIMIT 1
    ''', [billId]);
    if (billRows.isEmpty) return ['Bill record not found for printing.'];
    final bill = billRows.first;
    final branchId = bill['branch_id']! as String;
    final optionRows = await database.raw.query('app_settings',
      where: 'branch_id=? AND setting_key IN (?,?,?,?)',
      whereArgs: [branchId, 'print_bill_show_times', 'print_bill_show_item_times', 'print_kot_show_times', 'print_kot_show_prep_time']);
    final options = {for (final row in optionRows) row['setting_key'] as String: row['setting_value'] == '1'};
    final profiles = await database.raw.query(
      'printer_profiles',
      where: 'branch_id = ? AND is_active = 1',
      whereArgs: [branchId],
    );
    final printers = profiles.map(PrinterProfile.fromMap).toList();

    final billPrinter = _findPrinter(printers, (p) =>
      p.documentType == 'bill' || p.documentType == 'both');
    if (billPrinter != null) {
      try {
        final items = await database.raw.rawQuery('''
          SELECT bi.item_name_snapshot, bi.qty_milli, bi.unit_price_minor, bi.line_total_minor,
            oi.added_at, oi.prep_time_minutes
          FROM bill_items bi LEFT JOIN order_items oi ON oi.id=bi.order_item_id
          WHERE bi.bill_id = ? ORDER BY bi.rowid
        ''', [billId]);
        await _printBill(billPrinter, bill, items,
          showBillTime: options['print_bill_show_times'] ?? true,
          showItemTimes: options['print_bill_show_item_times'] ?? true);
      } catch (error) {
        warnings.add('Bill printer ${billPrinter.name}: $error');
      }
    } else {
      warnings.add('No active bill printer is configured.');
    }

    final tickets = await database.raw.rawQuery('''
      SELECT k.id, k.ticket_no, k.department_id, d.name AS department_name,
        d.printer_profile_id, o.order_no AS ticket_order_no, o.source AS order_source,
        o.opened_at AS order_opened_at, k.sent_at,
        COALESCE(ot.display_name, u.display_name, 'Staff') AS order_taker_name
      FROM kot_tickets k
      JOIN bill_orders bo ON bo.order_id=k.order_id AND bo.bill_id=?
      JOIN orders o ON o.id=k.order_id
      LEFT JOIN kitchen_departments d ON d.id = k.department_id
      LEFT JOIN order_takers ot ON ot.id = o.order_taker_id
      LEFT JOIN users u ON u.id = o.created_by
      ORDER BY k.ticket_no
    ''', [billId]);
    if (tickets.isEmpty) {
      warnings.add('No KOT tickets were found for this order.');
    }

    for (final ticket in tickets) {
      final assignedId = ticket['printer_profile_id'] as String?;
      PrinterProfile? printer;
      if (assignedId != null) {
        for (final profile in printers) {
          if (profile.id == assignedId) {
            printer = profile;
            break;
          }
        }
      }
      if (printer != null &&
          printer.documentType != 'kot' &&
          printer.documentType != 'both') {
        warnings.add(
          'Assigned printer ${printer.name} is not configured for KOT; using a general KOT printer instead.',
        );
        printer = null;
      }
      printer ??= _findPrinter(printers, (p) =>
        p.documentType == 'kot' || p.documentType == 'both');
      if (printer == null) {
        warnings.add(
          'No active KOT printer is configured for ${ticket['department_name'] ?? 'a kitchen department'}.',
        );
        continue;
      }
      try {
        final items = await database.raw.rawQuery('''
          SELECT ki.qty_milli, oi.item_name_snapshot, oi.variant_name_snapshot,
            oi.notes AS item_notes, oi.prep_time_minutes, oi.added_at, ki.notes AS kot_notes
          FROM kot_items ki
          JOIN order_items oi ON oi.id = ki.order_item_id
          WHERE ki.kot_ticket_id = ?
          ORDER BY oi.added_at, oi.item_name_snapshot
        ''', [ticket['id']]);
        await _printKot(printer, bill, ticket, items,
          showTimes: options['print_kot_show_times'] ?? true,
          showPrepTime: options['print_kot_show_prep_time'] ?? true);
      } catch (error) {
        warnings.add('KOT printer ${printer.name}: $error');
      }
    }
    return warnings;
  }

  Future<void> _printBill(
    PrinterProfile profile,
    Map<String, Object?> bill,
    List<Map<String, Object?>> items, {
    required bool showBillTime,
    required bool showItemTimes,
  }) async {
    final ticket = await Ticket.create(
      profile.paperWidth == 58 ? PaperSize.mm58 : PaperSize.mm80,
    );
    await _header(ticket, bill);
    ticket.text('CUSTOMER BILL', align: PrintAlign.center,
      style: const PrintTextStyle(bold: true, height: TextSize.size2, width: TextSize.size2));
    ticket.separator(char: '=');
    ticket.text('BILL NO: ${bill['bill_no']}');
    ticket.text('ORDER ID: ${bill['order_numbers'] ?? bill['order_no']}');
    ticket.text('Type: ${(bill['order_type'] as String).replaceAll('_', ' ').toUpperCase()}');
    final table = bill['table_name'] as String?;
    if (table != null) ticket.text('Table: $table');
    ticket.text('SERVED BY: ${bill['order_taker_name'] ?? 'Staff'}');
    if (showBillTime) ticket.text('DATE: ${_date(bill['created_at'] as String)}');
    ticket.separator(char: '-');
    ticket.row([
      PrintColumn(text: 'ITEM', flex: 5, style: const PrintTextStyle(bold: true)),
      PrintColumn(text: 'QTY', flex: 2, align: PrintAlign.center, style: const PrintTextStyle(bold: true)),
      PrintColumn(text: 'AMOUNT', flex: 3, align: PrintAlign.right, style: const PrintTextStyle(bold: true)),
    ]);
    ticket.separator(char: '-');
    for (final item in items) {
      final qty = (item['qty_milli'] as int) / 1000;
      final name = item['item_name_snapshot'] as String;
      ticket.row([
        PrintColumn(text: name, flex: 5),
        PrintColumn(text: _qty(qty), flex: 2, align: PrintAlign.center),
        PrintColumn(text: _money(item['line_total_minor'] as int), flex: 3, align: PrintAlign.right),
      ]);
      ticket.text('  Rate: ${_money(item['unit_price_minor'] as int)}');
      final addedAt = item['added_at'] as String?;
      if (showItemTimes && addedAt != null) ticket.text('  Ordered: ${_date(addedAt)}');
    }
    ticket.separator(char: '-');
    ticket.text('SUBTOTAL: ${_money(bill['subtotal_minor'] as int)}', align: PrintAlign.right);
    final discount = bill['discount_minor'] as int;
    if (discount > 0) ticket.text('DISCOUNT: -${_money(discount)}', align: PrintAlign.right);
    final tax = bill['tax_minor'] as int;
    if (tax > 0) ticket.text('TAX: ${_money(tax)}', align: PrintAlign.right);
    final service = bill['service_charge_minor'] as int;
    if (service > 0) ticket.text('SERVICE CHARGES: ${_money(service)}', align: PrintAlign.right);
    ticket.text('TOTAL: ${_money(bill['total_minor'] as int)}',
      align: PrintAlign.right,
      style: const PrintTextStyle(bold: true, height: TextSize.size2, width: TextSize.size2));
    ticket.separator(char: '=');
    ticket.text('THANK YOU FOR YOUR BUSINESS!', align: PrintAlign.center,
      style: const PrintTextStyle(bold: true, height: TextSize.size2));
    ticket.text('Please visit again.', align: PrintAlign.center);
    ticket.feed(3);
    ticket.cut();
    await _send(profile, ticket);
  }

  Future<void> _printKot(
    PrinterProfile profile,
    Map<String, Object?> bill,
    Map<String, Object?> kot,
    List<Map<String, Object?>> items, {
    required bool showTimes,
    required bool showPrepTime,
  }) async {
    final ticket = await Ticket.create(
      profile.paperWidth == 58 ? PaperSize.mm58 : PaperSize.mm80,
    );
    _header(ticket, bill);
    ticket.text('KITCHEN ORDER TICKET',
      align: PrintAlign.center,
      style: const PrintTextStyle(bold: true, height: TextSize.size2, width: TextSize.size2));
    ticket.separator(char: '=');
    ticket.text('KOT NO: ${kot['ticket_no']}');
    ticket.text('ORDER NO: ${kot['ticket_order_no']}');
    ticket.text('Department: ${kot['department_name'] ?? 'Kitchen'}');
    ticket.text('Order taker: ${kot['order_taker_name'] ?? bill['order_taker_name'] ?? 'Staff'}');
    ticket.text('Type: ${(bill['order_type'] as String).replaceAll('_', ' ').toUpperCase()}');
    final table = bill['table_name'] as String?;
    if (table != null) ticket.text('TABLE: $table',
      style: const PrintTextStyle(bold: true, height: TextSize.size2, width: TextSize.size2));
    if (showTimes) {
      ticket.text('Order time: ${_date(kot['order_opened_at'] as String)}');
      ticket.text('KOT sent: ${_date((kot['sent_at'] as String?) ?? (kot['order_opened_at'] as String))}');
    }
    ticket.separator(char: '-');
    for (final item in items) {
      final qty = (item['qty_milli'] as int) / 1000;
      ticket.text('${_qty(qty)}  x  ${item['item_name_snapshot']}',
        style: const PrintTextStyle(bold: true, height: TextSize.size2));
      final variant = item['variant_name_snapshot'] as String?;
      if (variant != null && variant.isNotEmpty) ticket.text('  $variant');
      final notes = (item['item_notes'] as String?) ?? (item['kot_notes'] as String?);
      if (notes != null && notes.isNotEmpty) ticket.text('  NOTE: $notes');
      if (showPrepTime) ticket.text('  Required: ${item['prep_time_minutes'] ?? 15} min • Added: ${_date(item['added_at'] as String)}');
    }
    ticket.separator(char: '=');
    ticket.text('END OF KOT', align: PrintAlign.center, style: const PrintTextStyle(bold: true));
    ticket.feed(3);
    ticket.cut();
    await _send(profile, ticket);
  }

  Future<void> _header(Ticket ticket, Map<String, Object?> bill) async {
    final name = (bill['restaurant_name'] as String?) ?? 'Restaurant';
    final address = (bill['restaurant_address'] as String?) ?? '';
    final phone = (bill['restaurant_phone'] as String?) ?? '';
    final prefs = await SharedPreferences.getInstance();
    final logoPath = prefs.getString('pos_pro_restaurant_logo_path');
    if (logoPath != null && logoPath.isNotEmpty) {
      try {
        final file = File(logoPath);
        if (await file.exists()) {
          final logo = img.decodeImage(await file.readAsBytes());
          if (logo != null) {
            ticket.imageRaster(logo, align: PrintAlign.center,
              maxWidth: 360, maxHeight: 150);
            ticket.feed(1);
          }
        }
      } catch (_) {
        // A missing or unsupported logo must never block receipt printing.
      }
    }
    ticket.text(name, align: PrintAlign.center,
      style: const PrintTextStyle(bold: true, height: TextSize.size2, width: TextSize.size2));
    if (address.isNotEmpty) ticket.text(address, align: PrintAlign.center);
    if (phone.isNotEmpty) ticket.text(phone, align: PrintAlign.center);
  }

  Future<void> _send(PrinterProfile profile, Ticket ticket) async {
    final manager = PrinterManager();
    try {
      final device = switch (profile.connectionType) {
        'network' => NetworkPrinterDevice(name: profile.name, host: profile.address, port: profile.port),
        'bluetooth' => BluetoothPrinterDevice(name: profile.name, address: profile.address),
        'ble' => BlePrinterDevice(name: profile.name, deviceId: profile.address),
        'usb' => UsbPrinterDevice(
          name: profile.name,
          identifier: profile.address,
          usbPlatform: profile.usbPlatform == 'desktop' ? UsbPlatform.desktop : UsbPlatform.android,
        ),
        _ => throw ArgumentError('Unsupported printer connection type.'),
      };
      await manager.connect(device);
      await manager.printTicket(ticket);
      await manager.disconnect();
    } finally {
      await manager.dispose();
    }
  }

  PrinterProfile? _findPrinter(List<PrinterProfile> profiles, bool Function(PrinterProfile) test) {
    for (final profile in profiles) {
      if (test(profile)) return profile;
    }
    return null;
  }

  String _money(int minor) => 'Rs ${(minor / 100).toStringAsFixed(2)}';
  String _qty(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0) : value.toStringAsFixed(2);
  String _date(String value) => DateTime.tryParse(value)?.toLocal().toString() ?? value;
}
