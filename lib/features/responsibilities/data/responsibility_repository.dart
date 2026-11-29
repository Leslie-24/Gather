import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/firebase_providers.dart';
import '../../authentication/data/auth_repository.dart';
import '../../events/domain/event_models.dart';
import '../../groups/domain/group_models.dart';
import '../domain/handover.dart';

class ResponsibilityRepository {
  ResponsibilityRepository(this._db, this._fn);
  final FirebaseFirestore _db;
  final Callables _fn;

  Stream<List<Responsibility>> watchMine(String uid, DateTime from) => _db
      .collection('responsibilities')
      .where('userId', isEqualTo: uid)
      .where('active', isEqualTo: true)
      .where('endAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
      .orderBy('endAt')
      .snapshots()
      .map((q) => q.docs.map(Responsibility.fromDoc).toList());

  Stream<List<Handover>> watchIncoming(String uid) => _db
      .collection('responsibilityHandovers')
      .where('toUserId', isEqualTo: uid)
      .where('status', isEqualTo: 'pending')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((q) => q.docs.map(Handover.fromDoc).toList());

  Stream<List<Handover>> watchOutgoing(String uid) => _db
      .collection('responsibilityHandovers')
      .where('fromUserId', isEqualTo: uid)
      .where('status', isEqualTo: 'pending')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((q) => q.docs.map(Handover.fromDoc).toList());

  Stream<Handover?> watchHandover(String id) => _db.collection('responsibilityHandovers').doc(id).snapshots().map((d) => d.exists ? Handover.fromDoc(d) : null);

  Stream<List<Handover>> watchForOccurrence(String groupId, String occurrenceId) => _db
      .collection('responsibilityHandovers')
      .where('groupId', isEqualTo: groupId)
      .where('occurrenceId', isEqualTo: occurrenceId)
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((q) => q.docs.map(Handover.fromDoc).toList());

  /// Responsibility history for an occurrence (assignments, confirmations, handovers, rescues).
  Stream<List<ActivityLog>> watchHistory(String groupId, String occurrenceId) => _db
      .collection('activityLogs')
      .where('groupId', isEqualTo: groupId)
      .where('occurrenceId', isEqualTo: occurrenceId)
      .orderBy('createdAt', descending: true)
      .limit(50)
      .snapshots()
      .map((q) => q.docs.map(ActivityLog.fromDoc).toList());

  Future<void> assign(String occurrenceId, String role, String? userId) =>
      _fn.call('assignResponsibility', {'occurrenceId': occurrenceId, 'role': role, 'userId': userId});
  Future<void> confirm(String occurrenceId) => _fn.call('confirmResponsibility', {'occurrenceId': occurrenceId});
  Future<void> decline(String occurrenceId, String reason) => _fn.call('declineResponsibility', {'occurrenceId': occurrenceId, 'reason': reason});
  Future<void> claim(String occurrenceId) => _fn.call('claimResponsibility', {'occurrenceId': occurrenceId});
  Future<String> requestHandover({required String occurrenceId, required String role, required String toUserId, required String reason}) async {
    final r = await _fn.call('requestHandover', {'occurrenceId': occurrenceId, 'role': role, 'toUserId': toUserId, 'reason': reason});
    return r['handoverId'] as String;
  }

  Future<bool> respondHandover(String handoverId, {required bool accept, String note = ''}) async {
    final r = await _fn.call('respondHandover', {'handoverId': handoverId, 'accept': accept, 'note': note});
    return r['accepted'] == true;
  }

  Future<void> cancelHandover(String handoverId) => _fn.call('cancelHandover', {'handoverId': handoverId});
}

final responsibilityRepositoryProvider = Provider<ResponsibilityRepository>(
  (ref) => ResponsibilityRepository(ref.watch(firestoreProvider), ref.watch(callablesProvider)),
);

final myResponsibilitiesProvider = StreamProvider<List<Responsibility>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  final now = DateTime.now();
  return ref.watch(responsibilityRepositoryProvider).watchMine(uid, DateTime(now.year, now.month, now.day));
});

final incomingHandoversProvider = StreamProvider<List<Handover>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(responsibilityRepositoryProvider).watchIncoming(uid);
});

final outgoingHandoversProvider = StreamProvider<List<Handover>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(responsibilityRepositoryProvider).watchOutgoing(uid);
});

final handoverProvider = StreamProvider.family<Handover?, String>((ref, id) => ref.watch(responsibilityRepositoryProvider).watchHandover(id));

final occurrenceHandoversProvider = StreamProvider.family<List<Handover>, ({String groupId, String occurrenceId})>(
  (ref, k) => ref.watch(responsibilityRepositoryProvider).watchForOccurrence(k.groupId, k.occurrenceId),
);

final responsibilityHistoryProvider = StreamProvider.family<List<ActivityLog>, ({String groupId, String occurrenceId})>(
  (ref, k) => ref.watch(responsibilityRepositoryProvider).watchHistory(k.groupId, k.occurrenceId),
);
