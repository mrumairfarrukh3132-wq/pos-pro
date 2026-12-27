import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/database_provider.dart';
import '../../core/widgets/pos_navigation.dart';
import '../settings/restaurant_profile_provider.dart';
import 'security_repository.dart';
import 'session_store.dart';

class MyAccountScreen extends ConsumerStatefulWidget {
  const MyAccountScreen({super.key});

  @override
  ConsumerState<MyAccountScreen> createState() => _MyAccountScreenState();
}

class _MyAccountScreenState extends ConsumerState<MyAccountScreen> {
  final _currentPin = TextEditingController();
  final _newPin = TextEditingController();
  final _confirmPin = TextEditingController();
  bool _saving = false;
  bool _saved = false;

  @override
  void dispose() {
    _currentPin.dispose();
    _newPin.dispose();
    _confirmPin.dispose();
    super.dispose();
  }

  Future<void> _save(String branchId) async {
    if (_newPin.text != _confirmPin.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('New password aur confirmation match nahi karte.')),
      );
      return;
    }
    setState(() { _saving = true; _saved = false; });
    try {
      final db = await ref.read(posDatabaseProvider.future);
      final userId = await PosSessionStore.userId();
      if (userId == null) throw StateError('Please login again.');
      await SecurityRepository(db).changeActiveUserPassword(
        branchId, userId, _currentPin.text, _newPin.text,
      );
      if (!mounted) return;
      setState(() { _saving = false; _saved = true; });
      await Future<void>.delayed(const Duration(milliseconds: 550));
      if (mounted && context.canPop()) context.pop();
    } catch (error) {
      if (mounted) {
        setState(() { _saving = false; _saved = false; });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Password change nahi ho saka: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(restaurantProfileProvider);
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(
        leading: const PosMenuButton(),
        title: const Text('My account & password'),
      ),
      body: profile.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Account load nahi ho saka: $error')),
        data: (restaurant) => FutureBuilder<Map<String, Object?>?>(
          future: () async {
            final db = await ref.read(posDatabaseProvider.future);
            final userId = await PosSessionStore.userId();
            if (userId == null) return null;
            final rows = await db.raw.rawQuery("""
              SELECT u.id,u.display_name,GROUP_CONCAT(r.name, ', ') AS roles
              FROM users u LEFT JOIN user_roles ur ON ur.user_id=u.id
              LEFT JOIN roles r ON r.id=ur.role_id
              WHERE u.id=? AND u.branch_id=? AND u.is_active=1
              GROUP BY u.id LIMIT 1
            """, [userId, restaurant.branchId]);
            return rows.isEmpty ? null : rows.first;
          }(),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) return Center(child: Text('Account error: ${snapshot.error}'));
            final user = snapshot.data;
            if (user == null) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Staff login session nahi mila. Dobara login karein.',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.person_outline_rounded)),
                    title: Text(user['display_name'] as String? ?? 'Staff member'),
                    subtitle: Text((user['roles'] ?? 'Staff').toString()),
                    trailing: const Icon(Icons.verified_user_outlined),
                  ),
                ),
                const SizedBox(height: 20),
                Text('Change your own password', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                const Text('Sirf aapke currently logged-in account ka password change hoga. Aap kisi doosre staff ka password yahan se change nahi kar sakte.'),
                const SizedBox(height: 18),
                TextField(
                  controller: _currentPin,
                  obscureText: true,
                  keyboardType: TextInputType.visiblePassword,
                  maxLength: 64,
                  decoration: const InputDecoration(labelText: 'Current password', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _newPin,
                  obscureText: true,
                  keyboardType: TextInputType.visiblePassword,
                  maxLength: 64,
                  decoration: const InputDecoration(labelText: 'New password (8–64 characters)', prefixIcon: Icon(Icons.password_rounded), border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _confirmPin,
                  obscureText: true,
                  keyboardType: TextInputType.visiblePassword,
                  maxLength: 64,
                  decoration: const InputDecoration(labelText: 'Confirm new password', prefixIcon: Icon(Icons.verified_user_outlined), border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _saved ? Colors.green : null,
                    ),
                    onPressed: _saving || _saved ? null : () => _save(restaurant.branchId),
                    icon: _saved
                        ? const Icon(Icons.check_rounded)
                        : _saving
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.save_rounded),
                    label: Text(_saved ? 'Password changed' : _saving ? 'Saving...' : 'Save my password'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
