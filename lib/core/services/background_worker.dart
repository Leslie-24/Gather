import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../../backend/core.dart';
import '../../backend/maintenance.dart';
import '../../backend/time.dart';
import 'notification_service.dart';

const backgroundTaskName = 'gather-background-sync';

/// Android WorkManager entry point (free alternative to server push).
/// Roughly every 15 minutes — when the OS allows it and there is a network —
/// it shows new inbox notifications and runs the maintenance pass, even when
/// the app is closed.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      ensureTimezones();
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return true;
      final db = FirebaseFirestore.instance;
      final plugin = FlutterLocalNotificationsPlugin();
      await initLocalNotifications(plugin);
      await deliverInbox(db, user.uid, plugin);
      final mem = await db.collection(Col.memberships).where('userId', isEqualTo: user.uid).get();
      final groups = mem.docs.map((d) => d.data()['groupId'] as String).toList();
      if (groups.isNotEmpty) {
        await Maintenance(Ctx(db: db, uid: user.uid, email: user.email, emailVerified: user.emailVerified)).runForGroups(groups);
      }
      // Anything the maintenance pass produced for me.
      await deliverInbox(db, user.uid, plugin);
      return true;
    } catch (e) {
      debugPrint('background sync failed: $e');
      return true; // never let WorkManager back off into silence
    }
  });
}

Future<void> registerBackgroundSync() async {
  try {
    await Workmanager().initialize(backgroundDispatcher);
    await Workmanager().registerPeriodicTask(
      backgroundTaskName,
      backgroundTaskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } catch (e) {
    debugPrint('background sync not registered: $e');
  }
}
