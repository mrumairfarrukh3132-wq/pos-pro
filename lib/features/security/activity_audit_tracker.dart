import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import 'session_store.dart';

class ActivityAuditTracker extends ConsumerStatefulWidget {
  const ActivityAuditTracker({super.key, required this.route, required this.child});
  final String route;
  final Widget child;
  @override
  ConsumerState<ActivityAuditTracker> createState() => _ActivityAuditTrackerState();
}

class _ActivityAuditTrackerState extends ConsumerState<ActivityAuditTracker> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _record());
  }

  Future<void> _record() async {
    if (widget.route == '/' || widget.route == '/login' || widget.route == '/activity-history') return;
    try {
      final userId = await PosSessionStore.userId();
      if (userId == null) return;
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final active = await db.raw.query('users', columns: ['id'],
        where: 'id=? AND branch_id=? AND is_active=1',
        whereArgs: [userId, profile.branchId], limit: 1);
      if (active.isEmpty) return;
      final roles = await db.raw.rawQuery(
        'SELECT GROUP_CONCAT(r.name, ", ") AS roles FROM user_roles ur JOIN roles r ON r.id=ur.role_id WHERE ur.user_id=?',
        [userId],
      );
      await SecurityRepository(db).recordActivity(
        branchId: profile.branchId, actorId: userId,
        action: 'screen_opened', entityType: 'screen', entityId: widget.route,
        reason: 'Staff opened ' + widget.route,
        details: {'route': widget.route, 'roles': roles.first['roles'] ?? ''},
      );
    } catch (_) {
      // Audit capture must never block POS operations.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
