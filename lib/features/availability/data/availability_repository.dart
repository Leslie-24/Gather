import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/services/timezone_service.dart';
import '../../../core/utils/firestore_x.dart';
import '../../authentication/data/auth_repository.dart';
import '../domain/availability_models.dart';

class AvailabilityRepository {
  AvailabilityRepository(this._db, this._fn);
  final FirebaseFirestore _db;
  final Callables _fn;

  Stream<WeeklyAvailability> watchWeekly(String uid) =>
      _db.collection('memberAvailability').doc(uid).snapshots().map((d) => WeeklyAvailability.fromDoc(d, TimezoneService.cachedOrUtc));

  Future<void> saveWeekly(String uid, WeeklyAvailability w) async {
    try {
      await _db.collection('memberAvailability').doc(uid).set({...w.toMap(), 'updatedAt': FieldValue.serverTimestamp()});
    } catch (e) {
      throw AppException.from(e);
    }
    // Refresh open "find a time" polls in my groups with the new windows.
    try {
      final mine = await _db.collection('memberships').where('userId', isEqualTo: uid).get();
      await _fn.backend.availability.recomputeOpenProposalsFor(mine.docs.map((d) => d.data()['groupId'] as String).toList());
    } catch (_) {}
  }

  Stream<List<AvailabilityProposal>> watchProposals(String groupId) => _db
      .collection('availabilityProposals')
      .where('groupId', isEqualTo: groupId)
      .orderBy('createdAt', descending: true)
      .limit(30)
      .snapshots()
      .map((q) => q.docs.map(AvailabilityProposal.fromDoc).toList());

  Stream<AvailabilityProposal?> watchProposal(String id) =>
      _db.collection('availabilityProposals').doc(id).snapshots().map((d) => d.exists ? AvailabilityProposal.fromDoc(d) : null);

  Stream<Map<String, SlotAnswer>> watchMyAnswers(String proposalId, String uid) =>
      _db.collection('availabilityResponses').doc('${proposalId}_$uid').snapshots().map((d) {
        final a = mapOf(d.data()?['answers']);
        return a.map((k, v) => MapEntry(k, SlotAnswer.values.firstWhere((x) => x.name == v, orElse: () => SlotAnswer.maybe)));
      });

  Future<void> submitAnswers({required AvailabilityProposal p, required String uid, required String displayName, required Map<int, SlotAnswer> answers}) async {
    try {
      await _db.collection('availabilityResponses').doc('${p.id}_$uid').set({
        'proposalId': p.id,
        'groupId': p.groupId,
        'userId': uid,
        'displayName': displayName,
        'answers': {for (final e in answers.entries) '${e.key}': e.value.name},
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      throw AppException.from(e);
    }
    try {
      await _fn.backend.availability.recomputeProposal(p.id);
    } catch (_) {}
  }

  Future<String> createProposal({
    required String groupId,
    required String title,
    required String description,
    required int durationMinutes,
    required DateTime rangeStart,
    required DateTime rangeEnd,
    required List<DateTime> slotStarts,
    DateTime? deadline,
  }) async {
    final r = await _fn.call('createAvailabilityProposal', {
      'groupId': groupId,
      'title': title,
      'description': description,
      'durationMinutes': durationMinutes,
      'timezone': await TimezoneService.localTimezone(),
      'rangeStart': rangeStart.millisecondsSinceEpoch,
      'rangeEnd': rangeEnd.millisecondsSinceEpoch,
      'slots': slotStarts.map((s) => {'start': s.millisecondsSinceEpoch}).toList(),
      'deadline': deadline?.millisecondsSinceEpoch,
    });
    return r['proposalId'] as String;
  }

  Future<String> finalize(String proposalId, {int? slotIndex, DateTime? start, String location = '', String? primaryId}) async {
    final r = await _fn.call('finalizeAvailabilityProposal', {
      'proposalId': proposalId,
      'slotIndex': slotIndex,
      'start': start?.millisecondsSinceEpoch,
      'location': location,
      'primaryId': primaryId,
    });
    return r['occurrenceId'] as String;
  }

  Future<void> refresh(String proposalId) => _fn.call('refreshAvailability', {'proposalId': proposalId});

  Future<void> close(String proposalId) async {
    try {
      await _db.collection('availabilityProposals').doc(proposalId).update({'status': 'closed'});
    } catch (e) {
      throw AppException.from(e);
    }
  }
}

final availabilityRepositoryProvider = Provider<AvailabilityRepository>(
  (ref) => AvailabilityRepository(ref.watch(firestoreProvider), ref.watch(callablesProvider)),
);

final myWeeklyAvailabilityProvider = StreamProvider<WeeklyAvailability>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(WeeklyAvailability.empty('UTC'));
  return ref.watch(availabilityRepositoryProvider).watchWeekly(uid);
});

final groupProposalsProvider = StreamProvider.family<List<AvailabilityProposal>, String>(
  (ref, g) => ref.watch(availabilityRepositoryProvider).watchProposals(g),
);
final proposalProvider = StreamProvider.family<AvailabilityProposal?, String>((ref, id) => ref.watch(availabilityRepositoryProvider).watchProposal(id));
final myProposalAnswersProvider = StreamProvider.family<Map<String, SlotAnswer>, String>((ref, id) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const {});
  return ref.watch(availabilityRepositoryProvider).watchMyAnswers(id, uid);
});
