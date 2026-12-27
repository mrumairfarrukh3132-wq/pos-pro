import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';

class PinHasher {
  static String hash(String pin) {
    final salt = const Uuid().v4().replaceAll('-', '');
    var bytes = utf8.encode('$salt:$pin');
    final key = utf8.encode(salt);
    for (var i = 0; i < 12000; i++) {
      bytes = Uint8List.fromList(Hmac(sha256, key).convert(bytes).bytes);
    }
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '$salt:$hex';
  }

  static bool verify(String pin, String stored) {
    final parts = stored.split(':');
    if (parts.length != 2 || parts[0].isEmpty ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(parts[1])) {
      return false;
    }
    var bytes = utf8.encode('${parts[0]}:$pin');
    final key = utf8.encode(parts[0]);
    for (var i = 0; i < 12000; i++) {
      bytes = Uint8List.fromList(Hmac(sha256, key).convert(bytes).bytes);
    }
    final value = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    var diff = value.length ^ parts[1].length;
    for (var i = 0; i < value.length; i++) {
      diff |= value.codeUnitAt(i) ^ parts[1].codeUnitAt(i);
    }
    return diff == 0;
  }
}

class SecurityRepository {
  SecurityRepository(this.database);
  final PosDatabase database;
  static const _uuid=Uuid();
  static const permissions=<String,String>{
    'dashboard.view':'View dashboard','sales.create':'Create sales','orders.create':'Create and send orders to kitchen',
    'sales.discount':'Apply discounts','sales.refund':'Process refunds',
    'kot.manage':'Manage kitchen tickets','kitchen.setup':'Configure kitchen stations','menu.manage':'Manage menu',
    'tables.manage':'Manage tables and halls','reports.view':'View reports',
    'shifts.manage':'Manage cash shifts','inventory.manage':'Manage inventory',
    'customers.manage':'Manage customers','users.manage':'Manage staff and roles',
    'settings.manage':'Change restaurant settings','audit.view':'View audit history',
  };
  String _hash(String pin) => PinHasher.hash(pin);

  bool verifyPin(String pin, String stored) => PinHasher.verify(pin, stored);

