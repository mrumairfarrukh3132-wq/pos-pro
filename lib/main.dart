import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';

import 'core/background/pos_pro_background_tasks.dart';

import 'app.dart';
import 'core/firebase/firebase_bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Cloud services are optional for the offline-first app. FirebaseBootstrap
  // already catches its own initialization errors.
  await FirebaseBootstrap.initialize();

  // Never block the first screen on Android's background scheduler. A
  // WorkManager/plugin initialization problem must not prevent POS PRO from
  // opening; scheduled sync can be retried on a later launch.
  runApp(const ProviderScope(child: PosProApp()));

  _registerBackgroundSync();
}

Future<void> _registerBackgroundSync() async {
  try {
    await Workmanager().initialize(posProBackgroundDispatcher);
    await Workmanager().registerPeriodicTask(
      'pos-pro-cloud-sync-periodic',
      posProCloudSyncTask,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(minutes: 5),
    );
  } catch (error, stackTrace) {
    debugPrint('POS PRO background sync registration failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}
