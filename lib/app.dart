import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'core/theme/app_theme.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/menu/menu_screen.dart';
import 'features/settings/restaurant_settings_screen.dart';
import 'features/tables/tables_screen.dart';
import 'features/billing/billing_screen.dart';
import 'features/kot/kot_screen.dart';
import 'features/kot/kitchen_departments_screen.dart';
import 'features/printers/printer_settings_screen.dart';
import 'features/shifts/shifts_screen.dart';
import 'features/reports/reports_screen.dart';
import 'features/inventory/inventory_screen.dart';
import 'features/customers/customer_screen.dart';
import 'features/security/security_screen.dart';
class PosProApp extends StatelessWidget {
 const PosProApp({super.key});
 @override Widget build(BuildContext context) {
  final router=GoRouter(routes:[
   GoRoute(path:'/',builder:(context,state)=>const DashboardScreen()),
   GoRoute(path:'/settings',builder:(context,state)=>const RestaurantSettingsScreen()),
   GoRoute(path:'/menu',builder:(context,state)=>const MenuScreen()),
   GoRoute(path:'/tables',builder:(context,state)=>const TablesScreen()),
   GoRoute(path:'/billing',builder:(context,state)=>const BillingScreen()),
   GoRoute(path:'/kot',builder:(context,state)=>const KotScreen()),
   GoRoute(path:'/kitchen-departments',builder:(context,state)=>const KitchenDepartmentsScreen()),
   GoRoute(path:'/printers',builder:(context,state)=>const PrinterSettingsScreen()),
   GoRoute(path:'/shifts',builder:(context,state)=>const ShiftsScreen()),
   GoRoute(path:'/reports',builder:(context,state)=>const ReportsScreen()),
   GoRoute(path:'/inventory',builder:(context,state)=>const InventoryScreen()),
   GoRoute(path:'/customers',builder:(context,state)=>const CustomerScreen()),
   GoRoute(path:'/security',builder:(context,state)=>const SecurityScreen()),
  ]);
  return MaterialApp.router(title:'POS PRO',debugShowCheckedModeBanner:false,theme:AppTheme.light,darkTheme:AppTheme.dark,themeMode:ThemeMode.system,routerConfig:router);
 }
}