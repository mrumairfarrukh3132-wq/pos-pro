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
    'dashboard.view':'View dashboard','sales.create':'Create sales',
    'sales.discount':'Apply discounts','sales.refund':'Process refunds',
    'kot.manage':'Manage kitchen tickets','menu.manage':'Manage menu',
    'tables.manage':'Manage tables and halls','reports.view':'View reports',
    'shifts.manage':'Manage cash shifts','inventory.manage':'Manage inventory',
    'customers.manage':'Manage customers','users.manage':'Manage staff and roles',
    'settings.manage':'Change restaurant settings','audit.view':'View audit history',
  };
  String _hash(String pin) => PinHasher.hash(pin);

  bool verifyPin(String pin, String stored) => PinHasher.verify(pin, stored);

  Future<void> ensureDefaults(String branchId) async {
    await database.transaction((txn) async {
      for(final e in permissions.entries){
        await txn.insert('permissions',{'id':e.key,'code':e.key,'description':e.value},conflictAlgorithm:ConflictAlgorithm.ignore);
      }
      const presets=<String,List<String>>{
        'Owner':[],'Manager':['dashboard.view','sales.create','sales.discount','sales.refund','kot.manage','menu.manage','tables.manage','reports.view','shifts.manage','inventory.manage','customers.manage','audit.view'],
        'Cashier':['dashboard.view','sales.create','customers.manage'],'Kitchen':['dashboard.view','kot.manage'],
      };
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
      final now=DateTime.now().toUtc().toIso8601String();
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'security_defaults_checked',
        'entity_type':'security','entity_id':branchId,'reason':'Default roles and permissions initialized','created_at':now});
    });
  }
  Future<List<Map<String,Object?>>> users(String branchId)=>database.raw.rawQuery("""
    SELECT u.id,u.display_name,u.is_active,u.created_at,GROUP_CONCAT(r.name, ', ') AS roles
    FROM users u LEFT JOIN user_roles ur ON ur.user_id=u.id LEFT JOIN roles r ON r.id=ur.role_id
    WHERE u.branch_id=? GROUP BY u.id ORDER BY u.display_name COLLATE NOCASE
  """,[branchId]);
  Future<List<Map<String,Object?>>> roles()=>database.raw.rawQuery("""
    SELECT r.id,r.name,COUNT(DISTINCT ur.user_id) AS user_count FROM roles r
    LEFT JOIN user_roles ur ON ur.role_id=r.id GROUP BY r.id ORDER BY r.name
  """);
  Future<List<Map<String,Object?>>> rolePermissions(String roleId)=>database.raw.rawQuery("""
    SELECT p.id,p.code,p.description,CASE WHEN rp.permission_id IS NULL THEN 0 ELSE 1 END AS enabled
    FROM permissions p LEFT JOIN role_permissions rp ON rp.permission_id=p.id AND rp.role_id=? ORDER BY p.code
  """,[roleId]);
  Future<List<Map<String,Object?>>> audit(String branchId)=>database.raw.rawQuery("""
    SELECT a.*,u.display_name AS actor_name FROM audit_logs a LEFT JOIN users u ON u.id=a.actor_id
    WHERE a.branch_id=? ORDER BY a.created_at DESC LIMIT 100
  """,[branchId]);
  Future<void> addUser(String branchId,String name,String pin,String roleId) async {
    final clean=name.trim();
    if(clean.isEmpty)throw ArgumentError('Staff ka naam zaroori hai.');
    if(pin.length<4||pin.length>6||!pin.codeUnits.every((x)=>x>=48&&x<=57))throw ArgumentError('PIN 4 se 6 digits ka hona chahiye.');
    final duplicate=await database.raw.query('users',where:'branch_id=? AND display_name=? COLLATE NOCASE AND is_active=1',whereArgs:[branchId,clean],limit:1);
    if(duplicate.isNotEmpty)throw StateError('Is naam ka active staff pehle se mojood hai.');
    final id=_uuid.v4(),now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('users',{'id':id,'branch_id':branchId,'display_name':clean,'pin_hash':_hash(pin),'is_active':1,'created_at':now});
      await txn.insert('user_roles',{'user_id':id,'role_id':roleId});
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'staff_created','entity_type':'user','entity_id':id,'reason':'Staff account created','details_json':jsonEncode({'name':clean}),'created_at':now});
    });
  }
  Future<void> active(String branchId,String userId,bool enabled) async {
    final now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final rows=await txn.query('users',where:'id=? AND branch_id=?',whereArgs:[userId,branchId],limit:1);
      if(rows.isEmpty)throw StateError('Staff account nahi mila.');
      if((rows.first['display_name']=='Owner')&&!enabled){
        final count=await txn.rawQuery("""SELECT COUNT(*) AS n FROM users u JOIN user_roles ur ON ur.user_id=u.id JOIN roles r ON r.id=ur.role_id WHERE u.branch_id=? AND u.is_active=1 AND r.name='Owner'""",[branchId]);
        if((count.first['n'] as int)<=1)throw StateError('Aakhri active Owner deactivate nahi ho sakta.');
      }
      await txn.update('users',{'is_active':enabled?1:0},where:'id=?',whereArgs:[userId]);
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':enabled?'staff_activated':'staff_deactivated','entity_type':'user','entity_id':userId,'reason':'Staff status changed','created_at':now});
    });
  }
  Future<void> resetPin(String branchId,String userId,String pin) async {
    if(pin.length<4||pin.length>6||!pin.codeUnits.every((x)=>x>=48&&x<=57))throw ArgumentError('PIN 4 se 6 digits ka hona chahiye.');
    final now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final n=await txn.update('users',{'pin_hash':_hash(pin)},where:'id=? AND branch_id=?',whereArgs:[userId,branchId]);
      if(n==0)throw StateError('Staff account nahi mila.');
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'staff_pin_reset','entity_type':'user','entity_id':userId,'reason':'Staff PIN reset','created_at':now});
    });
  }
  Future<void> createRole(String name) async {
    final clean=name.trim();if(clean.isEmpty)throw ArgumentError('Role name zaroori hai.');
    await database.raw.insert('roles',{'id':_uuid.v4(),'name':clean});
  }
  Future<void> setPermission(String roleId,String permissionId,bool enabled) async {
    final role=await database.raw.query('roles',where:'id=?',whereArgs:[roleId],limit:1);
    if(role.isNotEmpty&&role.first['name']=='Owner'&&!enabled)throw StateError('Owner permissions protected hain.');
    if(enabled){await database.raw.insert('role_permissions',{'role_id':roleId,'permission_id':permissionId},conflictAlgorithm:ConflictAlgorithm.ignore);}
    else{await database.raw.delete('role_permissions',where:'role_id=? AND permission_id=?',whereArgs:[roleId,permissionId]);}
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
).hasMatch(parts[1])) return false;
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
    'dashboard.view':'View dashboard','sales.create':'Create sales',
    'sales.discount':'Apply discounts','sales.refund':'Process refunds',
    'kot.manage':'Manage kitchen tickets','menu.manage':'Manage menu',
    'tables.manage':'Manage tables and halls','reports.view':'View reports',
    'shifts.manage':'Manage cash shifts','inventory.manage':'Manage inventory',
    'customers.manage':'Manage customers','users.manage':'Manage staff and roles',
    'settings.manage':'Change restaurant settings','audit.view':'View audit history',
  };
  String _hash(String pin) => PinHasher.hash(pin);

  bool verifyPin(String pin, String stored) => PinHasher.verify(pin, stored);

  Future<void> ensureDefaults(String branchId) async {
    await database.transaction((txn) async {
      for(final e in permissions.entries){
        await txn.insert('permissions',{'id':e.key,'code':e.key,'description':e.value},conflictAlgorithm:ConflictAlgorithm.ignore);
      }
      const presets=<String,List<String>>{
        'Owner':[],'Manager':['dashboard.view','sales.create','sales.discount','sales.refund','kot.manage','menu.manage','tables.manage','reports.view','shifts.manage','inventory.manage','customers.manage','audit.view'],
        'Cashier':['dashboard.view','sales.create','customers.manage'],'Kitchen':['dashboard.view','kot.manage'],
      };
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
      final now=DateTime.now().toUtc().toIso8601String();
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'security_defaults_checked',
        'entity_type':'security','entity_id':branchId,'reason':'Default roles and permissions initialized','created_at':now});
    });
  }
  Future<List<Map<String,Object?>>> users(String branchId)=>database.raw.rawQuery("""
    SELECT u.id,u.display_name,u.is_active,u.created_at,GROUP_CONCAT(r.name, ', ') AS roles
    FROM users u LEFT JOIN user_roles ur ON ur.user_id=u.id LEFT JOIN roles r ON r.id=ur.role_id
    WHERE u.branch_id=? GROUP BY u.id ORDER BY u.display_name COLLATE NOCASE
  """,[branchId]);
  Future<List<Map<String,Object?>>> roles()=>database.raw.rawQuery("""
    SELECT r.id,r.name,COUNT(DISTINCT ur.user_id) AS user_count FROM roles r
    LEFT JOIN user_roles ur ON ur.role_id=r.id GROUP BY r.id ORDER BY r.name
  """);
  Future<List<Map<String,Object?>>> rolePermissions(String roleId)=>database.raw.rawQuery("""
    SELECT p.id,p.code,p.description,CASE WHEN rp.permission_id IS NULL THEN 0 ELSE 1 END AS enabled
    FROM permissions p LEFT JOIN role_permissions rp ON rp.permission_id=p.id AND rp.role_id=? ORDER BY p.code
  """,[roleId]);
  Future<List<Map<String,Object?>>> audit(String branchId)=>database.raw.rawQuery("""
    SELECT a.*,u.display_name AS actor_name FROM audit_logs a LEFT JOIN users u ON u.id=a.actor_id
    WHERE a.branch_id=? ORDER BY a.created_at DESC LIMIT 100
  """,[branchId]);
  Future<void> addUser(String branchId,String name,String pin,String roleId) async {
    final clean=name.trim();
    if(clean.isEmpty)throw ArgumentError('Staff ka naam zaroori hai.');
    if(pin.length<4||pin.length>6||!pin.codeUnits.every((x)=>x>=48&&x<=57))throw ArgumentError('PIN 4 se 6 digits ka hona chahiye.');
    final duplicate=await database.raw.query('users',where:'branch_id=? AND display_name=? COLLATE NOCASE AND is_active=1',whereArgs:[branchId,clean],limit:1);
    if(duplicate.isNotEmpty)throw StateError('Is naam ka active staff pehle se mojood hai.');
    final id=_uuid.v4(),now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      await txn.insert('users',{'id':id,'branch_id':branchId,'display_name':clean,'pin_hash':_hash(pin),'is_active':1,'created_at':now});
      await txn.insert('user_roles',{'user_id':id,'role_id':roleId});
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'staff_created','entity_type':'user','entity_id':id,'reason':'Staff account created','details_json':jsonEncode({'name':clean}),'created_at':now});
    });
  }
  Future<void> active(String branchId,String userId,bool enabled) async {
    final now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final rows=await txn.query('users',where:'id=? AND branch_id=?',whereArgs:[userId,branchId],limit:1);
      if(rows.isEmpty)throw StateError('Staff account nahi mila.');
      if((rows.first['display_name']=='Owner')&&!enabled){
        final count=await txn.rawQuery("""SELECT COUNT(*) AS n FROM users u JOIN user_roles ur ON ur.user_id=u.id JOIN roles r ON r.id=ur.role_id WHERE u.branch_id=? AND u.is_active=1 AND r.name='Owner'""",[branchId]);
        if((count.first['n'] as int)<=1)throw StateError('Aakhri active Owner deactivate nahi ho sakta.');
      }
      await txn.update('users',{'is_active':enabled?1:0},where:'id=?',whereArgs:[userId]);
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':enabled?'staff_activated':'staff_deactivated','entity_type':'user','entity_id':userId,'reason':'Staff status changed','created_at':now});
    });
  }
  Future<void> resetPin(String branchId,String userId,String pin) async {
    if(pin.length<4||pin.length>6||!pin.codeUnits.every((x)=>x>=48&&x<=57))throw ArgumentError('PIN 4 se 6 digits ka hona chahiye.');
    final now=DateTime.now().toUtc().toIso8601String();
    await database.transaction((txn) async {
      final n=await txn.update('users',{'pin_hash':_hash(pin)},where:'id=? AND branch_id=?',whereArgs:[userId,branchId]);
      if(n==0)throw StateError('Staff account nahi mila.');
      await txn.insert('audit_logs',{'id':_uuid.v4(),'branch_id':branchId,'action':'staff_pin_reset','entity_type':'user','entity_id':userId,'reason':'Staff PIN reset','created_at':now});
    });
  }
  Future<void> createRole(String name) async {
    final clean=name.trim();if(clean.isEmpty)throw ArgumentError('Role name zaroori hai.');
    await database.raw.insert('roles',{'id':_uuid.v4(),'name':clean});
  }
  Future<void> setPermission(String roleId,String permissionId,bool enabled) async {
    final role=await database.raw.query('roles',where:'id=?',whereArgs:[roleId],limit:1);
    if(role.isNotEmpty&&role.first['name']=='Owner'&&!enabled)throw StateError('Owner permissions protected hain.');
    if(enabled){await database.raw.insert('role_permissions',{'role_id':roleId,'permission_id':permissionId},conflictAlgorithm:ConflictAlgorithm.ignore);}
    else{await database.raw.delete('role_permissions',where:'role_id=? AND permission_id=?',whereArgs:[roleId,permissionId]);}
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
