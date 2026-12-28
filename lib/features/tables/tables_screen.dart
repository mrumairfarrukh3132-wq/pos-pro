import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import '../../core/widgets/pos_navigation.dart';
import 'tables_repository.dart';

class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});
  @override
  ConsumerState<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends ConsumerState<TablesScreen> {
  TablesRepository? _repo;
  Future<TablesData>? _future;

  void _reload() {
    if (_repo != null) setState(() => _future = _repo!.load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(
        leading: const PosMenuButton(),
        title: const Text('Halls & table counts'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editHall(),
        icon: const Icon(Icons.add_business_rounded),
        label: const Text('Add hall'),
      ),
      body: ref.watch(posDatabaseProvider).when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Database error: $error')),
        data: (database) {
          _repo ??= TablesRepository(database);
          _future ??= _repo!.load();
          return FutureBuilder<TablesData>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Could not load halls: ${snapshot.error}'));
              }
              final data = snapshot.data!;
              if (data.halls.isEmpty) {
                return _emptyState();
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                children: [
                  Text('Restaurant halls',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 5),
                  Text('Har hall mein tables ki tadaad set karein. Table dragging, resizing aur floor plan yahan nahi hain.',
                    style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 16),
                  LayoutBuilder(builder: (context, constraints) {
                    final columns = constraints.maxWidth > 700 ? 2 : 1;
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: data.halls.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        mainAxisExtent: 128,
                      ),
                      itemBuilder: (context, index) {
                        final hall = data.halls[index];
                        return Card(
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _editHall(hall: hall, branchId: data.branchId),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Row(children: [
                                Container(
                                  width: 54, height: 54,
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.primaryContainer,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Icon(Icons.meeting_room_rounded,
                                    size: 28, color: Theme.of(context).colorScheme.onPrimaryContainer),
                                ),
                                const SizedBox(width: 14),
                                Expanded(child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(hall.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                                    const SizedBox(height: 6),
                                    Text('${hall.tableCount} tables',
                                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                        color: Theme.of(context).colorScheme.primary,
                                        fontWeight: FontWeight.w800)),
                                  ],
                                )),
                                IconButton(
                                  tooltip: 'Edit hall and table count',
                                  onPressed: () => _editHall(hall: hall, branchId: data.branchId),
                                  icon: const Icon(Icons.edit_rounded),
                                ),
                              ]),
                            ),
                          ),
                        );
                      },
                    );
                  }),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(children: [
                        const Icon(Icons.info_outline_rounded),
                        const SizedBox(width: 10),
                        Expanded(child: Text('Dine-in order banate waqt active table numbers select kiye ja sakte hain. Yahan sirf halls aur unki total tadaad manage hoti hai.')),
                      ]),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _emptyState() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.meeting_room_outlined, size: 56, color: Color(0xFF6C63FF)),
        const SizedBox(height: 14),
        Text('No halls yet', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        const Text('Add your first hall and enter how many tables it has.',
          textAlign: TextAlign.center),
        const SizedBox(height: 14),
        FilledButton.icon(onPressed: () => _editHall(),
          icon: const Icon(Icons.add), label: const Text('Add hall')),
      ]),
    ),
  );

  Future<void> _editHall({DiningHall? hall, String? branchId}) async {
    final name = TextEditingController(text: hall?.name ?? '');
    final count = TextEditingController(text: '${hall?.tableCount ?? 10}');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(hall == null ? 'Add hall' : 'Edit hall'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Hall name', hintText: 'Main Hall'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: count,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Total tables in this hall',
              hintText: 'e.g. 20',
              helperText: 'Sirf tadaad enter karein; table positions ki zaroorat nahi.',
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (saved == true) {
      try {
        final data = await _repo!.load();
        final tableCount = int.parse(count.text.trim());
        if (hall == null) {
          await _repo!.addHall(data.branchId, name.text, tableCount);
        } else {
          await _repo!.updateHall(
            hallId: hall.id,
            branchId: branchId ?? data.branchId,
            name: name.text,
            tableCount: tableCount,
          );
        }
        _reload();
      } catch (error) {
        _message('Hall details check karein: $error');
      }
    }
    name.dispose();
    count.dispose();
  }

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
