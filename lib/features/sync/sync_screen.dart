import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'pairing_qr_scanner.dart';
import '../../core/firebase/firebase_bootstrap.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'sync_repository.dart';
import 'firebase_cloud_sync_service.dart';
import 'sync_transport.dart';
import '../../core/widgets/pos_navigation.dart';

class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({super.key});
  @override ConsumerState<SyncScreen> createState() => _SyncScreenState();
}
class _SyncScreenState extends ConsumerState<SyncScreen> {
  bool _isPrivateIpv4(InternetAddress address) {
    if (address.type != InternetAddressType.IPv4) return false;
    final bytes = address.rawAddress;
    final a = bytes[0], b = bytes[1];
    return a == 10 || (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) || (a == 169 && b == 254);
  }

  int _privateAddressRank(String value) {
    if (value.startsWith('192.168.')) return 0;
    if (value.startsWith('10.')) return 1;
    final parts = value.split('.');
    final secondOctet = parts.length == 4 && parts[0] == '172'
        ? int.tryParse(parts[1]) ?? -1
        : -1;
    if (secondOctet >= 16 && secondOctet <= 31) return 2;
    return 3;
  }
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
  Map<String, dynamic>? cloudMembership;
  String? cloudMessage;
  @override void initState(){super.initState(); refresh();}
  Future<void> refresh() async {
    try {
      final profile=await ref.read(restaurantProfileProvider.future);
      final db=await ref.read(posDatabaseProvider.future);
      final repo=SyncRepository(db);
      final bs=await repo.branches(profile.businessId);
      final ds=await repo.devices(profile.branchId);
      final sum=await repo.summary(profile.branchId);
      final openConflicts=await repo.conflicts(profile.branchId);
      Map<String, dynamic>? membership;
      if (FirebaseBootstrap.isReady) {
        try { membership = await FirebaseCloudSyncService().membership(profile.businessId); }
        catch (_) { membership = null; }
      }
      if(!mounted)return;
      setState((){businessId=profile.businessId;branchId=profile.branchId;branches=bs;devices=ds;totals=sum;conflicts=openConflicts;cloudMembership=membership;error=null;});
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
          .where((a) => !a.isLoopback && _isPrivateIpv4(a))
          .toList()
        ..sort((a, b) => _privateAddressRank(a.address).compareTo(_privateAddressRank(b.address)));
      if (addresses.isEmpty) {
        await server.close();
        throw StateError('Wi-Fi/hotspot ka private local IP nahi mila.');
      }
      final address = addresses.first.address;
      _syncServer = server;
      _hostAddress = 'http://$address:${server.port}';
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
          TextField(controller: address, decoration: const InputDecoration(labelText: 'Receiver address (http://IP:8788)')),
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
        await repo.enqueueLoggedChanges(
          deviceId: selectedDevice,
          branchId: branchId!,
          limit: 250,
        );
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

  Future<void> claimCloudOwner() async {
    if (businessId == null || branchId == null) return;
    await run((_) async {
      final profile = await ref.read(restaurantProfileProvider.future);
      final selected = branches.firstWhere((b) => b['id'] == branchId);
      await FirebaseCloudSyncService().claimOwner(
        businessId: businessId!, branchId: branchId!,
        businessName: profile.name, branchName: selected['name'] as String,
      );
      cloudMessage = 'This installation is now the cloud owner for this business.';
    });
  }

  Future<void> createCloudInvite() async {
    if (businessId == null || branchId == null) return;
    setState(() => busy = true);
    try {
      final code = await FirebaseCloudSyncService().createPairingInvite(
        businessId: businessId!, branchId: branchId!,
      );
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Owner pairing invitation'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          QrImageView(data: code, size: 210),
          const Text('QR scan ya code copy karke doosre POS PRO device par enter karein. Code 15 minutes mein expire ho jayega.'),
          const SizedBox(height: 8),
          SelectableText(code, textAlign: TextAlign.center),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.check), label: const Text('Close'))),
        ])),
      ));
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> requestCloudPairing() async {
    final code = TextEditingController();
    final name = TextEditingController(text: 'POS device');
    var role = 'pos';
    final ok = await showDialog<bool>(context: context, builder: (ctx) =>
      StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Join owner-approved branch'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: TextField(controller: code, decoration: const InputDecoration(labelText: 'Pairing code'))),
            IconButton(
              tooltip: 'Scan pairing QR',
              icon: const Icon(Icons.qr_code_scanner),
              onPressed: () async {
                final scanned = await showDialog<String>(
                  context: ctx,
                  builder: (_) => const PairingQrScannerDialog(),
                );
                if (scanned != null && ctx.mounted) code.text = scanned;
              },
            ),
          ]),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Device name')),
          DropdownButtonFormField<String>(
            value: role, decoration: const InputDecoration(labelText: 'Requested role'),
            items: const [
              DropdownMenuItem(value: 'pos', child: Text('POS terminal')),
              DropdownMenuItem(value: 'kitchen', child: Text('Kitchen display')),
              DropdownMenuItem(value: 'display', child: Text('Customer display')),
            ],
            onChanged: (v) { if (v != null) setDialog(() => role = v); },
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Request approval')),
        ],
      )));
    if (ok == true) {
      try {
        final parts = code.text.trim().split('|');
        if (parts.length != 3 || parts[0] != businessId || parts[1] != branchId) {
          throw StateError('Dono phones par same restaurant database honi chahiye. Pehle owner phone se backup restore karein, phir pairing code enter karein.');
        }
        await FirebaseCloudSyncService().requestPairing(
          code: code.text, deviceName: name.text, role: role,
        );
        if (mounted) setState(() => cloudMessage = 'Request sent. Owner approval ke baad Refresh karein.');
      } catch (e) {
        if (mounted) setState(() => error = e.toString());
      }
    }
    code.dispose();
    name.dispose();
    await refresh();
  }

  Future<void> reviewCloudRequests() async {
    if (businessId == null || branchId == null) return;
    setState(() => busy = true);
    try {
      final requests = await FirebaseCloudSyncService().pendingRequests(
        businessId: businessId!, branchId: branchId!,
      );
      if (!mounted) return;
      if (requests.isEmpty) {
        setState(() => cloudMessage = 'No pending device requests.');
        return;
      }
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Approve new devices'),
        content: SizedBox(width: 360, child: ListView(
          shrinkWrap: true,
          children: requests.map((request) => ListTile(
            leading: const Icon(Icons.devices),
            title: Text((request['deviceName'] ?? 'POS device').toString()),
            subtitle: Text('Requested role: ' + (request['requestedRole'] ?? 'pos').toString()),
            trailing: IconButton(
              icon: const Icon(Icons.verified_user),
              tooltip: 'Approve device',
              onPressed: () async {
                Navigator.pop(ctx);
                try {
                  await FirebaseCloudSyncService().approveRequest(
                    businessId: businessId!, branchId: branchId!,
                    deviceUid: request['id'] as String,
                  );
                  if (mounted) setState(() => cloudMessage = 'Device approved. It can now sync this branch.');
                  await refresh();
                } catch (e) {
                  if (mounted) setState(() => error = e.toString());
                }
              },
            ),
          )).toList(),
        )),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ));
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> syncCloudNow() async {
    if (businessId == null || branchId == null) return;
    await run((repo) async {
      final localId = await repo.localDeviceId(branchId!);
      final count = await FirebaseCloudSyncService().syncBranch(
        businessId: businessId!, branchId: branchId!,
        localDeviceId: localId, repository: repo,
      );
      cloudMessage = 'Cloud sync complete: ' + count.toString() + ' event(s) uploaded/received.';
    });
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
                    r.resolveConflict(conflict['id']! as String, branchId: branchId!, useRemote: false)),
                  child: const Text('Keep this device'),
                ),
                FilledButton(
                  onPressed: busy ? null : () => run((r) =>
                    r.resolveConflict(conflict['id']! as String, branchId: branchId!, useRemote: true)),
                  child: const Text('Use received data'),
                ),
              ]),
            ]),
          ),
        )),
      ],
      const SizedBox(height:12),
      Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Firebase cloud sync', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (!FirebaseBootstrap.isReady)
            const Text('Firebase identity unavailable. App local/offline mode mein chal rahi hai.')
          else if (cloudMembership == null) ...[
            const Text('Is installation ko is restaurant ke liye owner approval chahiye. Owner device par pehle claim karein; doosre device par pairing code enter karein.'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(onPressed: busy ? null : claimCloudOwner,
                icon: const Icon(Icons.admin_panel_settings), label: const Text('Claim as cloud owner')),
              OutlinedButton.icon(onPressed: busy ? null : requestCloudPairing,
                icon: const Icon(Icons.qr_code), label: const Text('Enter pairing code')),
            ]),
          ] else if (!(cloudMembership!['branchIds'] is List &&
              (cloudMembership!['branchIds'] as List).contains(branchId))) ...[
            const Text('This device is linked to the business but is not yet approved for the active branch.'),
            if (cloudMembership!['role'] == 'owner')
              FilledButton.icon(onPressed: busy ? null : claimCloudOwner,
                icon: const Icon(Icons.add_link), label: const Text('Register this branch'))
            else
              OutlinedButton.icon(onPressed: busy ? null : requestCloudPairing,
                icon: const Icon(Icons.qr_code), label: const Text('Request branch access')),
          ] else ...[
            Text('Approved cloud role: ' + (cloudMembership!['role'] ?? 'member').toString()),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(onPressed: busy ? null : syncCloudNow,
                icon: const Icon(Icons.cloud_sync), label: const Text('Sync cloud now')),
              if (cloudMembership!['role'] == 'owner') ...[
                OutlinedButton.icon(onPressed: busy ? null : createCloudInvite,
                  icon: const Icon(Icons.qr_code_2), label: const Text('Invite device')),
                OutlinedButton.icon(onPressed: busy ? null : reviewCloudRequests,
                  icon: const Icon(Icons.verified_user), label: const Text('Approve requests')),
              ],
            ]),
          ],
          if (cloudMessage != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SelectableText(cloudMessage!),
          ),
          const SizedBox(height: 6),
          const Text('Cloud sync ke liye har extra phone par isi restaurant ki database backup restore karein, phir owner ka pairing code use karein. Cloud events immutable hain; conflicting records manual resolution mein aate hain.'),
        ],
      ))),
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
