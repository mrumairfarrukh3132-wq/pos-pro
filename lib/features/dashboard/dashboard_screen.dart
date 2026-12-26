import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
class DashboardScreen extends StatelessWidget {
 const DashboardScreen({super.key});
 @override Widget build(BuildContext context){
  final fg=Theme.of(context).colorScheme.onSurface;
  return Scaffold(appBar:AppBar(title:const Row(children:[Icon(Icons.point_of_sale_rounded,color:Color(0xFF6C63FF)),SizedBox(width:10),Text('POS PRO',style:TextStyle(fontWeight:FontWeight.w800))]),actions:[IconButton(tooltip:'Settings',onPressed:()=>context.go('/settings'),icon:const Icon(Icons.settings_outlined))]),
   body:SafeArea(child:ListView(padding:const EdgeInsets.all(18),children:[
    Text('Restaurant overview',style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),const SizedBox(height:5),Text('Your business at a glance',style:TextStyle(color:fg.withValues(alpha:.65))),const SizedBox(height:20),
    const Wrap(spacing:12,runSpacing:12,children:[_MetricCard(title:'Today sales',value:'Rs 0',icon:Icons.payments_outlined),_MetricCard(title:'Orders',value:'0',icon:Icons.receipt_long_outlined),_MetricCard(title:'Running orders',value:'0',icon:Icons.hourglass_top_rounded),_MetricCard(title:'Open tables',value:'0',icon:Icons.table_restaurant_outlined)]),
    const SizedBox(height:22),Text('Quick actions',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w700)),const SizedBox(height:12),
    _ActionTile(icon:Icons.restaurant_menu,title:'Menu management',subtitle:'Categories, items, prices and availability',onTap:()=>context.go('/menu')),
    _ActionTile(icon:Icons.add_shopping_cart,title:'New sale',subtitle:'Start a customer bill',onTap:()=>context.go('/billing')),
    _ActionTile(icon:Icons.kitchen,title:'Kitchen orders',subtitle:'View and manage KOT tickets',onTap:()=>context.go('/kot')),
    _ActionTile(icon:Icons.soup_kitchen_outlined,title:'Kitchen departments',subtitle:'Manage BBQ, Chinese, Drinks and other stations',onTap:()=>context.go('/kitchen-departments')),
    _ActionTile(icon:Icons.print_outlined,title:'Printers & receipts',subtitle:'Bluetooth, USB, Wi-Fi printers and test print',onTap:()=>context.go('/printers')),
    _ActionTile(icon:Icons.table_bar,title:'Tables & halls',subtitle:'Manage halls, tables, seating and status',onTap:()=>context.go('/tables')),
    _ActionTile(icon:Icons.point_of_sale,title:'Cash drawer & shifts',subtitle:'Open or close a cashier shift',onTap:()=>context.go('/shifts')),
    _ActionTile(icon:Icons.bar_chart_rounded,title:'Sales reports',subtitle:'Daily sales, payments, discounts and bills',onTap:()=>context.go('/reports')),
    _ActionTile(icon:Icons.inventory_2_outlined,title:'Inventory & expenses',subtitle:'Ingredients, recipes, suppliers, purchases and wastage',onTap:()=>context.go('/inventory')),
    _ActionTile(icon:Icons.people_alt_outlined,title:'Customers & loyalty',subtitle:'Customer directory, visit history and reward points',onTap:()=>context.go('/customers')),
    _ActionTile(icon:Icons.admin_panel_settings_outlined,title:'Users, roles & security',subtitle:'Staff accounts, role permissions and audit history',onTap:()=>context.go('/security')),
    _ActionTile(icon:Icons.sync_alt,title:'Branches & device sync',subtitle:'Manage branches, register POS and kitchen devices',onTap:()=>context.go('/sync')),
    const SizedBox(height:12),Text('Offline-first • Secure • Built for restaurants',textAlign:TextAlign.center,style:TextStyle(color:fg.withValues(alpha:.55),fontSize:12)),
   ])));
 }
}
class _MetricCard extends StatelessWidget {
 const _MetricCard({required this.title,required this.value,required this.icon});
 final String title,value;final IconData icon;
 @override Widget build(BuildContext context)=>SizedBox(width:160,child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:const Color(0xFF6C63FF)),const SizedBox(height:14),Text(value,style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),const SizedBox(height:4),Text(title,style:Theme.of(context).textTheme.bodySmall)]))));
}
class _ActionTile extends StatelessWidget {
 const _ActionTile({required this.icon,required this.title,required this.subtitle,this.onTap});
 final IconData icon;final String title,subtitle;final VoidCallback? onTap;
 @override Widget build(BuildContext context)=>Card(child:ListTile(leading:CircleAvatar(backgroundColor:const Color(0xFF6C63FF).withValues(alpha:.14),child:Icon(icon,color:const Color(0xFF6C63FF))),title:Text(title,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(subtitle),trailing:const Icon(Icons.chevron_right_rounded),onTap:onTap));
}