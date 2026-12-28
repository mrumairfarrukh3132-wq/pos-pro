import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import 'session_store.dart';

class PermissionGate extends ConsumerWidget {
  const PermissionGate({super.key, required this.permission, required this.child, this.allowWhenNoUsers = false});
  final String permission;
  final Widget child;
  final bool allowWhenNoUsers;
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
            final userId = await PosSessionStore.userId();
            if (userId == null) {
              if (!allowWhenNoUsers) return false;
              final users = await db.raw.query('users', where: 'branch_id = ?', whereArgs: [restaurant.branchId]);
              return users.isEmpty;
            }
            return SecurityRepository(db).hasPermission(restaurant.branchId, userId, permission);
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
                const Text('Is screen ke liye logged-in staff role ko permission nahi hai.'),
                const SizedBox(height:12),
                FilledButton(onPressed:()=>context.go('/login'),child:const Text('Login with authorized staff account')),
                TextButton(onPressed:()=>context.go('/'),child:const Text('Dashboard')),
              ]),
            )));
          },
        ),
      ),
    );
  }
}
