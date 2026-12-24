import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

import 'printer_repository.dart';

class PosPrinterService {
  Future<List<PrinterDevice>> discover() async {
    final manager = PrinterManager();
    try {
      return await manager.scanPrinters(timeout: const Duration(seconds: 7));
    } finally {
      await manager.dispose();
    }
  }

  Future<void> testPrint(PrinterProfile profile) async {
    final manager = PrinterManager();
    try {
      final device = switch (profile.connectionType) {
        'network' => NetworkPrinterDevice(
          name: profile.name, host: profile.address, port: profile.port),
        'bluetooth' => BluetoothPrinterDevice(
          name: profile.name, address: profile.address),
        'ble' => BlePrinterDevice(
          name: profile.name, deviceId: profile.address),
        'usb' => UsbPrinterDevice(
          name: profile.name,
          identifier: profile.address,
          usbPlatform: profile.usbPlatform == 'desktop'
              ? UsbPlatform.desktop
              : UsbPlatform.android),
        _ => throw ArgumentError('Unsupported printer type.'),
      };
      await manager.connect(device);
      final paper = profile.paperWidth == 58 ? PaperSize.mm58 : PaperSize.mm80;
      final ticket = await Ticket.create(paper);
      ticket.text('POS PRO', align: PrintAlign.center,
        style: const PrintTextStyle(bold: true, height: TextSize.size2, width: TextSize.size2));
      ticket.separator();
      ticket.text('PRINTER TEST', align: PrintAlign.center,
        style: const PrintTextStyle(bold: true));
      ticket.text(profile.name, align: PrintAlign.center);
      ticket.text('Connection: ${profile.connectionType.toUpperCase()}');
      ticket.text('Paper: ${profile.paperWidth}mm');
      ticket.text(DateTime.now().toLocal().toString());
      ticket.separator();
      ticket.text('If this prints clearly, setup is OK.', align: PrintAlign.center);
      ticket.feed(2);
      ticket.cut();
      await manager.printTicket(ticket);
      await manager.disconnect();
    } finally {
      await manager.dispose();
    }
  }
}
