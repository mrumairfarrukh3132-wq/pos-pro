import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/branding/restaurant_logo.dart';
import '../../core/widgets/pos_navigation.dart';
import '../security/security_repository.dart';
import 'restaurant_profile_provider.dart';
import 'restaurant_profile_repository.dart';

class RestaurantSettingsScreen extends ConsumerStatefulWidget {
  const RestaurantSettingsScreen({super.key});

  @override
  ConsumerState<RestaurantSettingsScreen> createState() =>
      _RestaurantSettingsScreenState();
}

class _RestaurantSettingsScreenState
    extends ConsumerState<RestaurantSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _addressController = TextEditingController();
  final _phoneController = TextEditingController();
  final _currencyController = TextEditingController(text: 'PKR');
  String? _loadedBusinessId;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _currencyController.dispose();
    super.dispose();
  }

  void _loadFields(RestaurantProfile profile) {
    if (_loadedBusinessId == profile.businessId) return;
    _loadedBusinessId = profile.businessId;
    _nameController.text = profile.name;
    _addressController.text = profile.address;
    _phoneController.text = profile.phone;
    _currencyController.text = profile.currencyCode;
  }

  Future<void> _changeOwnerPin(RestaurantProfile profile) async {
    final current = TextEditingController();
    final next = TextEditingController();
    final confirm = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change owner PIN'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: current, obscureText: true, keyboardType: TextInputType.number, maxLength: 6,
                decoration: const InputDecoration(labelText: 'Current PIN', prefixIcon: Icon(Icons.lock_outline))),
              const SizedBox(height: 8),
              TextField(controller: next, obscureText: true, keyboardType: TextInputType.number, maxLength: 6,
                decoration: const InputDecoration(labelText: 'New PIN (4–6 digits)', prefixIcon: Icon(Icons.password_rounded))),
              const SizedBox(height: 8),
              TextField(controller: confirm, obscureText: true, keyboardType: TextInputType.number, maxLength: 6,
                decoration: const InputDecoration(labelText: 'Confirm new PIN', prefixIcon: Icon(Icons.verified_user_outlined))),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Update PIN')),
        ],
      ),
    );
    if (accepted == true && mounted) {
      try {
        if (next.text != confirm.text) throw ArgumentError('New PIN and confirmation do not match.');
        final database = await ref.read(posDatabaseProvider.future);
        await SecurityRepository(database).changeOwnerPin(profile.branchId, current.text, next.text);
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Owner PIN changed successfully.')));
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PIN could not be changed: $error')));
      }
    }
    current.dispose();
    next.dispose();
    confirm.dispose();
  }

  Future<void> _save(RestaurantProfile profile) async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final database = await ref.read(posDatabaseProvider.future);
      await RestaurantProfileRepository(database).save(RestaurantProfile(
        businessId: profile.businessId,
        branchId: profile.branchId,
        name: _nameController.text,
        address: _addressController.text,
        phone: _phoneController.text,
        currencyCode: _currencyController.text,
      ));
      ref.invalidate(restaurantProfileProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Restaurant profile saved successfully.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save settings: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(restaurantProfileProvider);
    return Scaffold(
      drawer: const PosNavigationDrawer(),
      bottomNavigationBar: const PosBottomNavigationBar(),
      appBar: AppBar(leading: const PosMenuButton(),title: const Text('Restaurant settings')),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Unable to open restaurant settings. $error'),
          ),
        ),
        data: (profile) {
          _loadFields(profile);
          return SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.storefront_rounded,
                          size: 34,
                          color: Theme.of(context).colorScheme.onPrimaryContainer),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Business identity',
                                style: Theme.of(context).textTheme.titleLarge),
                            const SizedBox(height: 4),
                            const Text('Set the details that appear across your POS.'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const RestaurantLogoSettingsCard(),
                const SizedBox(height: 18),
                Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Restaurant name',
                          hintText: 'e.g. My Restaurant',
                          prefixIcon: Icon(Icons.restaurant_rounded),
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                                ? 'Restaurant name is required'
                                : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _addressController,
                        textCapitalization: TextCapitalization.sentences,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Address',
                          prefixIcon: Icon(Icons.location_on_outlined),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Contact number',
                          prefixIcon: Icon(Icons.phone_outlined),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _currencyController,
                        textCapitalization: TextCapitalization.characters,
                        maxLength: 3,
                        decoration: const InputDecoration(
                          labelText: 'Currency code',
                          hintText: 'PKR',
                          prefixIcon: Icon(Icons.currency_exchange_rounded),
                          helperText: 'Use a 3-letter code, for example PKR.',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) {
                          if (value == null ||
                              !RegExp(r'^[A-Za-z]{3}$').hasMatch(value.trim())) {
                            return 'Enter a valid 3-letter currency code';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: _saving ? null : () => _save(profile),
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.save_rounded),
                        label: Text(_saving ? 'Saving...' : 'Save restaurant details'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Card(child: ListTile(
                  leading: const Icon(Icons.password_rounded),
                  title: const Text('Change owner PIN'),
                  subtitle: const Text('Update the owner security PIN using your current PIN.'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _changeOwnerPin(profile),
                )),
                const SizedBox(height: 24),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.phone_android_rounded),
                  title: Text('Offline storage'),
                  subtitle: Text(
                    'Restaurant profile is stored on this device in the local POS database.',
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
