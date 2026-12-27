import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import '../../core/widgets/pos_navigation.dart';
import '../../core/widgets/pos_motion.dart';
import 'session_store.dart';

class SecurityScreen extends ConsumerStatefulWidget {
 const SecurityScreen({super.key});
 @override ConsumerState<SecurityScreen> createState()=>_SecurityScreenState();
}
class _SecurityScreenState extends ConsumerState<SecurityScreen> with SingleTickerProviderStateMixin {
 late final TabController tabs;
 SecurityRepository? repo;String? branchId,error;bool ready=false,busy=false;
 List<Map<String,Object?>> staff=[],roles=[],logs=[];
 @override void initState(){super.initState();tabs=TabController(length:3,vsync:this);tabs.addListener(()=>setState((){}));load();}
 @override void dispose(){tabs.dispose();super.dispose();}
 Future<void> load() async {
  try{final profile=await ref.read(restaurantProfileProvider.future);final db=await ref.read(posDatabaseProvider.future);
   final r=SecurityRepository(db);await r.ensureDefaults(profile.branchId);
   final u=await r.users(profile.branchId),ro=await r.roles(),a=await r.audit(profile.branchId);
   if(!mounted)return;setState((){repo=r;branchId=profile.branchId;staff=u;roles=ro;logs=a;ready=true;error=null;});
  }catch(e){if(mounted)setState(()=>error=e.toString());}
 }
 Future<void> refresh() async{setState(()=>ready=false);await load();}
 Future<void> run(Future<void> Function() action) async{
  setState(()=>busy=true);try{await action();await refresh();}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> addStaff() async{
  final name=TextEditingController(),password=TextEditingController();String? roleId=roles.isEmpty?null:roles.first['id'] as String;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,ss)=>AlertDialog(
   title:const Text('Add staff'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:name,decoration:const InputDecoration(labelText:'Staff name')),
    TextField(controller:password,obscureText:true,keyboardType:TextInputType.visiblePassword,maxLength:64,decoration:const InputDecoration(labelText:'Initial password (8–64 characters)')),
    DropdownButtonFormField<String>(value:roleId,decoration:const InputDecoration(labelText:'Role'),
     items:roles.map((r)=>DropdownMenuItem(value:r['id'] as String,child:Text(r['name'] as String))).toList(),onChanged:(v)=>ss(()=>roleId=v)),
   ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Create'))])));
  if(ok==true&&roleId!=null)await run(() async => repo!.addUser(branchId!,name.text,password.text,roleId!,actorId:await PosSessionStore.userId()));name.dispose();password.dispose();
 }
 Future<void> resetPin(Map<String,Object?> user) async{
  final password=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
   title:Text('Reset password: '+(user['display_name'] as String)),content:TextField(controller:password,obscureText:true,keyboardType:TextInputType.visiblePassword,maxLength:64,decoration:const InputDecoration(labelText:'New password (8–64 characters)')),
   actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))]));
  if(ok==true)await run(() async => repo!.resetPassword(branchId!,user['id'] as String,password.text,actorId:await PosSessionStore.userId()));password.dispose();
 }
 Future<void> toggleStaff(Map<String,Object?> user) async {
  final active = (user['is_active'] as int) == 1;
  if (!active) { await run(() async => repo!.active(branchId!, user['id'] as String, true, actorId: await PosSessionStore.userId())); return; }
  final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
    title: const Text('Deactivate staff account?'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      Text('Hold the button to deactivate ' + (user['display_name'] as String) + '.'),
      const SizedBox(height: 14),
      HoldToConfirm(label: Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: Theme.of(ctx).colorScheme.errorContainer, borderRadius: BorderRadius.circular(12)), child: const Text('Press and hold to confirm', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800))), onConfirmed: () => Navigator.pop(ctx, true)),
    ]),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel'))],
  ));
  if (confirmed == true) await run(() async => repo!.active(branchId!, user['id'] as String, false, actorId: await PosSessionStore.userId()));
 }
 Future<void> addRole() async{
  final name=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
   title:const Text('Create role'),content:TextField(controller:name,decoration:const InputDecoration(labelText:'Role name')),
   actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Create'))]));
  if(ok==true)await run(() async => repo!.createRole(name.text,branchId:branchId,actorId:await PosSessionStore.userId()));name.dispose();
 }
 Future<void> editRole(Map<String,Object?> role) async{
  final items=await repo!.rolePermissions(role['id'] as String);if(!mounted)return;
  await showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(ctx)=>StatefulBuilder(builder:(ctx,ss)=>SafeArea(child:Padding(
   padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,children:[
    Text((role['name'] as String)+' permissions',style:Theme.of(ctx).textTheme.titleLarge),
    Flexible(child:ListView(shrinkWrap:true,children:items.map((p)=>ListTile(
     title:Text(p['description'] as String? ?? p['code'] as String),subtitle:Text(p['code'] as String),
     trailing:ToggleSquash(value:(p['enabled'] as int)==1,onChanged:busy?null:(v)async{try{await repo!.setPermission(role['id'] as String,p['id'] as String,v,branchId:branchId,actorId:await PosSessionStore.userId());ss(()=>p['enabled']=v?1:0);}
      catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}})
    )).toList())),
    Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Done')))
   ])))));
  await refresh();
 }
 @override Widget build(BuildContext context)=>Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
  appBar: AppBar(leading: const PosMenuButton(),title:const Text('Users, roles & security'),actions:[IconButton(onPressed:refresh,icon:const Icon(Icons.refresh))],
   bottom:TabBar(controller:tabs,tabs:const[Tab(text:'Staff'),Tab(text:'Roles'),Tab(text:'Audit')])),
  floatingActionButton:!ready?null:tabs.index==0?FloatingActionButton.extended(onPressed:busy?null:addStaff,icon:const Icon(Icons.person_add),label:const Text('Add staff')):
   tabs.index==1?FloatingActionButton.extended(onPressed:busy?null:addRole,icon:const Icon(Icons.add),label:const Text('Add role')):null,
  body:!ready?Center(child:error==null?const CircularProgressIndicator():Text(error!)):TabBarView(controller:tabs,children:[
   RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(12),children:[
    Card(child:ListTile(leading:CircleAvatar(backgroundColor:Colors.green,child:CheckmarkDraw(color:Colors.white)),title:const Text('Password security'),subtitle:const Text('Staff passwords are stored as salted cryptographic hashes, not plain text.'),trailing:AvatarFanOut(avatars:staff.take(4).map((u)=>CircleAvatar(radius:17,child:Text((u['display_name'] as String).substring(0,1).toUpperCase()))).toList()))),
    if(staff.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('No staff accounts yet. Add staff to get started.')),
    ...staff.map((u)=>Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person)),title:Text(u['display_name'] as String),
     subtitle:Text((u['roles']??'No role').toString()+' • '+((u['is_active'] as int)==1?'Active':'Inactive')),
     trailing:OriginAwareMenu(onSelected:(v){if(v=='password')resetPin(u);if(v=='toggle')toggleStaff(u);},child:const Icon(Icons.more_vert_rounded),items:[const PopupMenuItem(value:'password',child:Text('Reset password')),PopupMenuItem(value:'toggle',child:Text((u['is_active'] as int)==1?'Deactivate':'Activate'))])))),
   ])),
   RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(12),children:[
    const Card(child:ListTile(leading:Icon(Icons.admin_panel_settings),title:Text('Role-based permissions'),subtitle:Text('Select a role to control allowed actions. Owner permissions are protected.'))),
    ...roles.map((r)=>Card(child:ListTile(title:Text(r['name'] as String),subtitle:Text((r['user_count']??0).toString()+' assigned staff'),trailing:const Icon(Icons.tune),onTap:()=>editRole(r)))),
   ])),
   RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(12),children:[
    const Card(child:ListTile(leading:Icon(Icons.history),title:Text('Recent activity'),subtitle:Text('Latest 100 security audit records.'))),
    ...logs.map((a)=>Card(child:ListTile(leading:const Icon(Icons.receipt_long),title:Text((a['action'] as String).replaceAll('_',' ')),
     subtitle:Text((a['actor_name']??'System').toString()+' • '+(a['created_at'] as String)+'\n'+(a['reason']??a['entity_type']).toString()),isThreeLine:true))),
   ])),
  ]),
 );
}
