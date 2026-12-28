import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import 'core/background/pos_pro_background_tasks.dart';
import 'app.dart';
import 'core/firebase/firebase_bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Render the offline-first UI immediately. No network, Firebase, or
  // background plugin is allowed to delay or prevent the first frame.
  runApp(const ProviderScope(child: PosProApp()));

  WidgetsBinding.instance.addPostFrameCallback((_) {
    // Give slower Android devices time to render and accept interaction first.
    Future<void>.delayed(
      const Duration(seconds: 20),
      _initializeOptionalServices,
    );
  });
}

Future<void> _initializeOptionalServices() async {
  try {
    await FirebaseBootstrap.initialize().timeout(
      const Duration(seconds: 10),
    );
  } catch (error, stackTrace) {
    debugPrint('POS PRO Firebase startup skipped: $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    await Workmanager().initialize(posProBackgroundDispatcher).timeout(
      const Duration(seconds: 10),
    );
    await Workmanager().registerPeriodicTask(
      'pos-pro-cloud-sync-periodic',
      posProCloudSyncTask,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(minutes: 5),
    ).timeout(const Duration(seconds: 10));
  } catch (error, stackTrace) {
    debugPrint('POS PRO background sync registration failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}
