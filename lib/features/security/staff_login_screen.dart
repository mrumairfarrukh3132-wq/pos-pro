import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/database_provider.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import 'session_store.dart';
import '../../core/widgets/pos_motion.dart';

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
      if (!mounted) return;
      setState(() {
        _users = users;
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
      final security = SecurityRepository(db);
      final user = await security.authenticate(_selectedUserId!, _pin.text);
      if (user == null) {
        final profile = await ref.read(restaurantProfileProvider.future);
        await security.recordActivity(
          branchId: profile.branchId, actorId: _selectedUserId,
          action: 'login_failed', entityType: 'user', entityId: _selectedUserId!,
          reason: 'Invalid password or inactive account',
        );
        throw StateError('Password ghalat hai ya account inactive hai.');
      }
      final profile = await ref.read(restaurantProfileProvider.future);
      await security.recordActivity(
        branchId: profile.branchId, actorId: user['id'] as String,
        action: 'login_success', entityType: 'user', entityId: user['id'] as String,
        reason: 'Staff login successful',
      );
      await PosSessionStore.signIn(user['id'] as String, roles: user['roles'] as String? ?? '');
      if (!mounted) return;
      final roles = (user['roles'] as String? ?? '').toLowerCase();
      if (roles.contains('kitchen')) {
        context.go('/kot');
      } else if (roles.contains('order taker') || roles.contains('waiter')) {
        context.go('/order-entry');
      } else if (roles.contains('cashier')) {
        context.go('/shifts');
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
                    const Text('Secure staff login • Select your account',
                      textAlign: TextAlign.center),
                    const SizedBox(height: 26),
                    if (_users.isEmpty) ...[
                      const Text('Abhi staff account nahi bana. Pehle owner account setup karein.',
                        textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => context.go('/shifts'),
                        icon: const Icon(Icons.store_mall_directory_outlined),
                        label: const Text('Owner account setup'),
                      ),
                    ] else ...[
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
                        keyboardType: TextInputType.visiblePassword,
                        maxLength: 64,
                        decoration: const InputDecoration(labelText: 'Your password', border: OutlineInputBorder()),
                        onSubmitted: (_) => _busy ? null : _login(),
                      ),
                      const SizedBox(height: 12),
                      if (_error != null)
                        Padding(padding: const EdgeInsets.only(bottom: 10),
                          child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                      ButtonToProgress(
                        busy: _busy,
                        label: 'Login securely',
                        onPressed: _selectedUserId == null ? null : _login,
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
