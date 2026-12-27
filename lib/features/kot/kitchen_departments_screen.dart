import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import 'kitchen_department_repository.dart';
import '../../core/widgets/pos_navigation.dart';

class KitchenDepartmentsScreen extends ConsumerStatefulWidget {
  const KitchenDepartmentsScreen({super.key});

  @override
  ConsumerState<KitchenDepartmentsScreen> createState() => _KitchenDepartmentsScreenState();
}

class _KitchenDepartmentsScreenState extends ConsumerState<KitchenDepartmentsScreen> {
  Future<List<KitchenDepartment>>? _future;
  KitchenDepartmentRepository? _repository;
  Future<List<KitchenPrinterOption>>? _printersFuture;

  void _reload() {
    if (_repository != null) setState(() => _future = _repository!.load());
  }

  @override
  Widget build(BuildContext context) {
    final database = ref.watch(posDatabaseProvider);
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Category-linked KOT stations')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add department'),
      ),
      body: database.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Database error: $error')),
        data: (db) {
          _repository ??= KitchenDepartmentRepository(db);
          _future ??= _repository!.load();
          _printersFuture ??= _repository!.loadPrinters();
          return FutureBuilder<List<KitchenDepartment>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text('Could not load departments: ${snapshot.error}'));
              }
              final departments = snapshot.data!;
              if (departments.isEmpty) {
                return const Center(child: Text('No kitchen departments yet. Add BBQ, Drinks, Chinese, etc.'));
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
                itemCount: departments.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final department = departments[index];
                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.soup_kitchen_outlined)),
                      title: Text(department.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(department.printerName == null
                          ? 'KOT printer: Automatic selection'
                          : 'KOT printer: ${department.printerName}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FutureBuilder<List<KitchenPrinterOption>>(
                            future: _printersFuture,
                            builder: (context, printerSnapshot) {
                              final printers = printerSnapshot.data ?? [];
                              return PopupMenuButton<String>(
                                tooltip: 'Assign KOT printer',
                                icon: const Icon(Icons.print_outlined),
                                onSelected: (value) => _assignPrinter(
                                  department,
                                  value == 'none' ? null : value,
                                ),
                                itemBuilder: (context) => [
                                  const PopupMenuItem(
                                    value: 'none',
                                    child: Text('Automatic selection'),
                                  ),
                                  ...printers.map((printer) => PopupMenuItem(
                                    value: printer.id,
                                    child: Text(printer.name),
                                  )),
                                ],
                              );
                            },
                          ),
                          IconButton(
                            tooltip: 'Rename department',
                            onPressed: () => _edit(department),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }


  Future<void> _assignPrinter(KitchenDepartment department, String? printerId) async {
    try {
      await _repository!.assignPrinter(department.id, printerId);
      _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Department printer assignment saved.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not assign printer: $error')),
        );
      }
    }
  }

  Future<void> _edit([KitchenDepartment? department]) async {
    final controller = TextEditingController(text: department?.name ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(department == null ? 'Add kitchen department' : 'Rename department'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Department name',
            hintText: 'e.g. BBQ, Chinese, Drinks',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) return;
    try {
      await _repository!.save(id: department?.id, name: name);
      _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(department == null ? 'Department added.' : 'Department renamed.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }
}
