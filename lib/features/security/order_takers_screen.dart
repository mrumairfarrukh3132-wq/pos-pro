import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/widgets/pos_navigation.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';

class OrderTakersScreen extends ConsumerStatefulWidget {
  const OrderTakersScreen({super.key});

  @override
  ConsumerState<OrderTakersScreen> createState() => _OrderTakersScreenState();
}

class _OrderTakersScreenState extends ConsumerState<OrderTakersScreen> {
  List<Map<String, Object?>> _items = [];
  bool _loading = true;
  bool _busy = false;
  String? _branchId;
  SecurityRepository? _repository;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final repository = SecurityRepository(db);
      final items = await repository.orderTakers(profile.branchId);
      if (!mounted) return;
      setState(() {
        _branchId = profile.branchId;
        _repository = repository;
        _items = items;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit({Map<String, Object?>? item}) async {
    final controller = TextEditingController(
      text: item?['display_name'] as String? ?? '',
    );
    final password = TextEditingController();
    final username = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(item == null ? 'Create waiter login' : 'Edit waiter'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Ali — Waiter'),
            ),
            if (item == null) ...[
              const SizedBox(height: 10),
              TextField(
                controller: username,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Login username'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                keyboardType: TextInputType.visiblePassword,
                maxLength: 64,
                decoration: const InputDecoration(labelText: 'Initial password (8–64 characters)'),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (accepted == true && _repository != null && _branchId != null) {
      setState(() => _busy = true);
      try {
        if (item == null) {
          final roles = await _repository!.roles();
          final orderTakerRoles = roles.where((role) => role['name'] == 'Order Taker').toList();
          if (orderTakerRoles.isEmpty) throw StateError('Order Taker role setup nahi mila.');
          await _repository!.addUser(
            _branchId!, controller.text, username.text, password.text,
            orderTakerRoles.first['id'] as String,
          );
        } else {
          await _repository!.saveOrderTaker(
            id: item['id'] as String,
            branchId: _branchId!,
            name: controller.text,
          );
        }
        await _load();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Save nahi ho saka: $error')),
          );
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    controller.dispose();
    username.dispose();
    password.dispose();
  }

  Future<void> _toggle(Map<String, Object?> item) async {
    if (_repository == null || _branchId == null) return;
    setState(() => _busy = true);
    try {
      await _repository!.setOrderTakerActive(
        _branchId!,
        item['id'] as String,
        (item['is_active'] as int? ?? 1) != 1,
      );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Update nahi ho saka: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        drawer: const PosNavigationDrawer(),
        bottomNavigationBar: const PosBottomNavigationBar(),
        appBar: AppBar(
          leading: const PosMenuButton(),
          title: const Text('Waiter accounts'),
          actions: [
            IconButton(
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _busy ? null : () => _edit(),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: const Text('Add waiter'),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _items.isEmpty
                ? const Center(child: Text('No order taker logins yet. Add the first one with a password.'))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = _items[index];
                      final active = (item['is_active'] as int? ?? 1) == 1 && (item['user_active'] as int? ?? 1) == 1;
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            child: Icon(active ? Icons.person_rounded : Icons.person_off_rounded),
                          ),
                          title: Text(item['display_name'] as String),
                          subtitle: Text('@${item['username'] ?? ''} • ${active ? 'Active' : 'Inactive'}'),
                          trailing: PopupMenuButton<String>(
                            enabled: !_busy,
                            onSelected: (value) {
                              if (value == 'edit') _edit(item: item);
                              if (value == 'toggle') _toggle(item);
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'edit',
                                child: Text('Edit name'),
                              ),
                              PopupMenuItem(
                                value: 'toggle',
                                child: Text(active ? 'Deactivate' : 'Activate'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
      );
}
