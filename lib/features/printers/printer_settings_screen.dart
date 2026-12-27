import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:unified_esc_pos_printer/unified_esc_pos_printer.dart';

import '../../core/database/database_provider.dart';
import '../../core/database/pos_database.dart';
import 'printer_repository.dart';
import 'printer_service.dart';
import '../../core/widgets/pos_navigation.dart';

class PrinterSettingsScreen extends ConsumerStatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  ConsumerState<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends ConsumerState<PrinterSettingsScreen> {
  PrinterRepository? _repository;
  Future<List<PrinterProfile>>? _profilesFuture;
  final _service = PosPrinterService();
  List<PrinterDevice> _discovered = [];
  bool _scanning = false;
  String? _busyId;

  Future<Map<String, bool>> _loadDocumentOptions(PosDatabase database) async {
    final branchRows = await database.raw.query('branches', limit: 1);
    if (branchRows.isEmpty) return {};
    final branchId = branchRows.first['id'] as String;
    final rows = await database.raw.query('app_settings',
      where: 'branch_id=? AND setting_key LIKE ?',
      whereArgs: [branchId, 'print_%']);
    final values = {for (final row in rows) row['setting_key'] as String: row['setting_value'] == '1'};
    return {
      'print_bill_show_times': values['print_bill_show_times'] ?? true,
      'print_bill_show_item_times': values['print_bill_show_item_times'] ?? true,
      'print_kot_show_times': values['print_kot_show_times'] ?? true,
      'print_kot_show_prep_time': values['print_kot_show_prep_time'] ?? true,
    };
  }

  Future<void> _saveDocumentOption(PosDatabase database, String key, bool value) async {
    final branchRows = await database.raw.query('branches', limit: 1);
    if (branchRows.isEmpty) return;
    final branchId = branchRows.first['id'] as String;
    final rows = await database.raw.query('app_settings',
      where: 'branch_id=? AND setting_key=?', whereArgs: [branchId, key], limit: 1);
    final now = DateTime.now().toUtc().toIso8601String();
    if (rows.isEmpty) {
      await database.raw.insert('app_settings', {
        'id': DateTime.now().microsecondsSinceEpoch.toString() + key,
        'branch_id': branchId, 'setting_key': key, 'setting_value': value ? '1' : '0', 'updated_at': now,
      });
    } else {
      await database.raw.update('app_settings', {'setting_value': value ? '1' : '0', 'updated_at': now},
        where: 'branch_id=? AND setting_key=?', whereArgs: [branchId, key]);
    }
    if (mounted) setState(() {});
  }

  void _reload() {
    if (_repository != null && mounted) {
      setState(() => _profilesFuture = _repository!.load());
    }
  }

  String _deviceAddress(PrinterDevice device) => switch (device) {
    NetworkPrinterDevice(host: final host, port: final port) => '$host:$port',
    BluetoothPrinterDevice(address: final address) => address,
    BlePrinterDevice(deviceId: final id) => id,
    UsbPrinterDevice(identifier: final id) => id,
    _ => '',
  };

  String _type(PrinterDevice device) => switch (device.connectionType) {
    PrinterConnectionType.network => 'network',
    PrinterConnectionType.bluetooth => 'bluetooth',
    PrinterConnectionType.ble => 'ble',
    PrinterConnectionType.usb => 'usb',
  };

