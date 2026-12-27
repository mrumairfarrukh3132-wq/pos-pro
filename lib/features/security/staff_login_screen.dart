import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import 'session_store.dart';

class StaffLoginScreen extends ConsumerStatefulWidget {
  const StaffLoginScreen({super.key});
  @override
  ConsumerState<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends ConsumerState<StaffLoginScreen> {
  List<Map<String, Object?>> _users = [];
  String? _selectedUserId;
  final _pin = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _hasDemoAccounts = false;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      await SecurityRepository(db).ensureDefaults(profile.branchId);
      final users = await db.raw.rawQuery(
        'SELECT id, display_name FROM users WHERE branch_id = ? AND is_active = 1 ORDER BY display_name COLLATE NOCASE',
        [profile.branchId],
      );
      final demoRows = await db.raw.query(
        'app_settings',
        where: 'branch_id = ? AND setting_key = ?',
        whereArgs: [profile.branchId, 'demo_data_seeded_v1'],
        limit: 1,
      );
      if (!mounted) return;
      setState(() {
        _users = users;
        _hasDemoAccounts = demoRows.isNotEmpty && demoRows.first['setting_value'] == 'seeded_demo_records';
        _selectedUserId = users.isEmpty ? null : users.first['id'] as String;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _loading = false; _error = error.toString(); });
    }
  }

  Future<void> _login() async {
    if (_selectedUserId == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final db = await ref.read(posDatabaseProvider.future);
      final user = await SecurityRepository(db).authenticate(
        _selectedUserId!, _pin.text,
      );
      if (user == null) throw StateError('PIN ghalat hai ya account inactive hai.');
      await PosSessionStore.signIn(user['id'] as String, roles: user['roles'] as String? ?? '');
      if (!mounted) return;
      final roles = (user['roles'] as String? ?? '').toLowerCase();
      if (roles.contains('kitchen')) {
        context.go('/kot');
      } else if (roles.contains('order taker') || roles.contains('waiter')) {
        context.go('/order-entry');
      } else {
        context.go('/dashboard');
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: _loading
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.point_of_sale_rounded, size: 58),
                    const SizedBox(height: 12),
                    Text('POS PRO', textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
                    const SizedBox(height: 6),
                    const Text('Staff login • Select your own account',
                      textAlign: TextAlign.center),
                    const SizedBox(height: 26),
                    if (_users.isEmpty) ...[
                      const Text('Abhi staff account nahi bana. Pehle owner account setup karein.',
                        textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => context.go('/shifts'),
                        icon: const Icon(Icons.store_mall_directory_outlined),
                        label: const Text('First-time Owner setup'),
                      ),
                    ] else ...[
                      if (_hasDemoAccounts)
                        const Card(child: Padding(padding: EdgeInsets.all(12), child: Text('DEMO test PINs: Owner 0000 • Waiter Ali 1111 • Waiter Sara 1112 • Waiter Bilal 1113 • Kitchen 2222 • Cashier 3333. Real use se pehle in PINs ko change karein.'))),
                      DropdownButtonFormField<String>(
                        value: _selectedUserId,
                        decoration: const InputDecoration(labelText: 'Staff account', border: OutlineInputBorder()),
                        items: _users.map((user) => DropdownMenuItem(
                          value: user['id'] as String,
                          child: Text(user['display_name'] as String),
                        )).toList(),
                        onChanged: _busy ? null : (value) => setState(() => _selectedUserId = value),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _pin,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(labelText: 'Your PIN', border: OutlineInputBorder()),
                        onSubmitted: (_) => _busy ? null : _login(),
                      ),
                      const SizedBox(height: 12),
                      if (_error != null)
                        Padding(padding: const EdgeInsets.only(bottom: 10),
                          child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                      FilledButton.icon(
                        onPressed: _busy || _selectedUserId == null ? null : _login,
                        icon: _busy
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.login_rounded),
                        label: Text(_busy ? 'Checking...' : 'Login'),
                      ),
                    ],
                    if (_error != null && _users.isEmpty)
                      Text(_error!, textAlign: TextAlign.center),
                  ],
                ),
              ),
        ),
      ),
    ),
  );
}
