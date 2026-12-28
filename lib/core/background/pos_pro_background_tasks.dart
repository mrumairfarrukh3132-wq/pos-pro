import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/database/pos_database.dart';
import '../../features/settings/restaurant_profile_repository.dart';
import '../../features/sync/firebase_cloud_sync_service.dart';
import '../../features/sync/sync_repository.dart';

const posProCloudSyncTask = 'posProCloudSyncPeriodic';

@pragma('vm:entry-point')
void posProBackgroundDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    PosDatabase? database;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      final auth = FirebaseAuth.instance;
      if (auth.currentUser == null) {
        await auth.signInAnonymously();
      }
      database = await PosDatabase.open();
      final profile = await RestaurantProfileRepository(database).loadOrCreate();
      final service = FirebaseCloudSyncService();
      final member = await service.membership(profile.businessId);
      final branches = member?['branchIds'];
      if (branches is! List || !branches.contains(profile.branchId)) {
        return true;
      }
      final repository = SyncRepository(database);
      final localDeviceId = await repository.localDeviceId(profile.branchId);
      await service.syncBranch(
        businessId: profile.businessId,
        branchId: profile.branchId,
        localDeviceId: localDeviceId,
        repository: repository,
      );
      return true;
    } catch (error, stackTrace) {
      debugPrint('POS PRO scheduled cloud sync failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    } finally {
      await database?.close();
    }
  });
}
