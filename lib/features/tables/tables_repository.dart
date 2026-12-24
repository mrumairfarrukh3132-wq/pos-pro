import 'package:uuid/uuid.dart';
import '../../core/database/pos_database.dart';

class DiningHall {
  const DiningHall(this.id,this.name);
  final String id,name;
}
class DiningTable {
  const DiningTable({required this.id,required this.hallId,required this.name,required this.capacity,required this.shape,required this.status});
  final String id,hallId,name,shape,status;
  final int capacity;
}
class TablesData {
  const TablesData(this.branchId,this.halls,this.tables);
  final String branchId;
  final List<DiningHall> halls;
  final List<DiningTable> tables;
}
class TablesRepository {
  TablesRepository(this.database);
  final PosDatabase database;
  static const _uuid=Uuid();
  static const statuses=['free','occupied','reserved','cleaning'];
  Future<TablesData> load() async {
    final db=database.raw;
    final branches=await db.query('branches',limit:1);
    if(branches.isEmpty) throw StateError('Restaurant profile is not initialized.');
    final branchId=branches.first['id']! as String;
    final halls=await db.query('halls',where:'branch_id = ?',whereArgs:[branchId],orderBy:'sort_order,name');
    final tables=await db.rawQuery('''SELECT t.id,t.hall_id,t.name,t.capacity,t.shape,t.status FROM dining_tables t JOIN halls h ON h.id=t.hall_id WHERE h.branch_id=? ORDER BY h.sort_order,t.name''',[branchId]);
    return TablesData(branchId,
      halls.map((r)=>DiningHall(r['id']! as String,r['name']! as String)).toList(),
      tables.map((r)=>DiningTable(id:r['id']! as String,hallId:r['hall_id']! as String,name:r['name']! as String,capacity:r['capacity']! as int,shape:r['shape']! as String,status:r['status']! as String)).toList());
  }
  Future<void> addHall(String branchId,String name) async {
    final n=name.trim(); if(n.isEmpty) throw ArgumentError('Hall name is required.');
    final found=await database.raw.query('halls',where:'branch_id=? AND lower(name)=lower(?)',whereArgs:[branchId,n],limit:1);
    if(found.isNotEmpty) throw ArgumentError('Hall already exists.');
    await database.raw.insert('halls',{'id':_uuid.v4(),'branch_id':branchId,'name':n,'sort_order':DateTime.now().millisecondsSinceEpoch});
  }
  Future<void> saveTable({String? id,required String hallId,required String name,required int capacity,required String shape,required String status}) async {
    final n=name.trim(); if(n.isEmpty) throw ArgumentError('Table name is required.');
    if(capacity<1||capacity>100) throw ArgumentError('Capacity must be 1 to 100.');
    if(!['rectangle','square','round'].contains(shape)||!statuses.contains(status)) throw ArgumentError('Invalid table settings.');
    final db=database.raw;
    final duplicate=await db.query('dining_tables',where:'hall_id=? AND lower(name)=lower(?) AND id != ?',whereArgs:[hallId,n,id??''],limit:1);
    if(duplicate.isNotEmpty) throw ArgumentError('Table name already exists in this hall.');
    final values={'name':n,'capacity':capacity,'shape':shape,'status':status};
    if(id==null){await db.insert('dining_tables',{'id':_uuid.v4(),'hall_id':hallId,...values});}
    else {await db.update('dining_tables',values,where:'id=?',whereArgs:[id]);}
  }
  Future<void> updateStatus(String id,String status) async {
    if(!statuses.contains(status)) throw ArgumentError('Invalid status.');
    await database.raw.update('dining_tables',{'status':status},where:'id=?',whereArgs:[id]);
  }
}