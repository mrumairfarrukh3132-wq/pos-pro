import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/database/database_provider.dart';
import 'tables_repository.dart';
import '../../core/widgets/pos_navigation.dart';

class TablesScreen extends ConsumerStatefulWidget {
  const TablesScreen({super.key});
  @override
  ConsumerState<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends ConsumerState<TablesScreen> {
  TablesRepository? _repo;
  Future<TablesData>? _future;
  String? _selectedHall;
  bool _floorPlan = true;
  final Map<String, Offset> _dragOffsets = {};

  void _reload() {
    if (_repo != null) setState(() => _future = _repo!.load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),
        title: const Text('Tables & halls'),
        actions: [
          IconButton(
            tooltip: _floorPlan ? 'Grid view' : 'Floor plan',
            onPressed: () => setState(() => _floorPlan = !_floorPlan),
            icon: Icon(_floorPlan ? Icons.grid_view : Icons.map_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addHall,
        icon: const Icon(Icons.add_business),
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
                return Center(child: Text('Could not load tables: ${snapshot.error}'));
              }
              final data = snapshot.data!;
              if (data.halls.isEmpty) {
                return _empty('No halls yet', 'Create your first hall, for example Main Hall.');
              }
              final hallId = data.halls.any((h) => h.id == _selectedHall)
                  ? _selectedHall!
                  : data.halls.first.id;
              _selectedHall = hallId;
              final hall = data.halls.firstWhere((h) => h.id == hallId);
              final tables = data.tables.where((t) => t.hallId == hallId).toList();
              return Column(children: [
                SizedBox(
                  height: 58,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.all(8),
                    children: data.halls.map((h) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(h.name),
                        selected: h.id == hallId,
                        onSelected: (_) => setState(() => _selectedHall = h.id),
                      ),
                    )).toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Wrap(
                    spacing: 8,
                    children: TablesRepository.statuses.map((status) {
                      final count = tables.where((t) => t.status == status).length;
                      return Chip(label: Text('${_label(status)} $count'));
                    }).toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    Expanded(child: Text(hall.name, style: Theme.of(context).textTheme.titleLarge)),
                    Text('${tables.length} tables'),
                    IconButton(
                      tooltip: 'Add table',
                      onPressed: () => _editTable(hallId),
                      icon: const Icon(Icons.add_circle, color: Color(0xFF6C63FF), size: 30),
                    ),
                  ]),
                ),
                const Divider(height: 1),
                Expanded(
                  child: tables.isEmpty
                      ? _empty('No tables in this hall', 'Add a table and set its seating capacity.')
                      : _floorPlan
                          ? _floorPlanCanvas(tables, hallId)
                          : GridView.builder(
                              padding: const EdgeInsets.all(12),
                              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 190, mainAxisExtent: 154,
                                crossAxisSpacing: 10, mainAxisSpacing: 10,
                              ),
                              itemCount: tables.length,
                              itemBuilder: (context, index) => _tableCard(tables[index]),
                            ),
                ),
              ]);
            },
          );
        },
      ),
    );
  }

  Widget _floorPlanCanvas(List<DiningTable> tables, String hallId) {
    return InteractiveViewer(
      minScale: 0.45,
      maxScale: 2.5,
      boundaryMargin: const EdgeInsets.all(100),
      constrained: false,
      child: Container(
        width: TablesRepository.canvasWidth,
        height: TablesRepository.canvasHeight,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .25),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Stack(children: [
          for (final table in tables)
            _positionedTable(table, hallId),
        ]),
      ),
    );
  }

  Widget _positionedTable(DiningTable table, String hallId) {
    final offset = _dragOffsets[table.id] ?? Offset(table.x, table.y);
    final color = _statusColor(table.status);
    final round = table.shape == 'round';
    return Positioned(
      left: offset.dx,
      top: offset.dy,
      width: table.width,
      height: table.height,
      child: GestureDetector(
        onPanUpdate: (details) {
          setState(() {
            final next = _dragOffsets[table.id] ?? Offset(table.x, table.y);
            _dragOffsets[table.id] = Offset(
              (next.dx + details.delta.dx).clamp(0, TablesRepository.canvasWidth - table.width).toDouble(),
              (next.dy + details.delta.dy).clamp(0, TablesRepository.canvasHeight - table.height).toDouble(),
            );
          });
        },
        onPanEnd: (_) async {
          final next = _dragOffsets[table.id] ?? Offset(table.x, table.y);
          final x = (next.dx / 10).round() * 10.0;
          final y = (next.dy / 10).round() * 10.0;
          try {
            await _repo!.updateLayout(
              tableId: table.id, hallId: hallId, x: x, y: y,
              width: table.width, height: table.height, rotation: table.rotation,
            );
            _dragOffsets.remove(table.id);
            _reload();
          } catch (error) {
            _dragOffsets.remove(table.id);
            _reload();
            _message(error.toString());
          }
        },
        onTap: () => _editTable(hallId, table: table),
        child: Transform.rotate(
          angle: table.rotation * 3.141592653589793 / 180,
          child: Material(
            color: color.withValues(alpha: .14),
            elevation: 3,
            shape: round
                ? const CircleBorder(side: BorderSide(color: Colors.deepPurple))
                : RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(table.shape == 'square' ? 12 : 8),
                    side: BorderSide(color: color, width: 2),
                  ),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(round ? Icons.circle_outlined : Icons.table_restaurant, color: color, size: 20),
                Text(table.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('${table.capacity} seats • ${_label(table.status)}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 120),
                  onSelected: (value) async {
                    try {
                      if (value == 'rotate' || value == 'resize' || value == 'shrink') {
                        await _repo!.updateLayout(
                          tableId: table.id,
                          hallId: hallId,
                          x: table.x,
                          y: table.y,
                          width: value == 'resize'
                              ? (table.width + 20).clamp(80, 260).toDouble()
                              : value == 'shrink'
                                  ? (table.width - 20).clamp(80, 260).toDouble()
                                  : table.width,
                          height: value == 'resize'
                              ? (table.height + 10).clamp(60, 220).toDouble()
                              : value == 'shrink'
                                  ? (table.height - 10).clamp(60, 220).toDouble()
                                  : table.height,
                          rotation: value == 'rotate' ? table.rotation + 90 : table.rotation,
                        );
                      } else {
                        await _repo!.updateStatus(table.id, value);
                      }
                      _reload();
                    } catch (error) {
                      _message(error.toString());
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rotate', child: Text('Rotate 90°')),
                    const PopupMenuItem(value: 'resize', child: Text('Increase size')),
                    const PopupMenuItem(value: 'shrink', child: Text('Decrease size')),
                    const PopupMenuDivider(),
                    ...TablesRepository.statuses.map(
                      (value) => PopupMenuItem(value: value, child: Text(_label(value))),
                    ),
                  ],
                  child: const Icon(Icons.more_horiz, size: 18),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(String title, String subtitle) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.table_restaurant_outlined, size: 52, color: Color(0xFF6C63FF)),
        const SizedBox(height: 12),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        Text(subtitle, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: _addHall, icon: const Icon(Icons.add), label: const Text('Add hall')),
      ]),
    ),
  );

  Widget _tableCard(DiningTable table) {
    final color = _statusColor(table.status);
    return Card(
      child: InkWell(
        onTap: () => _editTable(table.hallId, table: table),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(table.shape == 'round' ? Icons.circle_outlined
                  : table.shape == 'square' ? Icons.crop_square : Icons.table_restaurant, color: color),
              const Spacer(),
              PopupMenuButton<String>(
                onSelected: (value) async {
                  try { await _repo!.updateStatus(table.id, value); _reload(); }
                  catch (error) { _message(error.toString()); }
                },
                itemBuilder: (_) => TablesRepository.statuses.map(
                  (value) => PopupMenuItem(value: value, child: Text(_label(value))),
                ).toList(),
              ),
            ]),
            const Spacer(),
            Text(table.name, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            Text('Seats: ${table.capacity}'),
            const SizedBox(height: 5),
            Text(_label(table.status), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }

  Color _statusColor(String status) => switch (status) {
    'occupied' => Colors.orange, 'reserved' => Colors.blue,
    'cleaning' => Colors.purple, _ => Colors.green,
  };

  String _label(String status) => switch (status) {
    'occupied' => 'Occupied', 'reserved' => 'Reserved',
    'cleaning' => 'Cleaning', _ => 'Free',
  };

  Future<void> _addHall() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add hall'),
        content: TextField(controller: controller, autofocus: true,
          decoration: const InputDecoration(labelText: 'Hall name', hintText: 'Main Hall')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.trim().isNotEmpty) {
      try {
        final data = await _repo!.load();
        await _repo!.addHall(data.branchId, name);
        _reload();
      } catch (error) { _message(error.toString()); }
    }
  }

  Future<void> _editTable(String hallId, {DiningTable? table}) async {
    final name = TextEditingController(text: table?.name ?? '');
    final capacity = TextEditingController(text: '${table?.capacity ?? 4}');
    var shape = table?.shape ?? 'rectangle';
    var status = table?.status ?? 'free';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: Text(table == null ? 'Add table' : 'Edit table'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Table name')),
          TextField(controller: capacity, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Seating capacity')),
          DropdownButtonFormField<String>(
            value: shape, decoration: const InputDecoration(labelText: 'Shape'),
            items: const [
              DropdownMenuItem(value: 'rectangle', child: Text('Rectangle')),
              DropdownMenuItem(value: 'square', child: Text('Square')),
              DropdownMenuItem(value: 'round', child: Text('Round')),
            ],
            onChanged: (value) => setDialog(() => shape = value ?? 'rectangle'),
          ),
          DropdownButtonFormField<String>(
            value: status, decoration: const InputDecoration(labelText: 'Status'),
            items: TablesRepository.statuses.map((value) =>
              DropdownMenuItem(value: value, child: Text(_label(value)))).toList(),
            onChanged: (value) => setDialog(() => status = value ?? 'free'),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      )),
    );
    if (saved == true) {
      try {
        await _repo!.saveTable(
          id: table?.id, hallId: hallId, name: name.text,
          capacity: int.parse(capacity.text), shape: shape, status: status,
        );
        _reload();
      } catch (error) { _message('Check table details: $error'); }
    }
    name.dispose();
    capacity.dispose();
  }

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
