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
  final _username = TextEditingController(text: '');
  final _pin = TextEditingController();
  bool _loading = true, _busy = false;
  String? _error;

  @override
  void initState() { super.initState(); _prepare(); }
  @override
  void dispose() { _username.dispose(); _pin.dispose(); super.dispose(); }

  Future<void> _prepare() async {
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      await SecurityRepository(db).ensureDefaults(profile.branchId);
    } catch (e) {
      _error = e.toString();
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _login() async {
    if (_username.text.trim().isEmpty || _pin.text.isEmpty) {
      setState(() => _error = 'Username aur password enter karein.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final profile = await ref.read(restaurantProfileProvider.future);
      final db = await ref.read(posDatabaseProvider.future);
      final user = await SecurityRepository(db).authenticate(profile.branchId, _username.text.trim(), _pin.text);
      if (user == null) throw StateError('Username/password ghalat hai ya account inactive hai.');
      await PosSessionStore.signIn(user['id'] as String, roles: user['roles'] as String? ?? '');
      if (!mounted) return;
      final roles = (user['roles'] as String? ?? '').toLowerCase();
      if (roles.contains('kitchen')) {
        context.go('/kot');
      } else if (roles.contains('order taker') || roles.contains('waiter') || roles.contains('customer')) {
        context.go('/billing');
      } else {
        context.go('/dashboard');
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: _loading ? const CircularProgressIndicator() : Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.point_of_sale_rounded, size: 58),
          const SizedBox(height: 12),
          Text('POS PRO', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          const Text('Login with your username and password', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          TextField(controller: _username, textInputAction: TextInputAction.next, autocorrect: false, decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _pin, obscureText: true, maxLength: 64, decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()), onSubmitted: (_) => _busy ? null : _login()),
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          FilledButton.icon(onPressed: _busy ? null : _login, icon: _busy ? const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)) : const Icon(Icons.login_rounded), label: Text(_busy ? 'Checking...' : 'Login')),
        ]),
      ),
    ))),
  );
}
