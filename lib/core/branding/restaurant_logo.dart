import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final restaurantLogoPathProvider = FutureProvider<String?>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  final path = prefs.getString('pos_pro_restaurant_logo_path');
  if (path == null || path.isEmpty || !await File(path).exists()) return null;
  return path;
});

class RestaurantLogoSettingsCard extends ConsumerWidget {
  const RestaurantLogoSettingsCard({super.key});

  Future<void> _choose(WidgetRef ref, BuildContext context) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      final bytes = picked.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('Selected image could not be read.');
      }
      final directory = await getApplicationDocumentsDirectory();
      final branding = Directory(p.join(directory.path, 'branding'));
      await branding.create(recursive: true);
      final extension = p.extension(picked.name).toLowerCase();
      final safeExtension = const ['.png', '.jpg', '.jpeg', '.webp'].contains(extension) ? extension : '.png';
      final destination = File(p.join(branding.path, 'restaurant_logo$safeExtension'));
      await destination.writeAsBytes(bytes, flush: true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pos_pro_restaurant_logo_path', destination.path);
      ref.invalidate(restaurantLogoPathProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Restaurant logo updated.')));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Logo could not be changed: $error')));
      }
    }
  }

  Future<void> _remove(WidgetRef ref, BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString('pos_pro_restaurant_logo_path');
    if (path != null && await File(path).exists()) await File(path).delete();
    await prefs.remove('pos_pro_restaurant_logo_path');
    ref.invalidate(restaurantLogoPathProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logo = ref.watch(restaurantLogoPathProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Restaurant logo', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 5),
            Text('Choose a logo for the dashboard and navigation menu. Your POS PRO app icon stays as the official app icon.', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 14),
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: logo.when(
                      loading: () => const Center(child: CircularProgressIndicator()),
                      error: (_, __) => Image.asset('assets/branding/pos_pro_icon.png', fit: BoxFit.cover),
                      data: (path) => path == null
                          ? Image.asset('assets/branding/pos_pro_icon.png', fit: BoxFit.cover)
                          : Image.file(File(path), fit: BoxFit.cover, errorBuilder: (_, __, ___) => Image.asset('assets/branding/pos_pro_icon.png', fit: BoxFit.cover)),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Brand appearance', style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(logo.asData?.value == null ? 'Using the default POS PRO logo' : 'Your restaurant logo is active', style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(onPressed: () => _choose(ref, context), icon: const Icon(Icons.image_outlined), label: const Text('Change logo')),
                          if (logo.asData?.value != null)
                            TextButton.icon(onPressed: () => _remove(ref, context), icon: const Icon(Icons.restore_rounded), label: const Text('Reset')),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
