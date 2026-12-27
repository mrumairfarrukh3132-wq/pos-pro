import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/firebase/firebase_bootstrap.dart';
import '../settings/restaurant_profile_provider.dart';
import 'firebase_cloud_sync_service.dart';
import 'sync_repository.dart';

/// Foreground-only automatic sync. The app remains usable offline; failures
/// are logged and retried on the next interval or when the app resumes.
class CloudSyncRunner extends ConsumerStatefulWidget {
  const CloudSyncRunner({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<CloudSyncRunner> createState() => _CloudSyncRunnerState();
}

class _CloudSyncRunnerState extends ConsumerState<CloudSyncRunner>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _running = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_foreground) _syncOnce();
    });
    Future<void>.delayed(const Duration(seconds: 8), _syncOnce);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _syncOnce();
  }

  Future<void> _syncOnce() async {
    if (_running || !_foreground) return;
    _running = true;
    try {
      if (!FirebaseBootstrap.isReady) await FirebaseBootstrap.initialize();
      if (!FirebaseBootstrap.isReady) return;
      final profile = await ref.read(restaurantProfileProvider.future);
      final service = FirebaseCloudSyncService();
      final member = await service.membership(profile.businessId);
      final branches = member?['branchIds'];
      if (branches is! List || !branches.contains(profile.branchId)) return;
      final database = await ref.read(posDatabaseProvider.future);
      final repository = SyncRepository(database);
      final localId = await repository.localDeviceId(profile.branchId);
      await service.syncBranch(
        businessId: profile.businessId,
        branchId: profile.branchId,
        localDeviceId: localId,
        repository: repository,
      );
    } catch (error, stackTrace) {
      debugPrint('POS PRO cloud sync retry scheduled: $error');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
