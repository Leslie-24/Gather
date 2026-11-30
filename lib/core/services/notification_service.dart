import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../backend/core.dart';
import '../../backend/maintenance.dart';
import '../../backend/time.dart';
import '../../features/agenda/data/agenda_providers.dart';
import '../../features/agenda/domain/agenda.dart';
import '../../features/authentication/data/auth_repository.dart';
import '../../features/groups/data/group_repository.dart';
import 'firebase_providers.dart';

/// Android notification channels.
const gatherChannels = [
  AndroidNotificationChannel(
    'gather_responsibilities',
    'Responsibilities',
    description: 'Assignments, confirmations, handovers and rescue alerts',
    importance: Importance.high,
  ),
  AndroidNotificationChannel('gather_events', 'Events', description: 'Reminders, invitations and changes', importance: Importance.high),
  AndroidNotificationChannel(
    'gather_announcements',
    'Announcements',
    description: 'Group announcements and acknowledgment requests',
    importance: Importance.defaultImportance,
  ),
  AndroidNotificationChannel('gather_general', 'General', description: 'Tasks, availability and reports', importance: Importance.defaultImportance),
];

String channelFor(String category) => switch (category) {
  'responsibilities' => 'gather_responsibilities',
  'events' => 'gather_events',
  'announcements' => 'gather_announcements',
  _ => 'gather_general',
};

/// Reminder notification ids live in [reminderIdBase, 2^31) so they can be
/// told apart from inbox notifications when rescheduling.
const reminderIdBase = 1000000000;

NotificationDetails detailsFor(String channelId) {
  final c = gatherChannels.firstWhere((x) => x.id == channelId, orElse: () => gatherChannels.last);
  return NotificationDetails(
    android: AndroidNotificationDetails(
      c.id,
      c.name,
      channelDescription: c.description,
      importance: c.importance,
      priority: c.importance == Importance.high ? Priority.high : Priority.defaultPriority,
      icon: '@drawable/ic_stat_gather',
    ),
  );
}

Future<void> initLocalNotifications(FlutterLocalNotificationsPlugin plugin, {void Function(String? payload)? onTap}) async {
  await plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_stat_gather')),
    onDidReceiveNotificationResponse: onTap == null ? null : (r) => onTap(r.payload),
  );
  final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  for (final c in gatherChannels) {
    await android?.createNotificationChannel(c);
  }
}

/// Shows inbox notifications created since the last delivery as system
/// notifications. Shared by the foreground service and the background worker.
/// The first run for an account only records a starting point, so old
/// notifications are never replayed.
Future<int> deliverInbox(FirebaseFirestore db, String uid, FlutterLocalNotificationsPlugin plugin, {List<QueryDocumentSnapshot<Json>>? docs}) async {
  final prefs = await SharedPreferences.getInstance();
  final key = 'gather_last_delivered_$uid';
  await prefs.reload();
  final last = prefs.getInt(key);
  if (last == null) {
    await prefs.setInt(key, DateTime.now().millisecondsSinceEpoch);
    return 0;
  }
  final user = await db.collection('users').doc(uid).get();
  final p = jsonOf(user.data()?['notificationPrefs']);
  if (p['push'] == false) return 0;
  final list = docs ?? (await db.collection('users').doc(uid).collection('notifications').orderBy('createdAt', descending: true).limit(20).get()).docs;
  var newest = last, shown = 0;
  for (final d in list.reversed) {
    final x = d.data();
    final created = x['createdAt'];
    if (created is! Timestamp) continue; // pending server timestamp
    final ms = created.millisecondsSinceEpoch;
    if (ms <= last) continue;
    if (ms > newest) newest = ms;
    if (x['read'] == true) continue;
    final category = (x['category'] ?? 'groups') as String;
    if (p[category] == false) continue;
    await plugin.show(
      id: d.id.hashCode.abs() % reminderIdBase,
      title: x['title'] as String?,
      body: x['body'] as String?,
      notificationDetails: detailsFor(channelFor(category)),
      payload: x['route'] as String?,
    );
    shown++;
  }
  if (newest != last) await prefs.setInt(key, newest);
  return shown;
}

/// Foreground side: routes notification taps, shows new inbox items while the
/// app runs, schedules on-device event reminders, and runs the maintenance
/// pass (rescue / deadlines / missed events / recurring series) on start,
/// on resume and every 15 minutes.
class NotificationService {
  NotificationService(this._ref);
  final Ref _ref;
  final _plugin = FlutterLocalNotificationsPlugin();
  GoRouter? _router;
  bool _initialised = false;
  String? _uid;
  StreamSubscription<QuerySnapshot<Json>>? _inbox;
  Timer? _timer;
  Timer? _reminderDebounce;
  AppLifecycleListener? _lifecycle;
  DateTime _lastMaintenance = DateTime.fromMillisecondsSinceEpoch(0);
  bool _maintaining = false;
  final _occCache = <String, List<int>>{};

