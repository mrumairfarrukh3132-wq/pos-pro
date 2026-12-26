import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/database/database_provider.dart';
import 'customer_repository.dart';
import '../../core/widgets/pos_navigation.dart';

class CustomerScreen extends ConsumerStatefulWidget {
  const CustomerScreen({super.key});
  @override ConsumerState<CustomerScreen> createState() => _CustomerScreenState();
}
class _CustomerScreenState extends ConsumerState<CustomerScreen> {
  CustomerRepository? _repo;
  String? _branchId;
  List<Map<String,Object?>> _customers=[];
  String _search='';
  bool _loading=true;
  final _searchController=TextEditingController();
  final _money=NumberFormat('#,##0.00');
  @override void dispose(){_searchController.dispose();super.dispose();}
  Future<void> _load() async {
    final db=await ref.read(posDatabaseProvider.future);
    _repo??=CustomerRepository(db);
    final branch=await _repo!.branchId();
    final rows=await _repo!.list(branch,search:_search);
    if(!mounted)return;
    setState((){_branchId=branch;_customers=rows;_loading=false;});
  }
  Future<void> _edit([Map<String,Object?>? customer]) async {
    final name=TextEditingController(text:customer?['name'] as String? ?? '');
    final phone=TextEditingController(text:customer?['phone'] as String? ?? '');
    final notes=TextEditingController(text:customer?['notes'] as String? ?? '');
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(customer==null?'Add customer':'Edit customer'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,decoration:const InputDecoration(labelText:'Customer name')),
        TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Phone / WhatsApp')),
        TextField(controller:notes,maxLines:2,decoration:const InputDecoration(labelText:'Notes')),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))]));
    if(ok==true) {
      try { await _repo!.save(id:customer?['id'] as String?,branchId:_branchId!,name:name.text,phone:phone.text,notes:notes.text); await _load(); }
      catch(e){if(mounted) _message('Save failed: $e');}
    }
    name.dispose();phone.dispose();notes.dispose();
  }
  Future<void> _details(Map<String,Object?> c) async {
    final id=c['id']! as String;
    final bills=await _repo!.statement(id);
    final points=await _repo!.loyaltyHistory(id);
    if(!mounted)return;
    showModalBottomSheet(context:context,isScrollControlled:true,builder:(ctx)=>SafeArea(child:Padding(
      padding:const EdgeInsets.all(16),child:SizedBox(height:MediaQuery.of(ctx).size.height*.72,
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(c['name'] as String,style:Theme.of(ctx).textTheme.titleLarge),
        Text((c['phone'] as String?)??'No phone number'),
        Text('Loyalty balance: ${c['loyalty_points']} points',style:const TextStyle(fontWeight:FontWeight.bold)),
        const SizedBox(height:12),const Text('Bill history',style:TextStyle(fontWeight:FontWeight.bold)),
        Expanded(child:bills.isEmpty?const Center(child:Text('No bills yet')):ListView(children:bills.map((b)=>ListTile(
          title:Text('Bill #${b['bill_no']} • Rs ${_money.format((b['total_minor'] as int)/100)}'),
          subtitle:Text('${b['status']} • ${b['created_at']} • +${b['points_earned']} pts'),
        )).toList())),
        const Divider(),const Text('Loyalty activity',style:TextStyle(fontWeight:FontWeight.bold)),
        SizedBox(height:110,child:points.isEmpty?const Center(child:Text('No points activity')):ListView(children:points.map((p)=>ListTile(
          dense:true,title:Text('${(p['points_delta'] as int)>=0?'+':''}${p['points_delta']} points'),
          subtitle:Text('${p['reason']} • ${p['created_at']}'),
        )).toList())),
      ])))));
  }
  void _message(String s)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));
  @override Widget build(BuildContext context){
    if(_loading){_load();return const Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),body:Center(child:CircularProgressIndicator()));}
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),appBar: AppBar(leading: const PosMenuButton(),title:const Text('Customers & Loyalty'),actions:[IconButton(onPressed:_edit,icon:const Icon(Icons.person_add_alt_1))]),
      body:Column(children:[
        Padding(padding:const EdgeInsets.all(12),child:TextField(controller:_searchController,
          decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search name or phone'),
          onChanged:(v)=>setState((){_search=v;_loading=true;}))),
        Expanded(child:_customers.isEmpty?const Center(child:Text('No customers yet. Add your first customer.')):
          ListView.builder(itemCount:_customers.length,itemBuilder:(ctx,i){final c=_customers[i];
            return Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),
              title:Text(c['name'] as String),subtitle:Text('${(c['phone'] as String?)??'No phone'} • ${c['visit_count']} visits • ${c['loyalty_points']} points'),
              trailing:PopupMenuButton<String>(onSelected:(v){if(v=='edit')_edit(c);else _details(c);},
                itemBuilder:(_)=>const [PopupMenuItem(value:'details',child:Text('Statement & loyalty')),PopupMenuItem(value:'edit',child:Text('Edit'))]),
              onTap:()=>_details(c)));
          })),
      ]),floatingActionButton:FloatingActionButton.extended(onPressed:_edit,icon:const Icon(Icons.add),label:const Text('Customer')));
  }
}
