import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/branding/restaurant_logo.dart';
import '../../core/widgets/pos_navigation.dart';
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
  bool _saved = false;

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

  Future<void> _save(RestaurantProfile profile) async {
    if (!_formKey.currentState!.validate()) return;
    setState(() { _saving = true; _saved = false; });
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
        setState(() { _saving = false; _saved = true; });
        await Future<void>.delayed(const Duration(milliseconds: 550));
        if (mounted && context.canPop()) context.pop();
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
                        onPressed: _saving || _saved ? null : () => _save(profile),
                        style: FilledButton.styleFrom(backgroundColor: _saved ? Colors.green : null),
                        icon: _saved
                            ? const Icon(Icons.check_rounded)
                            : _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.save_rounded),
                        label: Text(_saved ? 'Saved' : _saving ? 'Saving...' : 'Save restaurant details'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const SizedBox(height: 24),                const ListTile(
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
