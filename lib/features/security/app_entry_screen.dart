import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/database_provider.dart';
import 'session_store.dart';
import 'security_repository.dart';
import '../settings/restaurant_profile_provider.dart';

class AppEntryScreen extends ConsumerStatefulWidget {
  const AppEntryScreen({super.key});
  @override
  ConsumerState<AppEntryScreen> createState() => _AppEntryScreenState();
}

class _AppEntryScreenState extends ConsumerState<AppEntryScreen> {
  @override
  void initState() {
    super.initState();
    _route();
  }

  Future<void> _route() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      await SecurityRepository(db).ensureDefaults(profile.branchId);
      final userId = await PosSessionStore.userId();
      if (!mounted) return;
      if (userId == null) {
        context.go('/login');
        return;
      }
      final rows = await db.raw.rawQuery('''
        SELECT u.id, GROUP_CONCAT(r.name, ', ') AS roles
        FROM users u LEFT JOIN user_roles ur ON ur.user_id=u.id
        LEFT JOIN roles r ON r.id=ur.role_id
        WHERE u.id=? AND u.is_active=1 GROUP BY u.id LIMIT 1
      ''', [userId]);
      if (!mounted) return;
      if (rows.isEmpty) {
        await PosSessionStore.signOut();
        context.go('/login');
        return;
      }
      final rolesText = rows.first['roles'] as String? ?? '';
      await PosSessionStore.signIn(userId, roles: rolesText);
      final roles = rolesText.toLowerCase();
      if (roles.contains('kitchen')) {
        context.go('/kot');
      } else if (roles.contains('order taker') || roles.contains('waiter')) {
        context.go('/order-entry');
      } else if (roles.contains('cashier')) {
        context.go('/shifts');
      } else {
        context.go('/dashboard');
      }
    } catch (_) {
      if (mounted) context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: CircularProgressIndicator()),
  );
}
