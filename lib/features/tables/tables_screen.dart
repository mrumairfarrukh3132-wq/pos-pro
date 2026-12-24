import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import 'tables_repository.dart';

class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});
  @override ConsumerState<TablesScreen> createState()=>_TablesScreenState();
}
class _TablesScreenState extends ConsumerState<TablesScreen> {
  TablesRepository? repo;
  Future<TablesData>? future;
  String? selectedHall;
  void reload(){if(repo!=null)setState(()=>future=repo!.load());}
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Tables & halls')),
    floatingActionButton:FloatingActionButton.extended(onPressed:hallDialog,icon:const Icon(Icons.add_business),label:const Text('Add hall')),
    body:ref.watch(posDatabaseProvider).when(
      loading:()=>const Center(child:CircularProgressIndicator()),
      error:(e,_)=>Center(child:Text('Database error: $e')),
      data:(db){repo??=TablesRepository(db);future??=repo!.load();return FutureBuilder<TablesData>(
        future:future,builder:(context,s){
          if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
          if(s.hasError)return Center(child:Text('Could not load tables: ${s.error}'));
          final data=s.data!;
          if(data.halls.isEmpty)return empty('No halls yet','Create your first hall, for example Main Hall.');
          final hallId=data.halls.any((h)=>h.id==selectedHall)?selectedHall!:data.halls.first.id;
          selectedHall=hallId;
          final hallTables=data.tables.where((t)=>t.hallId==hallId).toList();
          final hall=data.halls.firstWhere((h)=>h.id==hallId);
          return Column(children:[
            SizedBox(height:58,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.all(8),children:data.halls.map((h)=>Padding(padding:const EdgeInsets.only(right:8),child:ChoiceChip(label:Text(h.name),selected:h.id==hallId,onSelected:(_)=>setState(()=>selectedHall=h.id))).toList())),
            Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:8),child:Wrap(spacing:8,children:TablesRepository.statuses.map((st){final count=hallTables.where((t)=>t.status==st).length;return Chip(label:Text('${st[0].toUpperCase()}${st.substring(1)} $count'));}).toList())),
            Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[Expanded(child:Text(hall.name,style:Theme.of(context).textTheme.titleLarge)),Text('${hallTables.length} tables'),IconButton(onPressed:()=>tableDialog(hallId),icon:const Icon(Icons.add_circle,color:Color(0xFF6C63FF),size:30))])),
            const Divider(height:1),
            Expanded(child:hallTables.isEmpty?empty('No tables in this hall','Add a table and set its seating capacity.'):GridView.builder(
              padding:const EdgeInsets.all(12),gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:190,mainAxisExtent:154,crossAxisSpacing:10,mainAxisSpacing:10),itemCount:hallTables.length,
              itemBuilder:(context,i){final t=hallTables[i];final color=statusColor(t.status);return Card(child:InkWell(onTap:()=>tableDialog(hallId,table:t),child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[Icon(t.shape=='round'?Icons.circle_outlined:t.shape=='square'?Icons.crop_square:Icons.table_restaurant,color:color),const Spacer(),PopupMenuButton<String>(onSelected:(v)async{await repo!.updateStatus(t.id,v);reload();},itemBuilder:(_)=>TablesRepository.statuses.map((v)=>PopupMenuItem(value:v,child:Text(label(v)))).toList())]),
                const Spacer(),Text(t.name,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold)),Text('Seats: ${t.capacity}'),const SizedBox(height:5),
                Text(label(t.status),style:TextStyle(color:color,fontWeight:FontWeight.w700)),
              ]))));})),
          ]);
        });}),
  );
  Widget empty(String title,String sub)=>Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[const Icon(Icons.table_restaurant_outlined,size:52,color:Color(0xFF6C63FF)),const SizedBox(height:12),Text(title,style:Theme.of(context).textTheme.titleLarge),Text(sub,textAlign:TextAlign.center),const SizedBox(height:12),FilledButton.icon(onPressed:hallDialog,icon:const Icon(Icons.add),label:const Text('Add hall'))])));
  Color statusColor(String s)=>switch(s){'occupied'=>Colors.orange,'reserved'=>Colors.blue,'cleaning'=>Colors.purple,_=>Colors.green};
  String label(String s)=>switch(s){'occupied'=>'Occupied','reserved'=>'Reserved','cleaning'=>'Cleaning',_=>'Free'};
  Future<void> hallDialog()async{
    final c=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Add hall'),content:TextField(controller:c,autofocus:true,decoration:const InputDecoration(labelText:'Hall name',hintText:'Main Hall')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,c.text),child:const Text('Save'))]));
    c.dispose();if(name!=null&&name.trim().isNotEmpty){try{final d=await repo!.load();await repo!.addHall(d.branchId,name);reload();}catch(e){message(e.toString());}}
  }
  Future<void> tableDialog(String hallId,{DiningTable? table})async{
    final n=TextEditingController(text:table?.name??'');final cap=TextEditingController(text:'${table?.capacity??4}');
    var shape=table?.shape??'rectangle';var status=table?.status??'free';
    final save=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setDialog)=>AlertDialog(
      title:Text(table==null?'Add table':'Edit table'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:n,decoration:const InputDecoration(labelText:'Table name')),
        TextField(controller:cap,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Seating capacity')),
        DropdownButtonFormField<String>(value:shape,decoration:const InputDecoration(labelText:'Shape'),items:const [DropdownMenuItem(value:'rectangle',child:Text('Rectangle')),DropdownMenuItem(value:'square',child:Text('Square')),DropdownMenuItem(value:'round',child:Text('Round'))],onChanged:(v)=>setDialog(()=>shape=v??'rectangle')),
        DropdownButtonFormField<String>(value:status,decoration:const InputDecoration(labelText:'Status'),items:TablesRepository.statuses.map((v)=>DropdownMenuItem(value:v,child:Text(label(v)))).toList(),onChanged:(v)=>setDialog(()=>status=v??'free')),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    )));
    if(save==true){try{await repo!.saveTable(id:table?.id,hallId:hallId,name:n.text,capacity:int.parse(cap.text),shape:shape,status:status);reload();}catch(e){message('Check table details: $e');}}
    n.dispose();cap.dispose();
  }
  void message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
}