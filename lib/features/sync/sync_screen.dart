import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'sync_repository.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});
  @override ConsumerState<SyncScreen> createState() => _SyncScreenState();
}
class _SyncScreenState extends ConsumerState<SyncScreen> {
  bool busy = false;
  String? error;
  List<Map<String,Object?>> branches = [];
  List<Map<String,Object?>> devices = [];
  Map<String,int> totals = {'devices':0,'pending':0,'conflicts':0};
  String? businessId;
  String? branchId;
  @override void initState(){super.initState(); refresh();}
  Future<void> refresh() async {
    try {
      final profile=await ref.read(restaurantProfileProvider.future);
      final db=await ref.read(posDatabaseProvider.future);
      final repo=SyncRepository(db);
      final bs=await repo.branches(profile.businessId);
      final ds=await repo.devices(profile.branchId);
      final sum=await repo.summary(profile.branchId);
      if(!mounted)return;
      setState((){businessId=profile.businessId;branchId=profile.branchId;branches=bs;devices=ds;totals=sum;error=null;});
    } catch(e){if(mounted)setState(()=>error=e.toString());}
  }
  Future<void> run(Future<void> Function(SyncRepository) action) async {
    setState(()=>busy=true);
    try {final db=await ref.read(posDatabaseProvider.future);await action(SyncRepository(db));await refresh();}
    catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> addBranch() async {
    final name=TextEditingController();final code=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Add branch'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:name,decoration:const InputDecoration(labelText:'Branch name')),
      TextField(controller:code,textCapitalization:TextCapitalization.characters,decoration:const InputDecoration(labelText:'Branch code')),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Create'))]));
    if(ok==true&&businessId!=null){await run((r)=>r.createBranch(businessId:businessId!,name:name.text,code:code.text));}
    name.dispose();code.dispose();
  }
  Future<void> switchBranch(String id) async {
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('pos_pro_active_branch_id',id);
    ref.invalidate(restaurantProfileProvider);
    if(!mounted)return;
    context.go('/');
  }
  Future<void> addDevice() async {
    final name=TextEditingController();
    String role='pos';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setDialog)=>AlertDialog(title:const Text('Register device'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:name,decoration:const InputDecoration(labelText:'Device name')),
      DropdownButtonFormField<String>(value:role,decoration:const InputDecoration(labelText:'Device role'),items:const [
        DropdownMenuItem(value:'pos',child:Text('POS terminal')),DropdownMenuItem(value:'kitchen',child:Text('Kitchen display')),DropdownMenuItem(value:'display',child:Text('Customer display')),DropdownMenuItem(value:'owner',child:Text('Owner device')),
      ],onChanged:(v){if(v!=null)setDialog(()=>role=v);}),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Register'))])));
    if(ok==true&&branchId!=null){await run((r)async{await r.registerDevice(branchId:branchId!,name:name.text,role:role);});}
    name.dispose();
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Branches & device sync'),actions:[IconButton(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh))]),
    floatingActionButton:FloatingActionButton.extended(onPressed:busy?null:addDevice,icon:const Icon(Icons.devices),label:const Text('Add device')),
    body:RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(16),children:[
      if(error!=null)Card(child:Padding(padding:const EdgeInsets.all(12),child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)))),
      Text('Active branch',style:Theme.of(context).textTheme.titleLarge),
      ...branches.map((b){final id=b['id'] as String;final active=id==branchId;return Card(child:ListTile(leading:Icon(active?Icons.check_circle:Icons.store_outlined),title:Text(b['name'] as String),subtitle:Text('Code: '+(b['code'] as String)),trailing:active?const Text('Active'):TextButton(onPressed:busy?null:()=>switchBranch(id),child:const Text('Switch'))));}),
      Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:busy?null:addBranch,icon:const Icon(Icons.add_business),label:const Text('Create branch'))),
      const Divider(height:28),
      Text('Device overview',style:Theme.of(context).textTheme.titleLarge),
      Wrap(spacing:8,runSpacing:8,children:[
        _Count(label:'Devices',value:totals['devices']??0,icon:Icons.devices),
        _Count(label:'Pending events',value:totals['pending']??0,icon:Icons.cloud_upload_outlined),
        _Count(label:'Conflicts',value:totals['conflicts']??0,icon:Icons.warning_amber_outlined),
      ]),
      const SizedBox(height:12),
      if(devices.isEmpty) const Card(child:ListTile(title:Text('No devices registered'),subtitle:Text('Add a POS, kitchen or customer display device.'))),
      ...devices.map((d)=>Card(child:ListTile(leading:const Icon(Icons.devices_other),title:Text(d['device_name'] as String),subtitle:Text((d['device_role'] as String).toUpperCase()+' • Last seen: '+(d['last_seen_at'] as String)),trailing:PopupMenuButton<String>(onSelected:(v){if(v=='remove')run((r)=>r.removeDevice(branchId!,d['id'] as String));},itemBuilder:(_)=>const [PopupMenuItem(value:'remove',child:Text('Remove device'))])))),
      const SizedBox(height:12),
      const Card(child:ListTile(leading:Icon(Icons.info_outline),title:Text('Sync transport status'),subtitle:Text('Device registry and conflict-safe event queue are initialized. Local Wi-Fi / hotspot data transport and automatic business-table replication are not yet enabled.'))),
    ])),
  );
}
class _Count extends StatelessWidget {
  const _Count({required this.label,required this.value,required this.icon});
  final String label;final int value;final IconData icon;
  @override Widget build(BuildContext context)=>SizedBox(width:105,child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[Icon(icon),Text('$value',style:Theme.of(context).textTheme.titleLarge),Text(label,textAlign:TextAlign.center,style:Theme.of(context).textTheme.bodySmall)]))));
}
