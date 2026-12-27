import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/security/security_repository.dart';

void main() {
  late Directory temp;
  late Database raw;
  late SecurityRepository security;
  const branchId = 'branch-1';
  const ownerRoleId = 'role-owner';
  const cashierRoleId = 'role-cashier';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-pro-security-');
    raw = await openDatabase('${temp.path}/security.db', version: 1, onCreate: (db, version) async {
      await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, branch_id TEXT, display_name TEXT, pin_hash TEXT, is_active INTEGER, created_at TEXT)');
      await db.execute('CREATE TABLE roles (id TEXT PRIMARY KEY, name TEXT)');
      await db.execute('CREATE TABLE user_roles (user_id TEXT, role_id TEXT, PRIMARY KEY(user_id,role_id))');
      await db.execute('CREATE TABLE order_takers (id TEXT PRIMARY KEY, branch_id TEXT, user_id TEXT, display_name TEXT, is_active INTEGER)');
      await db.execute('CREATE TABLE audit_logs (id TEXT PRIMARY KEY, branch_id TEXT, actor_id TEXT, action TEXT, entity_type TEXT, entity_id TEXT, reason TEXT, details_json TEXT, created_at TEXT)');
      await db.insert('roles', {'id': ownerRoleId, 'name': 'Owner'});
      await db.insert('roles', {'id': cashierRoleId, 'name': 'Cashier'});
    });
    security = SecurityRepository(PosDatabase.forTesting(raw));
  });

  tearDown(() async {
    await raw.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('owner creates staff, staff changes own password, owner resets it', () async {
    const initial = 'Initial@12345';
    const changed = 'Changed@12345';
    const reset = 'Reset@12345';
    await security.addUser(branchId, 'Owner Account', 'Owner@12345', ownerRoleId);
    await security.addUser(branchId, 'Cashier One', initial, cashierRoleId);
    final staff = (await raw.query('users', where: 'display_name=?', whereArgs: ['Cashier One'])).single;
    final staffId = staff['id'] as String;

    expect(await security.authenticate(staffId, initial), isNotNull);
    await security.changeActiveUserPassword(branchId, staffId, initial, changed);
    expect(await security.authenticate(staffId, initial), isNull);
    expect(await security.authenticate(staffId, changed), isNotNull);

    await security.resetPassword(branchId, staffId, reset);
    expect(await security.authenticate(staffId, changed), isNull);
    expect(await security.authenticate(staffId, reset), isNotNull);
    final events = await raw.query('audit_logs');
    expect(events.map((e) => e['action']), containsAll(['staff_created','own_password_changed','staff_password_reset']));
  });

  test('audit event excludes secret fields and can be queried with staff identity', () async {
    await security.addUser(branchId, 'Owner Account', 'Owner@12345', ownerRoleId);
    final owner = (await raw.query('users', where: 'display_name=?', whereArgs: ['Owner Account'])).single;
    await security.recordActivity(
      branchId: branchId, actorId: owner['id'] as String,
      action: 'screen_opened', entityType: 'screen', entityId: '/kot',
      details: {'route': '/kot', 'password': 'must-not-be-stored', 'billNo': 12},
    );
    final logs = await security.audit(branchId);
    final screenEvent = logs.firstWhere((e) => e['action'] == 'screen_opened');
    expect(screenEvent['actor_name'], 'Owner Account');
    expect(screenEvent['entity_id'], '/kot');
    expect(screenEvent['details_json'].toString(), contains('billNo'));
    expect(screenEvent['details_json'].toString(), isNot(contains('must-not-be-stored')));
  });
}
