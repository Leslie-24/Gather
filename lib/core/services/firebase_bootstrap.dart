import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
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
    if (kIsWeb) {
      // Browsers have no google-services.json: the web app config comes from
      // --dart-define-from-file=firebase_web.json (git-ignored; see README).
      final options = webFirebaseOptions();
      if (options == null) return const FirebaseBootstrap(configured: false, error: 'Missing firebase_web.json (web config)');
      await Firebase.initializeApp(options: options);
    } else {
      await Firebase.initializeApp();
    }
  } catch (e) {
    return FirebaseBootstrap(configured: false, error: e.toString());
  }

  // Development only: `--dart-define=USE_EMULATORS=true` talks to the local
  // Firebase Emulator Suite (10.0.2.2 = the host machine from an Android emulator).
  const useEmulators = bool.fromEnvironment('USE_EMULATORS');

  // Offline persistence for realtime screens. Must be set BEFORE pointing at the
  // emulator: assigning settings afterwards would reset the host to production.
  FirebaseFirestore.instance.settings = const Settings(persistenceEnabled: !useEmulators, cacheSizeBytes: 50 * 1024 * 1024);

  if (useEmulators) {
    const host = String.fromEnvironment('EMULATOR_HOST', defaultValue: kIsWeb ? 'localhost' : '10.0.2.2');
    await FirebaseAuth.instance.useAuthEmulator(host, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
  }

  if (kIsWeb) {
    await TimezoneService.localTimezone();
    return const FirebaseBootstrap(configured: true); // Crashlytics is mobile-only
  }

  // Crashlytics: capture Flutter and async errors in release builds.
  await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(!kDebugMode);
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return true;
  };

  await TimezoneService.localTimezone();
  return const FirebaseBootstrap(configured: true);
}

/// Web app config (Firebase console → Project settings → Your apps → Web app).
/// These values identify the project; they are not secrets, but they are kept
/// out of git to match the Android setup.
FirebaseOptions? webFirebaseOptions() {
  const apiKey = String.fromEnvironment('FIREBASE_WEB_API_KEY');
  const appId = String.fromEnvironment('FIREBASE_WEB_APP_ID');
  const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  const senderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  if (apiKey.isEmpty || appId.isEmpty || projectId.isEmpty) return null;
  return const FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    projectId: projectId,
    messagingSenderId: senderId,
    authDomain: '$projectId.firebaseapp.com',
    storageBucket: '$projectId.firebasestorage.app',
  );
}
