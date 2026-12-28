import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Silent device-scoped Firebase identity. POS staff continue using the
/// existing local PIN/password login; Firebase is not a staff login system.
class FirebaseBootstrap {
  FirebaseBootstrap._();

  static bool _ready = false;
  static Future<void>? _initializing;
  static bool get isReady => _ready;
  static String? get deviceUid =>
      _ready ? FirebaseAuth.instance.currentUser?.uid : null;

  static Future<void> initialize() {
    if (_ready) return Future<void>.value();
    return _initializing ??= _initialize().whenComplete(() {
      _initializing = null;
    });
  }

  static Future<void> _initialize() async {
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final auth = FirebaseAuth.instance;
      if (auth.currentUser == null) await auth.signInAnonymously();
      _ready = auth.currentUser != null;
    } catch (error, stackTrace) {
      _ready = false;
      debugPrint('POS PRO cloud services unavailable; continuing offline: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
