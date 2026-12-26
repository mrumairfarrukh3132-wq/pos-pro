import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'sync_repository.dart';
import 'sync_transport.dart';
import '../../core/widgets/pos_navigation.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});
  @override ConsumerState<SyncScreen> createState() => _SyncScreenState();
}
class _SyncScreenState extends ConsumerState<SyncScreen> {
  bool busy = false;
  String? error;
  List<Map<String,Object?>> branches = [];
  List<Map<String,Object?>> devices = [];
  List<Map<String,Object?>> conflicts = [];
  Map<String,int> totals = {'devices':0,'pending':0,'conflicts':0};
  String? businessId;
  String? branchId;
  SyncTransportServer? _syncServer;
  String? _hostAddress;
  String? _hostToken;
  String? _hostDeviceName;
  @override void initState(){super.initState(); refresh();}
  Future<void> refresh() async {
    try {
      final profile=await ref.read(restaurantProfileProvider.future);
      final db=await ref.read(posDatabaseProvider.future);
      final repo=SyncRepository(db);
      final bs=await repo.branches(profile.businessId);
      final ds=await repo.devices(profile.branchId);
      final sum=await repo.summary(profile.branchId);
      final openConflicts=await repo.conflicts();
      if(!mounted)return;
      setState((){businessId=profile.businessId;branchId=profile.branchId;branches=bs;devices=ds;totals=sum;conflicts=openConflicts;error=null;});
    } catch(e){if(mounted)setState(()=>error=e.toString());}
  }
  Future<void> run(Future<void> Function(SyncRepository) action) async {
    setState(()=>busy=true);
    try {final db=await ref.read(posDatabaseProvider.future);await action(SyncRepository(db));await refresh();}
    catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> startSyncHost() async {
    if (branchId == null || devices.isEmpty) {
      setState(() => error = 'Pehle active branch mein kam az kam aik device register karein.');
      return;
    }
    if (_syncServer != null) {
      setState(() => error = 'Sync host pehle se chal raha hai: $_hostAddress');
      return;
    }
    setState(() => busy = true);
    try {
      final device = devices.firstWhere((d) => d['device_name'] == 'This device', orElse: () => devices.first);
      final random = Random.secure();
      final token = List<int>.generate(32, (_) => random.nextInt(256))
          .map((v) => v.toRadixString(16).padLeft(2, '0')).join();
      final db = await ref.read(posDatabaseProvider.future);
      final server = await SyncTransportServer.start(
        branchId: branchId!,
        deviceId: device['id']! as String,
        token: token,
        onEvents: (source, events) =>
            SyncRepository(db).acceptTransportEvents(source, branchId!, events),
      );
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final addresses = interfaces.expand((i) => i.addresses)
          .where((a) => !a.isLoopback).map((a) => a.address).toList();
      if (addresses.isEmpty) throw StateError('Wi-Fi/hotspot ka local IP nahi mila.');
      _syncServer = server;
      _hostAddress = 'http://${addresses.first}:${server.port}';
      _hostToken = token;
      _hostDeviceName = device['device_name'] as String;
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> stopSyncHost() async {
    final server = _syncServer;
    _syncServer = null;
    if (server != null) await server.close();
    if (mounted) setState(() {
      _hostAddress = null;
      _hostToken = null;
      _hostDeviceName = null;
    });
  }

  Future<void> sendPendingEvents() async {
    if (branchId == null || devices.isEmpty) {
      setState(() => error = 'Sync ke liye pehle device register karein.');
      return;
    }
    final address = TextEditingController();
    final token = TextEditingController();
    String selectedDevice = devices.firstWhere((d) => d['device_name'] == 'This device', orElse: () => devices.first)['id']! as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Send pending sync events'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            value: selectedDevice,
            decoration: const InputDecoration(labelText: 'Sending device'),
            items: devices.map((d) => DropdownMenuItem(
              value: d['id']! as String,
              child: Text(d['device_name'] as String),
            )).toList(),
            onChanged: (v) { if (v != null) setDialog(() => selectedDevice = v); },
          ),
          TextField(controller: address, decoration: const InputDecoration(labelText: 'Receiver address (http://IP:8787)')),
          TextField(controller: token, obscureText: true, decoration: const InputDecoration(labelText: 'Pairing token')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
        ],
      )),
    );
    if (ok == true) {
      await run((repo) async {
        final uri = Uri.tryParse(address.text.trim());
        if (uri == null) throw const FormatException('Receiver address valid nahi.');
        final accepted = await repo.pushPendingBatch(
          branchId: branchId!,
          deviceId: selectedDevice,
          serverUri: uri,
          pairingToken: token.text.trim(),
        );
        if (mounted) setState(() => error = 'Receiver ne ${accepted.length} event(s) accept kiye.');
      });
    }
    address.dispose();
    token.dispose();
  }

  @override
  void dispose() {
    _syncServer?.close();
    super.dispose();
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
    context.push('/');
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
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
    appBar: AppBar(leading: const PosMenuButton(),title:const Text('Branches & device sync'),actions:[IconButton(onPressed:busy?null:refresh,icon:const Icon(Icons.refresh))]),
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
      if (conflicts.isNotEmpty) ...[
        const Divider(height: 28),
        Text('Sync conflicts', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        ...conflicts.map((conflict) => Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((conflict['aggregate_type'] ?? 'Record').toString(),
                style: Theme.of(context).textTheme.titleMedium),
              Text('Record: ${conflict['aggregate_id']}',
                style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                OutlinedButton(
                  onPressed: busy ? null : () => run((r) =>
                    r.resolveConflict(conflict['id']! as String, useRemote: false)),
                  child: const Text('Keep this device'),
                ),
                FilledButton(
                  onPressed: busy ? null : () => run((r) =>
                    r.resolveConflict(conflict['id']! as String, useRemote: true)),
                  child: const Text('Use received data'),
                ),
              ]),
            ]),
          ),
        )),
      ],
      const SizedBox(height:12),
      Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Local Wi-Fi / hotspot sync',style:Theme.of(context).textTheme.titleMedium),
        const SizedBox(height:8),
        if (_syncServer == null)
          FilledButton.icon(onPressed:busy?null:startSyncHost,icon:const Icon(Icons.wifi_tethering),label:const Text('Start receiving device'))
        else ...[
          Text('Host: $_hostDeviceName'),
          SelectableText(_hostAddress ?? ''),
          const SizedBox(height:4),
          SelectableText('Pairing token: $_hostToken'),
          TextButton.icon(onPressed:busy?null:stopSyncHost,icon:const Icon(Icons.stop),label:const Text('Stop host')),
        ],
        const Divider(),
        OutlinedButton.icon(onPressed:busy?null:sendPendingEvents,icon:const Icon(Icons.sync),label:const Text('Send pending events')),
        const SizedBox(height:6),
        const Text('Orders, bills, KOT aur inventory ke supported changes inbox se validate ho kar apply hote hain. Conflicting records manual resolution ke liye pending rehte hain. Dono devices same branch ID aur same Wi-Fi/hotspot par hon.'),
      ]))),
    ])),
  );
}
class _Count extends StatelessWidget {
  const _Count({required this.label,required this.value,required this.icon});
  final String label;final int value;final IconData icon;
  @override Widget build(BuildContext context)=>SizedBox(width:105,child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[Icon(icon),Text('$value',style:Theme.of(context).textTheme.titleLarge),Text(label,textAlign:TextAlign.center,style:Theme.of(context).textTheme.bodySmall)]))));
}
