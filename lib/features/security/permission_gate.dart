import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';

class PermissionGate extends ConsumerWidget {
  const PermissionGate({super.key, required this.permission, required this.child});
  final String permission;
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile=ref.watch(restaurantProfileProvider);
    final database=ref.watch(posDatabaseProvider);
    return profile.when(
      loading:()=>const Scaffold(body:Center(child:CircularProgressIndicator())),
      error:(e,_)=>Scaffold(body:Center(child:Text('Profile error: $e'))),
      data:(restaurant)=>database.when(
        loading:()=>const Scaffold(body:Center(child:CircularProgressIndicator())),
        error:(e,_)=>Scaffold(body:Center(child:Text('Database error: $e'))),
        data:(db)=>FutureBuilder<bool>(
          future:() async {
            final shifts=await db.raw.rawQuery("""
              SELECT s.cashier_id FROM shifts s JOIN cash_drawers d ON d.id=s.drawer_id
              WHERE d.branch_id=? AND s.status='open' AND d.is_active=1
              ORDER BY s.opened_at DESC LIMIT 1
            """,[restaurant.branchId]);
            if(shifts.isEmpty)return false;
            return SecurityRepository(db).hasPermission(shifts.first['cashier_id']! as String,permission);
          }(),
          builder:(context,snapshot){
            if(!snapshot.hasData){
              if(snapshot.hasError)return Scaffold(body:Center(child:Text('Security check failed: ${snapshot.error}')));
              return const Scaffold(body:Center(child:CircularProgressIndicator()));
            }
            if(snapshot.data==true)return child;
            return Scaffold(appBar:AppBar(title:const Text('Access restricted')),body:Center(child:Padding(
              padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
                const Icon(Icons.lock_outline,size:48),const SizedBox(height:12),
                const Text('Is screen ke liye active cashier role ko permission nahi hai.'),
                const SizedBox(height:12),
                FilledButton(onPressed:()=>context.go('/shifts'),child:const Text('Open / switch cashier shift')),
                TextButton(onPressed:()=>context.go('/'),child:const Text('Dashboard')),
              ]),
            )));
          },
        ),
      ),
    );
  }
}
