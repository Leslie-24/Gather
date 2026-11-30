import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/firestore_x.dart';
import '../../../core/utils/streams.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../domain/announcement.dart';

class AnnouncementRepository {
  AnnouncementRepository(this._db, this._fn);
  final FirebaseFirestore _db;
  final Callables _fn;

  CollectionReference<Json> get _col => _db.collection('announcements');
  CollectionReference<Json> get _receipts => _db.collection('announcementReceipts');

  Stream<List<Announcement>> watchGroup(String groupId, {int limit = 30}) => _col
      .where('groupId', isEqualTo: groupId)
      .orderBy('createdAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((q) => q.docs.map(Announcement.fromDoc).toList()..sort((a, b) => a.pinned == b.pinned ? 0 : (a.pinned ? -1 : 1)));

  Stream<List<Announcement>> watchGroups(List<String> ids) =>
      combineLatestLists(ids.map((g) => watchGroup(g, limit: 10)).toList())
          .map((l) => l..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0))));

  Stream<Announcement?> watch(String id) => _col.doc(id).snapshots().map((d) => d.exists ? Announcement.fromDoc(d) : null);

  Stream<AnnouncementReceipt?> watchMyReceipt(String announcementId, String uid) =>
      _receipts.doc('${announcementId}_$uid').snapshots().map((d) => d.exists ? AnnouncementReceipt.fromDoc(d) : null);

  /// Admin view: requires the groupId filter so rules can verify admin rights.
  Stream<List<AnnouncementReceipt>> watchReceipts(String groupId, String announcementId) => _receipts
      .where('groupId', isEqualTo: groupId)
      .where('announcementId', isEqualTo: announcementId)
      .snapshots()
      .map((q) => q.docs.map(AnnouncementReceipt.fromDoc).toList());

  Future<String> create({
    required String groupId,
    required String groupName,
    required String uid,
    required String authorName,
    required String title,
    required String body,
    required bool requireAck,
    required bool pinned,
    List<String> targetUserIds = const [],
  }) async {
    final data = {
      'groupId': groupId,
      'groupName': groupName,
      'title': title.trim(),
      'body': body.trim(),
      'authorId': uid,
      'authorName': authorName,
      'requireAck': requireAck,
      'audience': targetUserIds.isEmpty ? 'all' : 'selected',
      'targetUserIds': targetUserIds,
      'pinned': pinned,
      'eventId': null,
      'seenCount': 0,
      'ackCount': 0,
      'targetCount': 0,
      'ackReminderSent': false,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    final DocumentReference<Json> ref;
    try {
      ref = await _col.add(data);
    } catch (e) {
      throw AppException.from(e);
    }
    await _fn.backend.hooks.afterAnnouncementCreated(ref.id, data);
    return ref.id;
  }

  Future<void> update(String id, {required String title, required String body, required bool requireAck, required bool pinned}) async {
    try {
      await _col.doc(id).update({
        'title': title.trim(),
        'body': body.trim(),
        'requireAck': requireAck,
        'pinned': pinned,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> delete(String id) async {
    try {
      await _col.doc(id).delete();
    } catch (e) {
      throw AppException.from(e);
    }
  }

  /// Records a view the first time the user opens the announcement.
  Future<void> markSeen(Announcement a, String uid, String displayName) async {
    final ref = _receipts.doc('${a.id}_$uid');
    try {
      final snap = await ref.get();
      if (snap.exists) return;
      await ref.set({
        'announcementId': a.id,
        'groupId': a.groupId,
        'userId': uid,
        'displayName': displayName,
        'seen': true,
        'seenAt': FieldValue.serverTimestamp(),
        'acknowledged': false,
        'acknowledgedAt': null,
      });
      await _fn.backend.hooks.afterReceipt(groupId: a.groupId, announcementId: a.id);
    } catch (_) {
      // Non-critical; a later open retries.
    }
  }

  Future<void> acknowledge(Announcement a, String uid, String displayName) async {
    final ref = _receipts.doc('${a.id}_$uid');
    try {
      final snap = await ref.get();
      if (!snap.exists) {
        await ref.set({
          'announcementId': a.id,
          'groupId': a.groupId,
          'userId': uid,
          'displayName': displayName,
          'seen': true,
          'seenAt': FieldValue.serverTimestamp(),
          'acknowledged': true,
          'acknowledgedAt': FieldValue.serverTimestamp(),
        });
      } else {
        await ref.update({'acknowledged': true, 'acknowledgedAt': FieldValue.serverTimestamp()});
      }
    } catch (e) {
      throw AppException.from(e);
    }
    await _fn.backend.hooks.afterReceipt(groupId: a.groupId, announcementId: a.id);
  }
}

final announcementRepositoryProvider = Provider<AnnouncementRepository>(
  (ref) => AnnouncementRepository(ref.watch(firestoreProvider), ref.watch(callablesProvider)),
);

final groupAnnouncementsProvider = StreamProvider.family<List<Announcement>, String>((ref, g) => ref.watch(announcementRepositoryProvider).watchGroup(g));

final myAnnouncementsProvider = StreamProvider<List<Announcement>>((ref) {
  final ids = ref.watch(myGroupIdsProvider);
  return ref.watch(announcementRepositoryProvider).watchGroups(ids);
});

final announcementProvider = StreamProvider.family<Announcement?, String>((ref, id) => ref.watch(announcementRepositoryProvider).watch(id));

final myReceiptProvider = StreamProvider.family<AnnouncementReceipt?, String>((ref, id) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(null);
  return ref.watch(announcementRepositoryProvider).watchMyReceipt(id, uid);
});

final receiptsProvider = StreamProvider.family<List<AnnouncementReceipt>, ({String groupId, String announcementId})>(
  (ref, k) => ref.watch(announcementRepositoryProvider).watchReceipts(k.groupId, k.announcementId),
);
