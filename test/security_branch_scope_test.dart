import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/core/database/active_branch.dart';
import 'package:pos_pro/features/security/security_repository.dart';
import 'package:pos_pro/features/shifts/shift_repository.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late Database raw;
  late PosDatabase database;
  late SecurityRepository security;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('pos-pro-branch-security-');
    raw = await openDatabase(
      '${directory.path}/test.db',
      version: PosDatabase.schemaVersion,
      onCreate: (db, version) => PosDatabase.createSchemaForTesting(db),
    );
    database = PosDatabase.forTesting(raw);
    security = SecurityRepository(database);

    await raw.insert('businesses', {
      'id': 'business-1', 'name': 'Test Restaurant', 'currency_code': 'PKR',
      'locale': 'en_PK', 'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    for (final branch in ['branch-a', 'branch-b']) {
      await raw.insert('branches', {
        'id': branch, 'business_id': 'business-1', 'name': branch,
        'code': branch.toUpperCase(), 'is_active': 1,
      });
    }
    await raw.insert('roles', {'id': 'owner-role', 'name': 'Owner'});
    await raw.insert('permissions', {
      'id': 'dashboard.view', 'code': 'dashboard.view', 'description': 'View dashboard',
    });
    final now = DateTime.now().toUtc().toIso8601String();
    await raw.insert('users', {
      'id': 'user-a', 'branch_id': 'branch-a', 'display_name': 'Owner A',
      'username': 'owner', 'pin_hash': PinHasher.hash('Password-A-123'),
      'is_active': 1, 'created_at': now,
    });
    await raw.insert('users', {
      'id': 'user-b', 'branch_id': 'branch-b', 'display_name': 'Owner B',
      'username': 'owner', 'pin_hash': PinHasher.hash('Password-B-123'),
      'is_active': 1, 'created_at': now,
    });
    await raw.insert('user_roles', {'user_id': 'user-a', 'role_id': 'owner-role'});
    await raw.insert('user_roles', {'user_id': 'user-b', 'role_id': 'owner-role'});
    await raw.insert('role_permissions', {
      'role_id': 'owner-role', 'permission_id': 'dashboard.view',
    });
    await raw.insert('cash_drawers', {
      'id': 'drawer-a', 'branch_id': 'branch-a', 'name': 'Main', 'is_active': 1,
    });
    await raw.insert('cash_drawers', {
      'id': 'drawer-b', 'branch_id': 'branch-b', 'name': 'Main', 'is_active': 1,
    });
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test('active branch resolver follows the selected branch and ignores inactive branches', () async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('pos_pro_active_branch_id', 'branch-b');
    expect(await ActiveBranch.resolve(database), 'branch-b');
    await raw.update('branches', {'is_active': 0},
      where: 'id = ?', whereArgs: ['branch-b']);
    expect(await ActiveBranch.resolve(database), 'branch-a');
    expect(preferences.getString('pos_pro_active_branch_id'), 'branch-a');
  });

  test('same username in another branch cannot authenticate this branch', () async {
    expect(
      (await security.authenticate('branch-a', 'owner', 'Password-A-123'))?['id'],
      'user-a',
    );
    expect(
      await security.authenticate('branch-a', 'owner', 'Password-B-123'),
      isNull,
    );
    expect(
      (await security.authenticate('branch-b', 'owner', 'Password-B-123'))?['id'],
      'user-b',
    );
  });

  test('permission checks reject a user from a different active branch', () async {
    expect(await security.hasPermission('branch-a', 'user-a', 'dashboard.view'), isTrue);
    expect(await security.hasPermission('branch-a', 'user-b', 'dashboard.view'), isFalse);
    expect(await security.hasPermission('branch-b', 'user-b', 'dashboard.view'), isTrue);
  });

  test('the last active owner cannot be deactivated', () async {
    await expectLater(
      security.active('branch-a', 'user-a', false),
      throwsStateError,
    );
    final rows = await raw.query(
      'users',
      columns: ['is_active'],
      where: 'id = ?',
      whereArgs: ['user-a'],
    );
    expect(rows.single['is_active'], 1);
  });

  test('inactive owner is recoverable when no active staff remain', () async {
    await raw.update(
      'users',
      {'is_active': 0},
      where: 'branch_id = ?',
      whereArgs: ['branch-a'],
    );
    await security.ensureDefaults('branch-a');
    final rows = await raw.query(
      'users',
      columns: ['is_active'],
      where: 'id = ?',
      whereArgs: ['user-a'],
    );
    expect(rows.single['is_active'], 1);
  });

  test('cashier shift requires the branch username and full staff password', () async {
    final shifts = ShiftRepository(database);
    await expectLater(
      shifts.openShift(
        drawerId: 'drawer-a', branchId: 'branch-a',
        cashierUsername: 'owner', cashierPassword: 'Password-B-123',
        confirmPassword: 'Password-B-123', openingCashMinor: 10000,
      ),
      throwsStateError,
    );
    await shifts.openShift(
      drawerId: 'drawer-a', branchId: 'branch-a',
      cashierUsername: 'owner', cashierPassword: 'Password-A-123',
      confirmPassword: 'Password-A-123', openingCashMinor: 10000,
    );
    final rows = await raw.query('shifts', where: 'drawer_id=?', whereArgs: ['drawer-a']);
    expect(rows.single['cashier_id'], 'user-a');
  });
}
