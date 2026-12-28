import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class BillingLayoutSettings {
  const BillingLayoutSettings({
    this.tileScale = 1,
    this.billPosition = 'right',
    this.billExtent = 320,
    this.itemOrder = const [],
  });

  final double tileScale;
  final String billPosition;
  final double billExtent;
  final List<String> itemOrder;

  static const _key = 'pos_pro_billing_layout_v1';

  factory BillingLayoutSettings.fromMap(Map<String, dynamic> map) {
    final position = map['billPosition'] as String? ?? 'right';
    return BillingLayoutSettings(
      tileScale: ((map['tileScale'] as num?)?.toDouble() ?? 1).clamp(.75, 1.5).toDouble(),
      billPosition: const ['right','left','top','bottom'].contains(position) ? position : 'right',
      billExtent: ((map['billExtent'] as num?)?.toDouble() ?? 320).clamp(220, 520).toDouble(),
      itemOrder: (map['itemOrder'] as List<dynamic>? ?? []).whereType<String>().toList(),
    );
  }

  Map<String, Object> toMap() => {
    'tileScale': tileScale,
    'billPosition': billPosition,
    'billExtent': billExtent,
    'itemOrder': itemOrder,
  };

  static Future<BillingLayoutSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return const BillingLayoutSettings();
    try {
      return BillingLayoutSettings.fromMap(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const BillingLayoutSettings();
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(toMap()));
  }
}
