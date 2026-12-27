import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/security/security_repository.dart';

void main() {
  late Directory temp;
  late Database raw;
  late SecurityRepository security;

  setUpAll(() { sqfliteFfiInit(); databaseFactory = databaseFactoryFfi; });
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-pro-audit-backfill-');
    raw = await openDatabase('${temp.path}/audit.db', version: 1, onCreate: (db, version) async {
      await db.execute('CREATE TABLE branches (id TEXT PRIMARY KEY)');
      await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY, branch_id TEXT, display_name TEXT, pin_hash TEXT, is_active INTEGER, created_at TEXT)');
      await db.execute('CREATE TABLE roles (id TEXT PRIMARY KEY, name TEXT UNIQUE)');
      await db.execute('CREATE TABLE permissions (id TEXT PRIMARY KEY, code TEXT UNIQUE, description TEXT)');
      await db.execute('CREATE TABLE user_roles (user_id TEXT, role_id TEXT)');
      await db.execute('CREATE TABLE role_permissions (role_id TEXT, permission_id TEXT)');
      await db.execute('CREATE TABLE order_takers (id TEXT PRIMARY KEY, branch_id TEXT, user_id TEXT, display_name TEXT, is_active INTEGER)');
      await db.execute('CREATE TABLE audit_logs (id TEXT PRIMARY KEY, branch_id TEXT, actor_id TEXT, action TEXT, entity_type TEXT, entity_id TEXT, reason TEXT, details_json TEXT, created_at TEXT)');
      await db.execute('CREATE TABLE app_settings (id TEXT PRIMARY KEY, branch_id TEXT, setting_key TEXT, setting_value TEXT, updated_at TEXT, UNIQUE(branch_id,setting_key))');
      await db.execute('CREATE TABLE bills (id TEXT PRIMARY KEY, branch_id TEXT, bill_no INTEGER, total_minor INTEGER, status TEXT, created_at TEXT, posted_at TEXT)');
      await db.execute('CREATE TABLE payments (id TEXT PRIMARY KEY, bill_id TEXT, shift_id TEXT, received_at TEXT)');
      await db.execute('CREATE TABLE shifts (id TEXT PRIMARY KEY, cashier_id TEXT)');
      await db.execute('CREATE TABLE bill_orders (id TEXT PRIMARY KEY, bill_id TEXT, order_id TEXT)');
      await db.execute('CREATE TABLE orders (id TEXT PRIMARY KEY, branch_id TEXT, order_no INTEGER, source TEXT, opened_at TEXT, table_id TEXT, order_taker_id TEXT)');
      await db.execute('CREATE TABLE order_items (id TEXT PRIMARY KEY, order_id TEXT, added_by TEXT)');
      await db.execute('CREATE TABLE kot_tickets (id TEXT PRIMARY KEY, order_id TEXT)');
      await db.insert('branches', {'id':'branch-1'});
      await db.insert('users', {'id':'owner-1','branch_id':'branch-1','display_name':'Owner','is_active':1,'created_at':'2026-01-01'});
      await db.insert('users', {'id':'cashier-1','branch_id':'branch-1','display_name':'Cashier One','is_active':1,'created_at':'2026-01-02'});
      await db.insert('order_takers', {'id':'taker-1','branch_id':'branch-1','user_id':'cashier-1','display_name':'Cashier One','is_active':1});
      await db.insert('shifts', {'id':'shift-1','cashier_id':'cashier-1'});
      await db.insert('bills', {'id':'bill-1','branch_id':'branch-1','bill_no':5,'total_minor':10000,'status':'paid','created_at':'2026-01-02T10:00:00Z','posted_at':'2026-01-02T10:10:00Z'});
      await db.insert('payments', {'id':'payment-1','bill_id':'bill-1','shift_id':'shift-1','received_at':'2026-01-02T10:10:00Z'});
      await db.insert('orders', {'id':'order-1','branch_id':'branch-1','order_no':9,'source':'waiter','opened_at':'2026-01-02T09:55:00Z','table_id':'table-1','order_taker_id':'taker-1'});
      await db.insert('bill_orders', {'id':'bo-1','bill_id':'bill-1','order_id':'order-1'});
      await db.insert('order_items', {'id':'item-1','order_id':'order-1','added_by':'cashier-1'});
      await db.insert('kot_tickets', {'id':'kot-1','order_id':'order-1'});
    });
    security = SecurityRepository(PosDatabase.forTesting(raw));
  });

  tearDown(() async { await raw.close(); if (await temp.exists()) await temp.delete(recursive:true); });

  test('imports previous bill, payment and order history once with staff attribution', () async {
    await security.ensureDefaults('branch-1');
    await security.ensureDefaults('branch-1');
    final events = await raw.query('audit_logs');
    final billCreated = events.singleWhere((e) => e['action']=='bill_created');
    final billSettled = events.singleWhere((e) => e['action']=='bill_settled');
    final orderSent = events.singleWhere((e) => e['action']=='order_sent_to_kitchen');
    expect(billCreated['actor_id'], 'cashier-1');
    expect(billSettled['actor_id'], 'cashier-1');
    expect(orderSent['actor_id'], 'cashier-1');
    expect(events.where((e) => e['action']=='bill_created'), hasLength(1));
    expect(events.where((e) => e['action']=='order_sent_to_kitchen'), hasLength(1));
    expect((await raw.query('app_settings', where:'setting_key=?', whereArgs:['audit_backfill_v1'])), hasLength(1));
  });
}
