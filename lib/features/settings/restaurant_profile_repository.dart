import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/database/pos_database.dart';
import '../../core/database/demo_data_seeder.dart';
import '../security/security_repository.dart';

class RestaurantProfile {
  const RestaurantProfile({
    required this.businessId,
    required this.branchId,
    required this.name,
    required this.address,
    required this.phone,
    required this.currencyCode,
  });

  final String businessId;
  final String branchId;
  final String name;
  final String address;
  final String phone;
  final String currencyCode;

  factory RestaurantProfile.fromRows(
    Map<String, Object?> business,
    Map<String, Object?> branch,
  ) {
    return RestaurantProfile(
      businessId: business['id']! as String,
      branchId: branch['id']! as String,
      name: business['name']! as String,
      address: business['address'] as String? ?? '',
      phone: business['phone'] as String? ?? '',
      currencyCode: business['currency_code']! as String,
    );
  }
}

class RestaurantProfileRepository {
  RestaurantProfileRepository(this._database);

  final PosDatabase _database;
  static const _uuid = Uuid();

  Future<RestaurantProfile> loadOrCreate() async {
    final db = _database.raw;
    final businesses = await db.query('businesses', limit: 1);
    if (businesses.isEmpty) {
      final now = DateTime.now().toUtc().toIso8601String();
      final businessId = _uuid.v4();
      final branchId = _uuid.v4();
      final drawerId = _uuid.v4();

      await _database.transaction((txn) async {
        await txn.insert('businesses', {
          'id': businessId,
          'name': 'My Restaurant',
          'currency_code': 'PKR',
          'locale': 'en_PK',
          'created_at': now,
        });
        await txn.insert('branches', {
          'id': branchId,
          'business_id': businessId,
          'name': 'Main Branch',
          'code': 'MAIN',
          'is_active': 1,
        });
        await txn.insert('cash_drawers', {
          'id': drawerId,
          'branch_id': branchId,
          'name': 'Main Cash Drawer',
          'is_active': 1,
        });
        await txn.insert('app_settings', {
          'id': _uuid.v4(),
          'branch_id': branchId,
          'setting_key': 'theme_mode',
          'setting_value': 'system',
          'updated_at': now,
        });
      });
    }

    final business = (await db.query('businesses', limit: 1)).first;
    final branchRows = await db.query(
      'branches',
      where: 'business_id = ? AND is_active = 1',
      whereArgs: [business['id']],
      orderBy: 'name',
    );
    if (branchRows.isEmpty) throw StateError('Restaurant branch is missing from the local database.');
    final prefs = await SharedPreferences.getInstance();
    final selectedId = prefs.getString('pos_pro_active_branch_id');
    final selected = branchRows.where((row) => row['id'] == selectedId);
    final branch = selected.isNotEmpty ? selected.first : branchRows.first;
    await prefs.setString('pos_pro_active_branch_id', branch['id']! as String);
    await SecurityRepository(_database).ensureDefaults(branch['id']! as String);
    await DemoDataSeeder.seedIfEmpty(_database, branch['id']! as String);
    return RestaurantProfile.fromRows(business, branch);
  }

  Future<void> save(RestaurantProfile profile) async {
    final name = profile.name.trim();
    if (name.isEmpty) {
      throw ArgumentError('Restaurant name is required.');
    }
    final currency = profile.currencyCode.trim().toUpperCase();
    if (currency.length != 3) {
      throw ArgumentError('Currency must be a 3-letter code, e.g. PKR.');
    }

    await _database.raw.update(
      'businesses',
      {
        'name': name,
        'address': profile.address.trim(),
        'phone': profile.phone.trim(),
        'currency_code': currency,
      },
      where: 'id = ?',
      whereArgs: [profile.businessId],
    );
  }
}
