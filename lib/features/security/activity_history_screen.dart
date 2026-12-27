import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import '../../core/widgets/pos_navigation.dart';
import '../../core/widgets/pos_motion.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import 'session_store.dart';

class ActivityHistoryScreen extends ConsumerStatefulWidget {
  const ActivityHistoryScreen({super.key});
  @override
  ConsumerState<ActivityHistoryScreen> createState() => _ActivityHistoryScreenState();
}

class _ActivityHistoryScreenState extends ConsumerState<ActivityHistoryScreen> {
  List<Map<String,Object?>> logs = [];
  bool loading = true;
  String? error;
  String filter = 'all';
  final search = TextEditingController();
  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { search.dispose(); super.dispose(); }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final userId = await PosSessionStore.userId();
      if (userId == null) throw StateError('Owner login required.');
      final owner = await db.raw.rawQuery('''
        SELECT COUNT(*) AS n FROM user_roles ur JOIN roles r ON r.id=ur.role_id
        JOIN users u ON u.id=ur.user_id
        WHERE ur.user_id=? AND u.branch_id=? AND u.is_active=1 AND r.name='Owner'
      ''', [userId, profile.branchId]);
      if ((owner.first['n'] as int? ?? 0) == 0) throw StateError('Activity History sirf Owner dekh sakta hai.');
      final rows = await SecurityRepository(db).audit(profile.branchId, limit: 2000);
      if (!mounted) return;
      setState(() { logs = rows; loading = false; });
    } catch (e) { if (mounted) setState(() { error = e.toString(); loading = false; }); }
  }

  Map<String,int> get kotVisitsByStaff {
    final counts = <String,int>{};
    for (final row in logs) {
      if (row['action'] == 'screen_opened' && row['entity_id'] == '/kot') {
        final name = (row['actor_name'] ?? 'Unknown staff').toString();
        counts[name] = (counts[name] ?? 0) + 1;
      }
    }
    return counts;
  }

  List<Map<String,Object?>> get visible {
    final q = search.text.trim().toLowerCase();
    return logs.where((row) {
      final action = (row['action'] ?? '').toString().toLowerCase();
      final entity = (row['entity_type'] ?? '').toString().toLowerCase();
      final route = (row['entity_id'] ?? '').toString().toLowerCase();
      final actor = (row['actor_name'] ?? 'system').toString().toLowerCase();
      final details = (row['details_json'] ?? '').toString().toLowerCase();
      final reason = (row['reason'] ?? '').toString().toLowerCase();
      final match = switch (filter) {
        'kot' => action.contains('kot') || route.contains('/kot'),
        'bill' => action.contains('bill') || action.contains('payment') || entity.contains('bill'),
        'report' => action.contains('report') || route.contains('/reports'),
        'cash' => action.contains('shift') || action.contains('cash') || route.contains('/shifts'),
        'security' => action.contains('login') || action.contains('password') || action.contains('staff'),
        _ => true,
      };
      return match && (q.isEmpty || ('$action $entity $route $actor $details $reason').contains(q));
    }).toList();
  }

  IconData iconFor(Map<String,Object?> row) {
    final action = (row['action'] ?? '').toString();
    final route = (row['entity_id'] ?? '').toString();
    if (action.contains('kot') || route.contains('/kot')) return Icons.soup_kitchen_rounded;
    if (action.contains('bill') || action.contains('payment')) return Icons.receipt_long_rounded;
    if (action.contains('report') || route.contains('/reports')) return Icons.query_stats_rounded;
    if (action.contains('cash') || action.contains('shift') || route.contains('/shifts')) return Icons.point_of_sale_rounded;
    if (action.contains('login') || action.contains('password')) return Icons.lock_outline_rounded;
    return Icons.history_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final rows = visible;
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(), title: const Text('Owner Activity History'),
        actions: [IconButton(onPressed: load, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded))]),
      body: SkeletonHandoff(loading: loading, content: error != null
        ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(error!)))
        : RefreshIndicator(onRefresh: load, child: ListView(padding: const EdgeInsets.all(14), children: [
          Card(child: ListTile(leading: const Icon(Icons.verified_user_rounded, size: 30),
            title: const Text('Staff activity record'),
            subtitle: Text(logs.length.toString() + ' latest events • Staff, screens and business activity'))),
          if (kotVisitsByStaff.isNotEmpty) Card(child: ExpansionTile(
            leading: const Icon(Icons.soup_kitchen_rounded),
            title: const Text('KOT visits by staff'),
            subtitle: const Text('How many times each staff member opened Kitchen Orders'),
            children: kotVisitsByStaff.entries.map((entry) => ListTile(
              dense: true, title: Text(entry.key), trailing: Text(entry.value.toString() + ' visits', style: const TextStyle(fontWeight: FontWeight.w800)),
            )).toList(),
          )),
          SearchExpand(expanded: true, controller: search, onChanged: (_) => setState(() {})),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final item in const [('all','All'),('kot','KOT'),('bill','Bills'),('report','Reports'),('cash','Cash'),('security','Security')])
              ChoiceChip(label: TabPillGlide(selected: filter == item.$1, child: Text(item.$2)),
                selected: filter == item.$1, onSelected: (_) => setState(() => filter = item.$1)),
          ]),
          const SizedBox(height: 8),
          if (rows.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No matching activity found.'))),
          for (final row in rows) Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: CircleAvatar(child: Icon(iconFor(row))),
              title: Text((row['action'] ?? 'activity').toString().replaceAll('_',' ').toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
              subtitle: Text((row['actor_name'] ?? 'System').toString() + ' • ' +
                (row['actor_roles'] ?? 'System').toString() + '\n' +
                (row['reason'] ?? row['entity_type']).toString() + '\n' +
                (row['created_at'] ?? '').toString(), maxLines: 4, overflow: TextOverflow.ellipsis),
              isThreeLine: true,
              onTap: () => showModalBottomSheet<void>(context: context, showDragHandle: true,
                builder: (ctx) => SafeArea(child: Padding(padding: const EdgeInsets.all(20),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text((row['action'] ?? 'Activity').toString().replaceAll('_',' '), style: Theme.of(ctx).textTheme.titleMedium),
                    Text('Staff: ' + (row['actor_name'] ?? 'System').toString()),
                    Text('Role: ' + (row['actor_roles'] ?? 'System').toString()),
                    Text('Section / record: ' + (row['entity_id'] ?? '').toString()),
                    Text('Time: ' + (row['created_at'] ?? '').toString()),
                    Text('Details: ' + (row['details_json'] ?? '{}').toString()),
                  ])))),
            ),
          ),
        ]))),
    );
  }
}
