import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pos_pro/core/database/pos_database.dart';
import 'package:pos_pro/features/billing/refund_repository.dart';

void main() {
  late Directory directory;
  late Database raw;
  late PosDatabase database;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('pos-pro-refund-test-');
    raw = await openDatabase('${directory.path}/refund.db',
      version: PosDatabase.schemaVersion,
      onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) => PosDatabase.createSchemaForTesting(db));
    database = PosDatabase.forTesting(raw);

    final now = DateTime.now().toUtc().toIso8601String();
    await raw.insert('businesses', {
      'id': 'business-1', 'name': 'Refund Test', 'currency_code': 'PKR',
      'locale': 'en_PK', 'created_at': now,
    });
    await raw.insert('branches', {
      'id': 'branch-1', 'business_id': 'business-1', 'name': 'Main',
      'code': 'MAIN', 'is_active': 1,
    });
    await raw.insert('roles', {'id': 'manager-role', 'name': 'Manager'});
    await raw.insert('permissions', {
      'id': 'sales.refund', 'code': 'sales.refund', 'description': 'Refund',
    });
    await raw.insert('role_permissions', {
      'role_id': 'manager-role', 'permission_id': 'sales.refund',
    });
    await raw.insert('users', {
      'id': 'manager-1', 'branch_id': 'branch-1', 'display_name': 'Manager',
      'username': 'manager', 'pin_hash': 'hash', 'is_active': 1, 'created_at': now,
    });
    await raw.insert('user_roles', {'user_id': 'manager-1', 'role_id': 'manager-role'});
    await raw.insert('cash_drawers', {
      'id': 'drawer-1', 'branch_id': 'branch-1', 'name': 'Main', 'is_active': 1,
    });
    await raw.insert('shifts', {
      'id': 'shift-1', 'drawer_id': 'drawer-1', 'cashier_id': 'manager-1',
      'opened_at': now, 'opening_cash_minor': 10000, 'status': 'open',
    });
    await raw.insert('orders', {
      'id': 'order-1', 'branch_id': 'branch-1', 'order_no': 1,
      'order_type': 'takeaway', 'source': 'pos', 'status': 'completed',
      'opened_at': now, 'updated_at': now,
    });
    await raw.insert('bills', {
      'id': 'bill-1', 'branch_id': 'branch-1', 'order_id': 'order-1',
      'bill_no': 1, 'subtotal_minor': 10000, 'discount_minor': 0,
      'tax_minor': 0, 'service_charge_minor': 0, 'total_minor': 10000,
      'status': 'paid', 'created_at': now, 'posted_at': now,
    });
    await raw.insert('payments', {
      'id': 'payment-cash', 'bill_id': 'bill-1', 'shift_id': 'shift-1',
      'method': 'cash', 'amount_minor': 6000, 'status': 'captured', 'received_at': now,
    });
    await raw.insert('payments', {
      'id': 'payment-card', 'bill_id': 'bill-1', 'shift_id': 'shift-1',
      'method': 'card', 'amount_minor': 4000, 'status': 'captured', 'received_at': now,
    });
  });

  tearDown(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  test('partial and full split-payment refunds are audited and cash tracked', () async {
    final repository = RefundRepository(database);
    final payments = await repository.payments('bill-1', 'branch-1');
    expect(payments, hasLength(2));

    await repository.refund(
      branchId: 'branch-1', billId: 'bill-1', paymentId: 'payment-cash',
      actorId: 'manager-1', amountMinor: 2500, reason: 'Customer returned item',
    );
    expect((await raw.query('bills')).single['status'], 'partially_refunded');
    expect((await raw.query('cash_transactions')).single['type'], 'cash_paid_out');

    await expectLater(repository.refund(
      branchId: 'branch-1', billId: 'bill-1', paymentId: 'payment-cash',
      actorId: 'manager-1', amountMinor: 4000, reason: 'Over the remaining payment',
    ), throwsStateError);

    await repository.refund(
      branchId: 'branch-1', billId: 'bill-1', paymentId: 'payment-cash',
      actorId: 'manager-1', amountMinor: 3500, reason: 'Remaining cash refund',
    );
    await repository.refund(
      branchId: 'branch-1', billId: 'bill-1', paymentId: 'payment-card',
      actorId: 'manager-1', amountMinor: 4000, reason: 'Card payment reversed',
    );

    expect((await raw.query('bills')).single['status'], 'refunded');
    expect(await raw.rawQuery('SELECT SUM(amount_minor) AS total FROM refunds'),
      [containsPair('total', 10000)]);
    expect(await raw.query('cash_transactions'), hasLength(2));
    expect(await raw.query('audit_logs', where: "action='bill_refunded'"), hasLength(3));
    expect(await raw.query('sync_outbox', where: "aggregate_type='bill_refund'"), hasLength(3));
  });

  test('refund cannot be processed by a staff member without refund permission', () async {
    await raw.insert('users', {
      'id': 'cashier-1', 'branch_id': 'branch-1', 'display_name': 'Cashier',
      'username': 'cashier', 'pin_hash': 'hash', 'is_active': 1,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await expectLater(RefundRepository(database).refund(
      branchId: 'branch-1', billId: 'bill-1', paymentId: 'payment-cash',
      actorId: 'cashier-1', amountMinor: 1000, reason: 'Unauthorized refund',
    ), throwsStateError);
    expect(await raw.query('refunds'), isEmpty);
  });
}