  Future<void> _scan() async {
    setState(() { _scanning = true; _discovered = []; });
    try {
      final devices = await _service.discover();
      if (!mounted) return;
      setState(() => _discovered = devices);
      _message(devices.isEmpty
          ? 'No printers found. For Wi-Fi printers, add the IP address manually.'
          : '${devices.length} printer(s) found.');
    } catch (error) {
      if (mounted) _message('Printer scan failed: $error');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _saveDiscovered(PrinterDevice device) async {
    final name = TextEditingController(text: device.name);
    var width = 80;
    var purpose = 'both';
    final type = _type(device);
    final address = device is NetworkPrinterDevice ? device.host : _deviceAddress(device);
    final usbPlatform = device is UsbPrinterDevice ? device.usbPlatform.name : null;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Save printer'),
          content: SizedBox(width: 420, child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Printer name')),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: Text('${type.toUpperCase()} • $address')),
              DropdownButtonFormField<int>(
                value: width,
                decoration: const InputDecoration(labelText: 'Paper width'),
                items: const [
                  DropdownMenuItem(value: 58, child: Text('58 mm')),
                  DropdownMenuItem(value: 80, child: Text('80 mm')),
                ],
                onChanged: (v) => setDialogState(() => width = v ?? 80),
              ),
              DropdownButtonFormField<String>(
                value: purpose,
                decoration: const InputDecoration(labelText: 'Use this printer for'),
                items: const [
                  DropdownMenuItem(value: 'bill', child: Text('Customer bills')),
                  DropdownMenuItem(value: 'kot', child: Text('Kitchen KOT')),
                  DropdownMenuItem(value: 'both', child: Text('Bills and KOT')),
                ],
                onChanged: (v) => setDialogState(() => purpose = v ?? 'both'),
              ),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (accepted == true) {
      try {
        await _repository!.save(
          branchId: await _repository!.branchId(),
          name: name.text,
          connectionType: type,
          address: address,
          port: device is NetworkPrinterDevice ? device.port : 9100,
          paperWidth: width,
          documentType: purpose,
          usbPlatform: usbPlatform,
        );
        _reload();
        if (mounted) _message('Printer saved.');
      } catch (error) {
        if (mounted) _message('Could not save printer: $error');
      }
    }
    name.dispose();
  }

  Future<void> _addNetworkPrinter() async {
    final name = TextEditingController(text: 'Network Printer');
    final host = TextEditingController();
    final port = TextEditingController(text: '9100');
    var width = 80;
    var purpose = 'both';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Wi-Fi / LAN printer'),
          content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Printer name')),
              TextField(controller: host, keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Printer IP address', hintText: '192.168.1.100')),
              TextField(controller: port, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'TCP port')),
              DropdownButtonFormField<int>(
                value: width,
                decoration: const InputDecoration(labelText: 'Paper width'),
                items: const [
                  DropdownMenuItem(value: 58, child: Text('58 mm')),
                  DropdownMenuItem(value: 80, child: Text('80 mm')),
                ],
                onChanged: (v) => setDialogState(() => width = v ?? 80),
              ),
              DropdownButtonFormField<String>(
                value: purpose,
                decoration: const InputDecoration(labelText: 'Use this printer for'),
                items: const [
                  DropdownMenuItem(value: 'bill', child: Text('Customer bills')),
                  DropdownMenuItem(value: 'kot', child: Text('Kitchen KOT')),
                  DropdownMenuItem(value: 'both', child: Text('Bills and KOT')),
                ],
                onChanged: (v) => setDialogState(() => purpose = v ?? 'both'),
              ),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (accepted == true) {
      try {
        await _repository!.save(
          branchId: await _repository!.branchId(),
          name: name.text,
          connectionType: 'network',
          address: host.text,
          port: int.parse(port.text),
          paperWidth: width,
          documentType: purpose,
        );
        _reload();
        if (mounted) _message('Network printer saved.');
      } catch (error) {
        if (mounted) _message('Could not save printer: $error');
      }
    }
    name.dispose();
    host.dispose();
    port.dispose();
  }

  Future<void> _test(PrinterProfile profile) async {
    setState(() => _busyId = profile.id);
    try {
      await _service.testPrint(profile);
      if (mounted) _message('Test ticket sent to ${profile.name}.');
    } catch (error) {
      if (mounted) _message('Printer test failed: $error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _delete(PrinterProfile profile) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove printer?'),
        content: Text('Remove ${profile.name} from saved printers?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirm == true) {
      await _repository!.delete(profile.id);
      _reload();
    }
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Bill & KOT settings')),
      body: ref.watch(posDatabaseProvider).when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Database error: $error')),
        data: (database) {
          _repository ??= PrinterRepository(database);
          _profilesFuture ??= _repository!.load();
          return FutureBuilder<List<PrinterProfile>>(
            future: _profilesFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) return Center(child: Text('Could not load printers: ${snapshot.error}'));
              final profiles = snapshot.data ?? [];
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  FutureBuilder<Map<String, bool>>(
                    future: _loadDocumentOptions(database),
                    builder: (context, optionsSnapshot) {
                      final options = optionsSnapshot.data ?? const <String, bool>{};
                      return Card(child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Bill & KOT print layout', style: Theme.of(context).textTheme.titleMedium),
                          const Text('Owner can choose which time details appear on printed slips.'),
                          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show bill date and time'), value: options['print_bill_show_times'] ?? true, onChanged: (v) => _saveDocumentOption(database, 'print_bill_show_times', v)),
                          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show each item order time on bill'), value: options['print_bill_show_item_times'] ?? true, onChanged: (v) => _saveDocumentOption(database, 'print_bill_show_item_times', v)),
                          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show order and KOT sent time'), value: options['print_kot_show_times'] ?? true, onChanged: (v) => _saveDocumentOption(database, 'print_kot_show_times', v)),
                          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show item preparation minutes on KOT'), value: options['print_kot_show_prep_time'] ?? true, onChanged: (v) => _saveDocumentOption(database, 'print_kot_show_prep_time', v)),
                        ]),
                      ));
                    },
                  ),
                  Card(child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Connect a thermal printer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      const Text('Discover Bluetooth, BLE and USB printers, or add a Wi-Fi/LAN printer using its IP address.'),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.icon(
                          onPressed: _scanning ? null : _scan,
                          icon: _scanning
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.bluetooth_searching),
                          label: Text(_scanning ? 'Scanning...' : 'Scan printers'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _addNetworkPrinter,
                          icon: const Icon(Icons.wifi),
                          label: const Text('Add Wi-Fi / LAN'),
                        ),
                      ]),
                    ]),
                  )),
                  if (_discovered.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text('Discovered devices', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 6),
                    ..._discovered.map((device) => Card(child: ListTile(
                      leading: Icon(switch (device.connectionType) {
                        PrinterConnectionType.network => Icons.wifi,
                        PrinterConnectionType.bluetooth => Icons.bluetooth_audio,
                        PrinterConnectionType.ble => Icons.bluetooth,
                        PrinterConnectionType.usb => Icons.usb,
                      }),
                      title: Text(device.name),
                      subtitle: Text('${device.connectionType.name.toUpperCase()} • ${_deviceAddress(device)}'),
                      trailing: IconButton(icon: const Icon(Icons.add_circle_outline),
                        onPressed: () => _saveDiscovered(device)),
                    ))),
                  ],
                  const SizedBox(height: 18),
                  Text('Saved printers', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  if (profiles.isEmpty)
                    const Card(child: Padding(
                      padding: EdgeInsets.all(18),
                      child: Text('No printers saved yet. Scan a Bluetooth/USB printer or add a network printer.'),
                    )),
                  ...profiles.map((profile) => Card(child: ListTile(
                    leading: Icon(switch (profile.connectionType) {
                      'network' => Icons.wifi,
                      'bluetooth' => Icons.bluetooth_audio,
                      'ble' => Icons.bluetooth,
                      _ => Icons.usb,
                    }),
                    title: Text(profile.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${profile.connectionType.toUpperCase()} • ${profile.address} • ${profile.paperWidth}mm • ${profile.documentType.toUpperCase()}'),
                    isThreeLine: true,
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'test') _test(profile);
                        if (value == 'delete') _delete(profile);
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(value: 'test', child: Text(_busyId == profile.id ? 'Testing...' : 'Test print')),
                        const PopupMenuItem(value: 'delete', child: Text('Remove')),
                      ],
                    ),
                  ))),
                  const SizedBox(height: 12),
                  const Text('Note: USB printing requires Android USB-OTG support. Network printers usually use TCP port 9100. Bluetooth printers must be paired/available and may ask for Android permissions.'),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
