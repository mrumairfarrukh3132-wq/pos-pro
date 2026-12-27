import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/database/database_provider.dart';
import '../../core/widgets/pos_navigation.dart';
import '../settings/restaurant_profile_provider.dart';
import 'qr_ordering_service.dart';
import '../../core/widgets/pos_motion.dart';

class QrMenuScreen extends ConsumerStatefulWidget {
  const QrMenuScreen({super.key});
  @override
  ConsumerState<QrMenuScreen> createState() => _QrMenuScreenState();
}

class _QrMenuScreenState extends ConsumerState<QrMenuScreen> {
  QrOrderingService? _service;
  List<Map<String, Object?>> _tables = [];
  Map<String, String> _tokens = {};
  String? _baseUrl;
  String? _branchId;
  final _warningUr = TextEditingController();
  final _warningEn = TextEditingController();
  bool _loading = true;
  bool _starting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final service = QrOrderingService(db);
      final warningRows = await db.raw.query('app_settings',
        where: 'branch_id=? AND setting_key IN (?,?)',
        whereArgs: [profile.branchId, 'qr_warning_ur', 'qr_warning_en']);
      final warningMap = {for (final row in warningRows) row['setting_key'] as String: row['setting_value'] as String};
      _warningUr.text = warningMap['qr_warning_ur'] ?? 'آرڈر جمع کروانے سے پہلے اسے اچھی طرح چیک کر لیں۔ آرڈر جمع ہونے کے بعد آپ خود اسے منسوخ یا تبدیل نہیں کر سکیں گے۔ کسی درستگی کے لیے ریسٹورنٹ کے عملے سے رابطہ کریں۔';
      _warningEn.text = warningMap['qr_warning_en'] ?? 'Please review your order carefully before submitting. Once placed, you cannot cancel or change it yourself. Contact restaurant staff if a correction is needed.';
      final tables = await db.raw.rawQuery('''
        SELECT t.id,t.name,t.capacity,h.name AS hall_name
        FROM dining_tables t JOIN halls h ON h.id=t.hall_id
        WHERE h.branch_id=? ORDER BY h.sort_order,t.name
      ''', [profile.branchId]);
      final tokens = <String, String>{};
      for (final table in tables) {
        tokens[table['id'] as String] = await service.tokenForTable(
          profile.branchId, table['id'] as String,
        );
      }
      if (!mounted) return;
      setState(() {
        _service = service;
        _branchId = profile.branchId;
        _tables = tables;
        _tokens = tokens;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  Future<void> _saveWarnings() async {
    if (_service == null || _branchId == null) return;
    if (_warningUr.text.trim().isEmpty || _warningEn.text.trim().isEmpty) {
      setState(() => _error = 'Urdu aur English dono warning text required hain.');
      return;
    }
    final db = await ref.read(posDatabaseProvider.future);
    final now = DateTime.now().toUtc().toIso8601String();
    for (final entry in <String, String>{'qr_warning_ur': _warningUr.text.trim(), 'qr_warning_en': _warningEn.text.trim()}.entries) {
      final rows = await db.raw.query('app_settings', where: 'branch_id=? AND setting_key=?', whereArgs: [_branchId, entry.key], limit: 1);
      if (rows.isEmpty) {
        await db.raw.insert('app_settings', {'id': DateTime.now().microsecondsSinceEpoch.toString() + entry.key, 'branch_id': _branchId, 'setting_key': entry.key, 'setting_value': entry.value, 'updated_at': now});
      } else {
        await db.raw.update('app_settings', {'setting_value': entry.value, 'updated_at': now}, where: 'branch_id=? AND setting_key=?', whereArgs: [_branchId, entry.key]);
      }
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Customer QR warning saved.')));
  }

  Future<void> _start() async {
    if (_service == null) return;
    setState(() { _starting = true; _error = null; });
    try {
      final url = await _service!.start();
      if (mounted) setState(() { _baseUrl = url; _starting = false; });
    } catch (error) {
      if (mounted) setState(() { _error = error.toString(); _starting = false; });
    }
  }

  Future<void> _stop() async {
    await _service?.stop();
    if (mounted) setState(() => _baseUrl = null);
  }

  @override
  void dispose() {
    _warningUr.dispose();
    _warningEn.dispose();
    // Keep the LAN server alive while this POS process remains open so printed
    // table QR codes continue to work when staff navigate to other screens.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    drawer: const PosNavigationDrawer(),
    bottomNavigationBar: const PosBottomNavigationBar(),
    appBar: AppBar(leading: const PosMenuButton(), title: const Text('QR self-ordering'), actions: [const LiquidHeart(initialValue: true), const SizedBox(width: 8)]),
    body: _loading
      ? const Center(child: CircularProgressIndicator())
      : ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Customer self-ordering', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    const Text('POS PRO phone ko Wi-Fi/hotspot par local QR menu server banata hai. Customer ka phone bhi isi Wi-Fi/hotspot par connected hona chahiye. App ko orders receive karne ke liye open rakhein.'),
                    const SizedBox(height: 12),
                    TextField(controller: _warningUr, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Customer warning • Urdu', helperText: 'Owner yahan customer ki warning edit kar sakta hai.')),
                    const SizedBox(height: 8),
                    TextField(controller: _warningEn, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Customer warning • English')),
                    Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: _saveWarnings, icon: const Icon(Icons.save_outlined), label: const Text('Save warning text'))),
                    const SizedBox(height: 8),
                    if (_baseUrl == null)
                      FilledButton.icon(
                        onPressed: _starting ? null : _start,
                        icon: _starting
                          ? const SizedBox(width: 18,height: 18,child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.wifi_tethering_rounded),
                        label: Text(_starting ? 'Starting local server...' : 'Start QR Menu Server'),
                      )
                    else ...[
                      Row(children: [
                        const Icon(Icons.wifi, color: Colors.green),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('QR menu server is running')),
                        TextButton(onPressed: _stop, child: const Text('Stop')),
                      ]),
                      SelectableText(_baseUrl!),
                      TextButton.icon(
                        onPressed: () => Clipboard.setData(ClipboardData(text: _baseUrl!)),
                        icon: const Icon(Icons.copy_rounded),
                        label: const Text('Copy local address'),
                      ),
                    ],
                    if (_error != null)
                      Padding(padding: const EdgeInsets.only(top: 10),
                        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text('Table QR codes', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const Text('Har table ka alag QR hai. Customer ka order usi table ke naam ke saath KOT mein jayega.'),
            const SizedBox(height: 12),
            if (_tables.isEmpty)
              const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('Pehle Tables & Halls mein tables create karein.'))),
            for (final table in _tables)
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      if (_baseUrl != null)
                        QrImageView(
                          data: '$_baseUrl/t/${_tokens[table['id']]}',
                          size: 116,
                          backgroundColor: Colors.white,
                          padding: const EdgeInsets.all(8),
                        )
                      else
                        Container(
                          width: 116,height: 116,
                          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest,borderRadius: BorderRadius.circular(12)),
                          child: const Icon(Icons.qr_code_2_rounded,size: 56),
                        ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${table['hall_name']} • ${table['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                            Text('${table['capacity']} seats'),
                            if (_baseUrl != null)
                              TextButton.icon(
                                onPressed: () => Clipboard.setData(ClipboardData(text: '$_baseUrl/t/${_tokens[table['id']]}')),
                                icon: const Icon(Icons.copy_rounded),
                                label: const Text('Copy table link'),
                              )
                            else
                              const Text('Start server to display QR'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
  );
}
