import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'timezone_service.dart';

class FirebaseBootstrap {
  const FirebaseBootstrap({required this.configured, this.error});
  final bool configured;
  final String? error;
}

/// Overridden in main() with the real initialisation result.
final firebaseBootstrapProvider = Provider<FirebaseBootstrap>((ref) => const FirebaseBootstrap(configured: true));

/// Initialises Firebase from the platform config (android/app/google-services.json),
/// matching the Classync setup. Returns a non-configured result instead of crashing
/// when the config file is missing.
Future<FirebaseBootstrap> initFirebase() async {
  try {
    await Firebase.initializeApp();
  } catch (e) {
    return FirebaseBootstrap(configured: false, error: e.toString());
  }

  // Offline persistence for realtime screens.
  FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: true, cacheSizeBytes: 50 * 1024 * 1024);

  // Crashlytics: capture Flutter and async errors in release builds.
  await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(!kDebugMode);
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return true;
  };

  // App Check: Play Integrity for release, debug provider for development.
  try {
    await FirebaseAppCheck.instance.activate(providerAndroid: kDebugMode ? const AndroidDebugProvider() : const AndroidPlayIntegrityProvider());
  } catch (e) {
    debugPrint('App Check not activated: $e');
  }

  await TimezoneService.localTimezone();
  return const FirebaseBootstrap(configured: true);
}
