import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/firestore_x.dart';
import '../../authentication/data/auth_repository.dart';
import '../domain/app_notification.dart';

class NotificationRepository {
  NotificationRepository(this._db);
  final FirebaseFirestore _db;

  CollectionReference<Json> _col(String uid) => _db.collection('users').doc(uid).collection('notifications');

  Stream<List<AppNotification>> watch(String uid, {int limit = 30}) =>
      _col(uid).orderBy('createdAt', descending: true).limit(limit).snapshots().map((q) => q.docs.map(AppNotification.fromDoc).toList());

  Stream<int> watchUnreadCount(String uid) => _col(uid).where('read', isEqualTo: false).limit(99).snapshots().map((q) => q.size);

  Future<void> markRead(String uid, String id) async {
    try {
      await _col(uid).doc(id).update({'read': true, 'readAt': FieldValue.serverTimestamp()});
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> markAllRead(String uid) async {
    try {
      final unread = await _col(uid).where('read', isEqualTo: false).limit(400).get();
      final batch = _db.batch();
      for (final d in unread.docs) {
        batch.update(d.reference, {'read': true, 'readAt': FieldValue.serverTimestamp()});
      }
      await batch.commit();
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> delete(String uid, String id) async {
    try {
      await _col(uid).doc(id).delete();
    } catch (e) {
      throw AppException.from(e);
    }
  }

  /// Device token registry used by the backend to send FCM pushes.
  /// FCM tokens contain no '/', so the token itself is a stable document id.
  Future<void> saveDeviceToken(String uid, String token, String platform) async {
    await _db.collection('users').doc(uid).collection('devices').doc(token).set({
      'token': token,
      'platform': platform,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> removeDeviceToken(String uid, String token) async {
    await _db.collection('users').doc(uid).collection('devices').doc(token).delete();
  }
}

final notificationRepositoryProvider = Provider<NotificationRepository>((ref) => NotificationRepository(ref.watch(firestoreProvider)));

/// Pagination: the screen raises the limit as the user scrolls.
class NotificationLimit extends Notifier<int> {
  @override
  int build() => 30;
  void more() => state = state + 30;
}

final notificationLimitProvider = NotifierProvider<NotificationLimit, int>(NotificationLimit.new);

final notificationsProvider = StreamProvider<List<AppNotification>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(notificationRepositoryProvider).watch(uid, limit: ref.watch(notificationLimitProvider));
});

final unreadCountProvider = StreamProvider<int>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(0);
  return ref.watch(notificationRepositoryProvider).watchUnreadCount(uid);
});
