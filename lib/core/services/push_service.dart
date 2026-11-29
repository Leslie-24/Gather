import 'dart:async';
import 'dart:io';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/authentication/data/auth_repository.dart';
import '../../features/notifications/data/notification_repository.dart';

/// Android notification channels (must match functions/src/notifications/notify.ts).
const _channels = [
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

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Notification payloads are displayed by the system; nothing else to do.
}

/// Registers the device for FCM, shows foreground notifications and routes taps
/// to the relevant screen via the `route` data field.
class PushService {
  PushService(this._ref);
  final Ref _ref;
  final _local = FlutterLocalNotificationsPlugin();
  GoRouter? _router;
  String? _token;
  String? _uid;
  final _subs = <StreamSubscription<dynamic>>[];
  bool _initialised = false;

  Future<void> init(GoRouter router) async {
    if (_initialised) return;
    _initialised = true;
    _router = router;
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    await _local.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) => _open(r.payload),
    );
    final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    for (final c in _channels) {
      await android?.createNotificationChannel(c);
    }
    _subs.add(FirebaseMessaging.onMessage.listen(_showForeground));
    _subs.add(FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data['route'] as String?)));
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) {
      Future.delayed(const Duration(milliseconds: 600), () => _open(initial.data['route'] as String?));
    }
    // Registration tokens (not FIDs) are what the Admin SDK multicast API targets.
    _subs.add(
      // ignore: deprecated_member_use
      FirebaseMessaging.instance.onTokenRefresh.listen((t) async {
        _token = t;
        if (_uid != null) await _ref.read(notificationRepositoryProvider).saveDeviceToken(_uid!, t, Platform.operatingSystem);
      }),
    );
    _ref.listen(currentUidProvider, (prev, next) => _onUser(prev, next), fireImmediately: true);
  }

  Future<void> _onUser(String? prev, String? next) async {
    if (prev != null && next == null && _token != null) {
      // Signed out: stop pushes to this device for the previous account.
      try {
        await _ref.read(notificationRepositoryProvider).removeDeviceToken(prev, _token!);
      } catch (_) {}
    }
    _uid = next;
    if (next == null) return;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      // ignore: deprecated_member_use
      _token = await FirebaseMessaging.instance.getToken();
      if (_token != null) await _ref.read(notificationRepositoryProvider).saveDeviceToken(next, _token!, Platform.operatingSystem);
      await FirebaseAnalytics.instance.setUserId(id: next);
    } catch (e) {
      debugPrint('FCM registration failed: $e');
    }
  }

  Future<void> _showForeground(RemoteMessage m) async {
    final n = m.notification;
    if (n == null) return;
    final channel = m.notification?.android?.channelId ?? 'gather_general';
    final c = _channels.firstWhere((x) => x.id == channel, orElse: () => _channels.last);
    await _local.show(
      id: m.hashCode & 0x7fffffff,
      title: n.title,
      body: n.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          c.id,
          c.name,
          channelDescription: c.description,
          importance: c.importance,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
        ),
      ),
      payload: m.data['route'] as String?,
    );
  }

  void _open(String? route) {
    if (route == null || route.isEmpty || !route.startsWith('/')) return;
    _router?.push(route);
  }

  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
  }
}

final pushServiceProvider = Provider<PushService>((ref) {
  final s = PushService(ref);
  ref.onDispose(s.dispose);
  return s;
});