  Future<void> ensureDefaults(String branchId) async {
    await database.transaction((txn) async {
      // Legacy demo accounts must never remain usable as staff logins.
      await txn.rawUpdate("UPDATE users SET is_active = 0 WHERE branch_id = ? AND display_name LIKE 'DEMO • %'", [branchId]);
      for(final e in permissions.entries){
        await txn.insert('permissions',{'id':e.key,'code':e.key,'description':e.value},conflictAlgorithm:ConflictAlgorithm.ignore);
      }
      const presets=<String,List<String>>{
        'Owner':[],'Manager':['dashboard.view','sales.create','orders.create','sales.discount','sales.refund','kot.manage','kitchen.setup','menu.manage','tables.manage','reports.view','shifts.manage','inventory.manage','customers.manage'],
        'Cashier':['dashboard.view','sales.create','orders.create','customers.manage','shifts.manage'],'Kitchen':['kot.manage'],'Order Taker':['orders.create'],'Waiter':['orders.create'],
      };
      final managerRows = await txn.query('roles', where: 'name=?', whereArgs: ['Manager'], limit: 1);
      if (managerRows.isNotEmpty) {
        await txn.delete('role_permissions', where: 'role_id=? AND permission_id=?', whereArgs: [managerRows.first['id'], 'audit.view']);
      }
      for(final e in presets.entries){
        final rows=await txn.query('roles',where:'name=?',whereArgs:[e.key],limit:1);
        final id=rows.isEmpty?_uuid.v4():rows.first['id'] as String;
        if(rows.isEmpty)await txn.insert('roles',{'id':id,'name':e.key});
        final codes=e.key=='Owner'?permissions.keys:e.value;
        for(final code in codes){
          await txn.insert('role_permissions',{'role_id':id,'permission_id':code},conflictAlgorithm:ConflictAlgorithm.ignore);
        }
      }
      final assigned=await txn.rawQuery("""
        SELECT COUNT(*) AS n FROM user_roles ur
        JOIN users u ON u.id=ur.user_id WHERE u.branch_id=?
      """,[branchId]);
      if((assigned.first['n'] as int)==0){
        final firstUsers=await txn.query('users',where:'branch_id=? AND is_active=1',whereArgs:[branchId],orderBy:'created_at ASC',limit:1);
        final ownerRole=await txn.query('roles',where:'name=?',whereArgs:['Owner'],limit:1);
        if(firstUsers.isNotEmpty&&ownerRole.isNotEmpty){
          await txn.insert('user_roles',{'user_id':firstUsers.first['id'],'role_id':ownerRole.first['id']},conflictAlgorithm:ConflictAlgorithm.ignore);
          await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'actor_id':firstUsers.first['id'],
            'action':'initial_owner_assigned','entity_type':'user','entity_id':firstUsers.first['id'],
            'reason':'First active account assigned as Owner','created_at':DateTime.now().toUtc().toIso8601String()});
        }
      }
      final backfillDone = await txn.query('app_settings', columns: ['id'],
        where: 'branch_id=? AND setting_key=?', whereArgs: [branchId, 'audit_backfill_v1'], limit: 1);
      if (backfillDone.isEmpty) {
      // One-time, idempotent backfill of transaction history that already exists locally.
      final oldBills = await txn.rawQuery("""
        SELECT b.id,b.bill_no,b.total_minor,b.status,b.created_at,b.posted_at,
          COALESCE(
            (SELECT s.cashier_id FROM payments p JOIN shifts s ON s.id=p.shift_id
             WHERE p.bill_id=b.id ORDER BY p.received_at LIMIT 1),
            (SELECT ot.user_id FROM bill_orders bo JOIN orders o ON o.id=bo.order_id
             JOIN order_takers ot ON ot.id=o.order_taker_id WHERE bo.bill_id=b.id LIMIT 1)
          ) AS actor_id
        FROM bills b WHERE b.branch_id=? ORDER BY b.created_at
      """, [branchId]);
      for (final bill in oldBills) {
        final billId = bill['id'] as String;
        final created = await txn.query('audit_logs', columns: ['id'],
          where: "branch_id=? AND action='bill_created' AND entity_id=?",
          whereArgs: [branchId, billId], limit: 1);
        if (created.isEmpty) {
          await txn.insert('audit_logs', {
            'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': bill['actor_id'],
            'action': 'bill_created', 'entity_type': 'bill', 'entity_id': billId,
            'reason': 'Historical bill #' + bill['bill_no'].toString() + ' imported from saved POS records',
            'details_json': jsonEncode({'billNo': bill['bill_no'], 'totalMinor': bill['total_minor'], 'status': bill['status'], 'historicalBackfill': true}),
            'created_at': bill['created_at'],
          });
        }
        if (bill['status'] == 'paid' || bill['status'] == 'partial') {
          final settled = await txn.query('audit_logs', columns: ['id'],
            where: "branch_id=? AND action='bill_settled' AND entity_id=?",
            whereArgs: [branchId, billId], limit: 1);
          if (settled.isEmpty) {
            await txn.insert('audit_logs', {
              'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': bill['actor_id'],
              'action': 'bill_settled', 'entity_type': 'bill', 'entity_id': billId,
              'reason': 'Historical bill #' + bill['bill_no'].toString() + ' payment recorded',
              'details_json': jsonEncode({'billNo': bill['bill_no'], 'totalMinor': bill['total_minor'], 'status': bill['status'], 'historicalBackfill': true}),
              'created_at': bill['posted_at'] ?? bill['created_at'],
            });
          }
        }
      }
      final oldOrders = await txn.rawQuery("""
        SELECT o.id,o.order_no,o.source,o.opened_at,o.table_id,
          COALESCE(ot.user_id,(SELECT oi.added_by FROM order_items oi WHERE oi.order_id=o.id AND oi.added_by IS NOT NULL LIMIT 1)) AS actor_id,
          (SELECT COUNT(*) FROM kot_tickets kt WHERE kt.order_id=o.id) AS kot_count,
          (SELECT COUNT(*) FROM order_items oi WHERE oi.order_id=o.id) AS item_count
        FROM orders o LEFT JOIN order_takers ot ON ot.id=o.order_taker_id
        WHERE o.branch_id=? ORDER BY o.opened_at
      """, [branchId]);
      for (final order in oldOrders) {
        final orderId = order['id'] as String;
        final exists = await txn.query('audit_logs', columns: ['id'],
          where: "branch_id=? AND action='order_sent_to_kitchen' AND entity_id=?",
          whereArgs: [branchId, orderId], limit: 1);
        if (exists.isEmpty) {
          await txn.insert('audit_logs', {
            'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': order['actor_id'],
            'action': 'order_sent_to_kitchen', 'entity_type': 'order', 'entity_id': orderId,
            'reason': 'Historical order #' + order['order_no'].toString() + ' imported from saved POS records',
            'details_json': jsonEncode({'orderNo': order['order_no'], 'source': order['source'], 'tableId': order['table_id'], 'itemCount': order['item_count'], 'kotCount': order['kot_count'], 'historicalBackfill': true}),
            'created_at': order['opened_at'],
          });
        }
      }
      await txn.insert('app_settings', {'id': _uuid.v4(), 'branch_id': branchId,
        'setting_key': 'audit_backfill_v1', 'setting_value': 'done',
        'updated_at': DateTime.now().toUtc().toIso8601String()});
      }
      final now=DateTime.now().toUtc().toIso8601String();
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'security_defaults_checked',
        'entity_type':'security','entity_id':branchId,'reason':'Default roles and permissions initialized','created_at':now});
    });
  }
  Future<List<Map<String,Object?>>> users(String branchId)=>database.raw.rawQuery("""
    SELECT u.id,u.display_name,u.is_active,u.created_at,GROUP_CONCAT(r.name, ', ') AS roles
    FROM users u LEFT JOIN user_roles ur ON ur.user_id=u.id LEFT JOIN roles r ON r.id=ur.role_id
    WHERE u.branch_id=? AND u.display_name NOT LIKE 'DEMO • %' GROUP BY u.id ORDER BY u.display_name COLLATE NOCASE
  """,[branchId]);
  Future<List<Map<String,Object?>>> roles()=>database.raw.rawQuery("""
    SELECT r.id,r.name,COUNT(DISTINCT ur.user_id) AS user_count FROM roles r
    LEFT JOIN user_roles ur ON ur.role_id=r.id GROUP BY r.id ORDER BY r.name
  """);
  Future<List<Map<String,Object?>>> rolePermissions(String roleId)=>database.raw.rawQuery("""
    SELECT p.id,p.code,p.description,CASE WHEN rp.permission_id IS NULL THEN 0 ELSE 1 END AS enabled
    FROM permissions p LEFT JOIN role_permissions rp ON rp.permission_id=p.id AND rp.role_id=? ORDER BY p.code
  """,[roleId]);
  Future<List<Map<String,Object?>>> audit(String branchId,{int limit=1000})=>database.raw.rawQuery("""
    SELECT a.*,u.display_name AS actor_name,
      (SELECT GROUP_CONCAT(r.name, ', ') FROM user_roles ur JOIN roles r ON r.id=ur.role_id WHERE ur.user_id=a.actor_id) AS actor_roles
    FROM audit_logs a LEFT JOIN users u ON u.id=a.actor_id
    WHERE a.branch_id=? ORDER BY a.created_at DESC LIMIT ?
  """,[branchId,limit.clamp(1,5000)]);

  Future<void> recordActivity({required String branchId, String? actorId,
    required String action, required String entityType, required String entityId,
    String? reason, Map<String,Object?> details = const {}}) async {
    final safeDetails = Map<String,Object?>.from(details)
      ..removeWhere((key, value) => RegExp(r'password|pin|secret|token|credential',caseSensitive:false).hasMatch(key));
    await database.raw.insert('audit_logs', {
      'id':_uuid.v4(),'branch_id':branchId,'actor_id':actorId,
      'action':action,'entity_type':entityType,'entity_id':entityId,
      'reason':reason ?? action.replaceAll('_',' '),
      'details_json':jsonEncode(safeDetails),
      'created_at':DateTime.now().toUtc().toIso8601String(),
    });
  }
  Future<void> addUser(String branchId,String name,String pin,String roleId,{String? actorId}) async {
    final clean=name.trim();
    if(clean.isEmpty)throw ArgumentError('Staff ka naam zaroori hai.');
    if(pin.length<8||pin.length>64)throw ArgumentError('Password kam az kam 8 aur zyada se zyada 64 characters ka hona chahiye.');
    final duplicate=await database.raw.query('users',where:'branch_id=? AND display_name=? COLLATE NOCASE AND is_active=1',whereArgs:[branchId,clean],limit:1);
    if(duplicate.isNotEmpty)throw StateError('Is naam ka active staff pehle se mojood hai.');
    final id=_uuid.v4(),now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('users',{'id':id,'branch_id':branchId,'display_name':clean,'pin_hash':_hash(pin),'is_active':1,'created_at':now});
      await txn.insert('user_roles',{'user_id':id,'role_id':roleId});
      final roleRows = await txn.query('roles', columns: ['name'], where: 'id = ?', whereArgs: [roleId], limit: 1);
      if (roleRows.isNotEmpty && (roleRows.first['name'] == 'Order Taker' || roleRows.first['name'] == 'Waiter')) {
        await txn.insert('order_takers', {
          'id': _uuid.v4(), 'branch_id': branchId, 'user_id': id,
          'display_name': clean, 'is_active': 1,
        });
      }
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'actor_id':actorId,'action':'staff_created','entity_type':'user','entity_id':id,'reason':'Staff account created','details_json':jsonEncode({'name':clean}),'created_at':now});
    });
  }
  Future<Map<String, Object?>?> authenticate(String userId, String pin) async {
    final rows = await database.raw.rawQuery("""
      SELECT u.id, u.display_name, u.pin_hash,
             GROUP_CONCAT(r.name, ', ') AS roles
      FROM users u
      LEFT JOIN user_roles ur ON ur.user_id = u.id
      LEFT JOIN roles r ON r.id = ur.role_id
      WHERE u.id = ? AND u.is_active = 1
      GROUP BY u.id
      LIMIT 1
    """, [userId]);
    if (rows.isEmpty) return null;
    final stored = rows.first['pin_hash'] as String? ?? '';
    if (!PinHasher.verify(pin, stored)) return null;
    return rows.first;
  }

  Future<void> active(String branchId,String userId,bool enabled,{String? actorId}) async {
    final now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final rows=await txn.query('users',where:'id=? AND branch_id=?',whereArgs:[userId,branchId],limit:1);
      if(rows.isEmpty)throw StateError('Staff account nahi mila.');
      if((rows.first['display_name']=='Owner')&&!enabled){
        final count=await txn.rawQuery("""SELECT COUNT(*) AS n FROM users u JOIN user_roles ur ON ur.user_id=u.id JOIN roles r ON r.id=ur.role_id WHERE u.branch_id=? AND u.is_active=1 AND r.name='Owner'""",[branchId]);
        if((count.first['n'] as int)<=1)throw StateError('Aakhri active Owner deactivate nahi ho sakta.');
      }
      await txn.update('users',{'is_active':enabled?1:0},where:'id=?',whereArgs:[userId]);
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'actor_id':actorId,'action':enabled?'staff_activated':'staff_deactivated','entity_type':'user','entity_id':userId,'reason':'Staff status changed','created_at':now});
    });
  }
  Future<void> resetPassword(String branchId,String userId,String pin,{String? actorId}) async {
    if(pin.length<8||pin.length>64)throw ArgumentError('Password kam az kam 8 aur zyada se zyada 64 characters ka hona chahiye.');
    final now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final n=await txn.update('users',{'pin_hash':_hash(pin)},where:'id=? AND branch_id=?',whereArgs:[userId,branchId]);
      if(n==0)throw StateError('Staff account nahi mila.');
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'actor_id':actorId,'action':'staff_password_reset','entity_type':'user','entity_id':userId,'reason':'Staff password reset','created_at':now});
    });
  }
  Future<Map<String, Object?>?> activeShiftUser(String branchId) async {
    final rows = await database.raw.rawQuery("""
      SELECT u.id, u.display_name, u.pin_hash,
             GROUP_CONCAT(r.name, ', ') AS roles
      FROM shifts s
      JOIN cash_drawers d ON d.id = s.drawer_id
      JOIN users u ON u.id = s.cashier_id
      LEFT JOIN user_roles ur ON ur.user_id = u.id
      LEFT JOIN roles r ON r.id = ur.role_id
      WHERE d.branch_id = ? AND s.status = 'open'
        AND d.is_active = 1 AND u.is_active = 1
      GROUP BY u.id
      ORDER BY MAX(s.opened_at) DESC
      LIMIT 1
    """, [branchId]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> changeActiveUserPassword(
    String branchId,
    String userId,
    String currentPin,
    String newPin,
  ) async {
    bool valid(String password) => password.length >= 8 && password.length <= 64;
    if (!valid(newPin)) throw ArgumentError('New password 8 se 64 characters ka hona chahiye.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final rows = await txn.query(
        'users',
        columns: ['id', 'display_name', 'pin_hash'],
        where: 'id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [userId, branchId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Logged-in staff account active nahi hai.');
      final stored = rows.first['pin_hash'] as String? ?? '';
      if (!PinHasher.verify(currentPin, stored)) throw StateError('Current password ghalat hai.');
      await txn.update(
        'users',
        {'pin_hash': _hash(newPin)},
        where: 'id = ? AND branch_id = ? AND is_active = 1',
        whereArgs: [userId, branchId],
      );
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': userId,
        'action': 'own_password_changed', 'entity_type': 'user', 'entity_id': userId,
        'reason': 'Authenticated user changed own password',
        'created_at': now,
      });
    });
  }

  Future<void> changeOwnerPassword(String branchId, String currentPin, String newPin) async {
    bool valid(String password) => password.length >= 8 && password.length <= 64;
    if (!valid(newPin)) throw ArgumentError('New password must contain 8 to 64 characters.');
    final owners = await database.raw.rawQuery("""
      SELECT u.id, u.pin_hash FROM users u
      JOIN user_roles ur ON ur.user_id = u.id
      JOIN roles r ON r.id = ur.role_id
      WHERE u.branch_id = ? AND u.is_active = 1 AND r.name = 'Owner'
      ORDER BY u.created_at ASC LIMIT 1
    """, [branchId]);
    if (owners.isEmpty) throw StateError('Active owner account was not found.');
    final owner = owners.first;
    final stored = owner['pin_hash'] as String? ?? '';
    if (!PinHasher.verify(currentPin, stored)) throw StateError('Current password is incorrect.');
    final now = DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.update('users', {'pin_hash': PinHasher.hash(newPin)},
          where: 'id = ? AND branch_id = ?', whereArgs: [owner['id'], branchId]);
      await txn.insert('audit_logs', {
        'id': _uuid.v4(), 'branch_id': branchId, 'actor_id': owner['id'],
        'action': 'owner_password_changed', 'entity_type': 'user', 'entity_id': owner['id'],
        'reason': 'Owner security password changed from restaurant settings', 'created_at': now,
      });
    });
  }

  Future<List<Map<String, Object?>>> orderTakers(String branchId) {
    return database.raw.rawQuery("""
      SELECT ot.*,u.display_name,u.is_active AS user_active
      FROM order_takers ot JOIN users u ON u.id=ot.user_id
      WHERE ot.branch_id=? AND u.display_name NOT LIKE 'DEMO • %'
      ORDER BY u.display_name COLLATE NOCASE
    """, [branchId]);
  }

  Future<void> saveOrderTaker({
    String? id,
    required String branchId,
    required String name,
  }) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Order taker ka naam zaroori hai.');
    if (id == null) throw StateError('Naya waiter login password ke saath create karein.');
    await database.transaction((txn) async {
      final rows = await txn.query('order_takers', where: 'id=? AND branch_id=?', whereArgs: [id, branchId], limit: 1);
      if (rows.isEmpty) throw StateError('Order taker account nahi mila.');
      await txn.update('order_takers', {'display_name': clean}, where: 'id=?', whereArgs: [id]);
      final userId = rows.first['user_id'] as String?;
      if (userId != null) await txn.update('users', {'display_name': clean}, where: 'id=? AND branch_id=?', whereArgs: [userId, branchId]);
    });
  }

  Future<void> setOrderTakerActive(
    String branchId,
    String id,
    bool active,
  ) async {
    await database.transaction((txn) async {
      final rows = await txn.query('order_takers',
        columns: ['user_id'], where: 'id=? AND branch_id=?', whereArgs: [id, branchId], limit: 1);
      if (rows.isEmpty) throw StateError('Order taker account nahi mila.');
      await txn.update('order_takers', {'is_active': active ? 1 : 0},
        where: 'id=? AND branch_id=?', whereArgs: [id, branchId]);
      final userId = rows.first['user_id'] as String?;
      if (userId != null) await txn.update('users', {'is_active': active ? 1 : 0},
        where: 'id=? AND branch_id=?', whereArgs: [userId, branchId]);
    });
  }

  Future<void> createRole(String name,{String? branchId,String? actorId}) async {
    final clean=name.trim();if(clean.isEmpty)throw ArgumentError('Role name zaroori hai.');
    final id=_uuid.v4(), now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('roles',{'id':id,'name':clean});
      if(branchId!=null) await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'actor_id':actorId,'action':'role_created','entity_type':'role','entity_id':id,'reason':'Role created: '+clean,'details_json':jsonEncode({'roleName':clean}),'created_at':now});
    });
  }
  Future<void> setPermission(String roleId,String permissionId,bool enabled,{String? branchId,String? actorId}) async {
    final role=await database.raw.query('roles',where:'id=?',whereArgs:[roleId],limit:1);
    if(role.isNotEmpty&&role.first['name']=='Owner'&&!enabled)throw StateError('Owner permissions protected hain.');
    if(enabled){await database.raw.insert('role_permissions',{'role_id':roleId,'permission_id':permissionId},conflictAlgorithm:ConflictAlgorithm.ignore);}
    else{await database.raw.delete('role_permissions',where:'role_id=? AND permission_id=?',whereArgs:[roleId,permissionId]);}
    if(branchId!=null){
      final permission=await database.raw.query('permissions',columns:['code'],where:'id=?',whereArgs:[permissionId],limit:1);
      await database.raw.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'actor_id':actorId,'action':enabled?'permission_granted':'permission_revoked','entity_type':'role','entity_id':roleId,'reason':'Permission '+(enabled?'granted':'revoked')+' for '+(role.isEmpty?'role':role.first['name'] as String),'details_json':jsonEncode({'permission':permission.isEmpty?permissionId:permission.first['code'],'enabled':enabled}),'created_at':DateTime.now().toUtc().toIso8601String()});
    }
  }
  Future<bool> hasPermission(String userId,String code) async {
    final rows=await database.raw.rawQuery("""
      SELECT 1 FROM user_roles ur JOIN role_permissions rp ON rp.role_id=ur.role_id
      JOIN permissions p ON p.id=rp.permission_id JOIN users u ON u.id=ur.user_id
      WHERE ur.user_id=? AND u.is_active=1 AND p.code=? LIMIT 1
    """,[userId,code]);
    return rows.isNotEmpty;
  }
}