  Future<void> init(GoRouter router) async {
    if (_initialised) return;
    _initialised = true;
    _router = router;
    ensureTimezones();
    // Browsers (web preview): in-app inbox and maintenance only, no system notifications.
    if (!kIsWeb) {
      await initLocalNotifications(_plugin, onTap: _open);
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        Future.delayed(const Duration(milliseconds: 600), () => _open(launch!.notificationResponse?.payload));
      }
    }
    _lifecycle = AppLifecycleListener(onResume: () => _maintain());
    _timer = Timer.periodic(const Duration(minutes: 15), (_) => _maintain(force: true));
    _ref.listen(currentUidProvider, (prev, next) => _onUser(next), fireImmediately: true);
    _ref.listen(myGroupIdsProvider, (prev, next) {
      if (next.isNotEmpty && (prev == null || prev.isEmpty)) _maintain();
    });
    _ref.listen(agendaProvider, (prev, next) {
      _reminderDebounce?.cancel();
      _reminderDebounce = Timer(const Duration(seconds: 3), () => _scheduleReminders(next.asData?.value ?? const []));
    });
  }

  Future<void> _onUser(String? uid) async {
    await _inbox?.cancel();
    _inbox = null;
    _uid = uid;
    if (uid == null) {
      await _cancelReminders(const {});
      return;
    }
    try {
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
      await FirebaseAnalytics.instance.setUserId(id: uid);
    } catch (_) {}
    final db = _ref.read(firestoreProvider);
    _inbox = db.collection('users').doc(uid).collection('notifications').orderBy('createdAt', descending: true).limit(20).snapshots().listen((q) async {
      if (kIsWeb) return;
      try {
        await deliverInbox(db, uid, _plugin, docs: q.docs);
      } catch (e) {
        debugPrint('deliverInbox failed: $e');
      }
    });
    _maintain();
  }

  Future<void> _maintain({bool force = false}) async {
    final uid = _uid;
    final groups = _ref.read(myGroupIdsProvider);
    if (uid == null || groups.isEmpty || _maintaining) return;
    if (!force && DateTime.now().difference(_lastMaintenance) < const Duration(minutes: 5)) return;
    _maintaining = true;
    _lastMaintenance = DateTime.now();
    try {
      final backend = _ref.read(gatherBackendProvider);
      await Maintenance(backend.ctx).runForGroups(groups);
    } catch (e) {
      debugPrint('maintenance failed: $e');
    } finally {
      _maintaining = false;
    }
  }

  /// Reminders for my upcoming responsibilities and "going" RSVPs, using each
  /// event's reminder settings. Rescheduled whenever the agenda changes.
  Future<void> _scheduleReminders(List<AgendaItem> items) async {
    if (kIsWeb) return;
    try {
      final user = _ref.read(currentUserProvider).asData?.value;
      if (user != null && (!user.prefs.push || !user.prefs.events)) {
        await _cancelReminders(const {});
        return;
      }
      final now = DateTime.now();
      final horizon = now.add(const Duration(days: 14));
      final db = _ref.read(firestoreProvider);
      final wanted = <int, ({tz.TZDateTime at, String title, String body, String route})>{};
      for (final it in items) {
        final relevant = it.kind == AgendaKind.responsible || it.kind == AgendaKind.backup || (it.kind == AgendaKind.attending && it.status == 'going');
        if (!relevant || it.start.isBefore(now) || it.start.isAfter(horizon) || it.occurrenceId.isEmpty) continue;
        var minutes = _occCache[it.occurrenceId];
        if (minutes == null) {
          final o = await db.collection('eventOccurrences').doc(it.occurrenceId).get();
          minutes = (o.data()?['reminderMinutes'] is List ? o.data()!['reminderMinutes'] as List : const [60]).whereType<num>().map((n) => n.toInt()).toList();
          _occCache[it.occurrenceId] = minutes;
        }
        for (final m in minutes) {
          final at = it.start.subtract(Duration(minutes: m));
          if (!at.isAfter(now)) continue;
          final label = m >= 1440 ? '${(m / 1440).round()} day(s)' : (m >= 60 ? '${(m / 60).round()} hour(s)' : '$m minutes');
          final id = reminderIdBase + ('${it.occurrenceId}_$m'.hashCode.abs() % reminderIdBase);
          wanted[id] = (
            at: tz.TZDateTime.from(at, tz.UTC),
            title: 'Starting in $label',
            body: '${it.title} · ${it.location.isNotEmpty ? it.location : it.groupName}',
            route: '/occurrence/${it.occurrenceId}',
          );
        }
      }
      await _cancelReminders(wanted.keys.toSet());
      for (final e in wanted.entries) {
        await _plugin.zonedSchedule(
          id: e.key,
          scheduledDate: e.value.at,
          notificationDetails: detailsFor('gather_events'),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          title: e.value.title,
          body: e.value.body,
          payload: e.value.route,
        );
      }
    } catch (e) {
      debugPrint('scheduling reminders failed: $e');
    }
  }

  Future<void> _cancelReminders(Set<int> keep) async {
    if (kIsWeb) return;
    final pending = await _plugin.pendingNotificationRequests();
    for (final p in pending) {
      if (p.id >= reminderIdBase && !keep.contains(p.id)) await _plugin.cancel(id: p.id);
    }
  }

  void _open(String? route) {
    if (route == null || route.isEmpty || !route.startsWith('/')) return;
    _router?.push(route);
  }

  void dispose() {
    _inbox?.cancel();
    _timer?.cancel();
    _reminderDebounce?.cancel();
    _lifecycle?.dispose();
  }
}

final notificationServiceProvider = Provider<NotificationService>((ref) {
  final s = NotificationService(ref);
  ref.onDispose(s.dispose);
  return s;
});
