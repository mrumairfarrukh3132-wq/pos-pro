import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import 'kot_repository.dart';
import '../../core/widgets/pos_navigation.dart';
import '../security/session_store.dart';
import '../security/security_repository.dart';
import '../settings/restaurant_profile_provider.dart';

class KotScreen extends ConsumerStatefulWidget {
  const KotScreen({super.key});

  @override
  ConsumerState<KotScreen> createState() => _KotScreenState();
}

class _KotScreenState extends ConsumerState<KotScreen> {
  KotRepository? _repository;
  Future<List<Map<String, Object?>>>? _ticketsFuture;

  Future<void> _refresh() async {
    final future = _repository!.loadActiveTickets();
    setState(() => _ticketsFuture = future);
    await future;
  }

  String _age(String createdAt) {
    final created = DateTime.tryParse(createdAt)?.toLocal();
    if (created == null) return '';
    final minutes = DateTime.now().difference(created).inMinutes;
    if (minutes < 1) return 'Just now';
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60}h ${minutes % 60}m';
  }

  Future<void> _changeStatus(String id, String status) async {
    await _repository!.updateTicketStatus(id, status);
    final db = await ref.read(posDatabaseProvider.future);
    final profile = await ref.read(restaurantProfileProvider.future);
    await SecurityRepository(db).recordActivity(
      branchId: profile.branchId, actorId: await PosSessionStore.userId(),
      action: 'kot_status_changed', entityType: 'kot', entityId: id,
      reason: 'Kitchen ticket moved to ' + status,
      details: {'status': status},
    );
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Kitchen Orders (KOT)'),actions:[IconButton(tooltip:'My PIN',onPressed:()=>GoRouter.of(context).push('/account'),icon:const Icon(Icons.person_outline_rounded)),IconButton(tooltip:'Logout',onPressed:() async {await PosSessionStore.signOut();if(context.mounted)GoRouter.of(context).go('/login');},icon:const Icon(Icons.logout_rounded))]),
      body: ref.watch(posDatabaseProvider).when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Database error: $error')),
        data: (db) {
          _repository ??= KotRepository(db);
          _ticketsFuture ??= _repository!.loadActiveTickets();
          return FutureBuilder<List<Map<String, Object?>>>(
            future: _ticketsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('KOT load error: ${snapshot.error}'));
              }
              final tickets = snapshot.data ?? [];
              if (tickets.isEmpty) {
                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(children: const [
                    SizedBox(height: 220),
                    Center(child: Text('No active kitchen tickets.')),
                  ]),
                );
              }
              return RefreshIndicator(
                onRefresh: _refresh,
                child: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: tickets.length,
                  itemBuilder: (context, index) {
                    final ticket = tickets[index];
                    final items = ticket['items'] as List<Map<String, Object?>>;
                    final status = ticket['status']! as String;
                    final id = ticket['id']! as String;
                    final createdAt = ticket['created_at']! as String;
                    final nextStatus = status == 'pending'
                        ? 'preparing'
                        : status == 'preparing'
                            ? 'ready'
                            : 'served';
                    final nextLabel = status == 'pending'
                        ? 'Start preparing'
                        : status == 'preparing'
                            ? 'Mark ready'
                            : 'Mark served';
                    final orderType = (ticket['order_type'] as String)
                        .replaceAll('_', ' ')
                        .toUpperCase();
                    final tableName = ticket['table_name'] as String?;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                child: Text(
                                  'KOT #${ticket['ticket_no']} • Order #${ticket['order_no']}',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                              ),
                              Chip(label: Text(status.toUpperCase())),
                            ]),
                            Text(
                              '${ticket['department_name'] ?? 'Kitchen'} • $orderType${tableName == null ? '' : ' • Table $tableName'}',
                            ),
                            Row(children: [
                              const Icon(Icons.person_outline_rounded, size: 15),
                              const SizedBox(width: 5),
                              Expanded(child: Text('Order taker: ${ticket['order_taker_name'] ?? ((ticket['source'] == 'qr') ? 'Customer QR' : 'POS Staff')}')),
                            ]),
                            Text('Order placed: ${ticket['order_opened_at']} • KOT sent: ${ticket['sent_at'] ?? createdAt}'),
                            Text(
                              'Waiting: ${_age(createdAt)}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Divider(),
                            ...items.map((item) {
                              final qty = (item['qty_milli'] as int) / 1000;
                              final qtyText = qty == qty.roundToDouble()
                                  ? qty.toStringAsFixed(0)
                                  : qty.toStringAsFixed(2);
                              final variant = item['variant_name_snapshot'] as String?;
                              final notes = item['item_notes'] as String?;
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('$qtyText × ',
                                      style: const TextStyle(fontWeight: FontWeight.bold)),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(item['item_name_snapshot']! as String,
                                            style: const TextStyle(fontWeight: FontWeight.w600)),
                                          if (variant != null && variant.isNotEmpty)
                                            Text(variant),
                                          if (notes != null && notes.isNotEmpty)
                                            Text('Note: $notes'),
                                          Text('Required: ${item['prep_time_minutes'] ?? 15} min • Added: ${item['added_at'] ?? createdAt}',
                                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                            const SizedBox(height: 8),
                            Row(children: [
                              const Spacer(),
                              FilledButton(
                                onPressed: () => _changeStatus(id, nextStatus),
                                child: Text(nextLabel),
                              ),
                            ]),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}
