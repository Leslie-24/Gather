import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/firestore_x.dart';
import '../../../core/utils/scheduling.dart';
import '../../../core/utils/streams.dart';
import '../../authentication/data/auth_repository.dart';
import '../../groups/data/group_repository.dart';
import '../domain/event_models.dart';

class EventDraft {
  EventDraft({
    required this.groupId,
    required this.title,
    required this.start,
    required this.end,
    required this.timezone,
    this.description = '',
    this.location = '',
    this.recurrence = const RepeatRule(),
    this.primaryId,
    this.backupId,
    this.reminderMinutes = const [60, 1440],
  });

  String groupId;
  String title;
  String description;
  String location;
  DateTime start;
  DateTime end;
  String timezone;
  RepeatRule recurrence;
  String? primaryId;
  String? backupId;
  List<int> reminderMinutes;

  Map<String, dynamic> toJson() => {
    'groupId': groupId,
    'title': title.trim(),
    'description': description.trim(),
    'location': location.trim(),
    'startAt': start.millisecondsSinceEpoch,
    'endAt': end.millisecondsSinceEpoch,
    'timezone': timezone,
    'recurrence': recurrence.toJson(),
    'primaryId': primaryId,
    'backupId': backupId,
    'reminderMinutes': reminderMinutes,
  };
}

class EventRepository {
  EventRepository(this._db, this._fn);
  final FirebaseFirestore _db;
  final Callables _fn;

  CollectionReference<Json> get _occ => _db.collection('eventOccurrences');

  /// Occurrences in [from, to) across the given groups (one realtime query per group,
  /// so security rules can verify membership).
  Stream<List<Occurrence>> watchOccurrences(List<String> groupIds, DateTime from, DateTime to) {
    return combineLatestLists(
      groupIds
          .map(
            (g) => _occ
                .where('groupId', isEqualTo: g)
                .where('startAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
                .where('startAt', isLessThan: Timestamp.fromDate(to))
                .orderBy('startAt')
                .snapshots()
                .map((q) => q.docs.map(Occurrence.fromDoc).toList()),
          )
          .toList(),
    ).map((l) => l..sort((a, b) => a.start.compareTo(b.start)));
  }

  Stream<Occurrence?> watchOccurrence(String id) => _occ.doc(id).snapshots().map((d) => d.exists ? Occurrence.fromDoc(d) : null);

  Stream<EventSeries?> watchSeries(String eventId) => _db.collection('events').doc(eventId).snapshots().map((d) => d.exists ? EventSeries.fromDoc(d) : null);

  /// Paginated past events for a group (event history).
  Future<({List<Occurrence> items, DocumentSnapshot<Json>? cursor})> pastOccurrences(String groupId, {DocumentSnapshot<Json>? after, int pageSize = 20}) async {
    try {
      Query<Json> q = _occ
          .where('groupId', isEqualTo: groupId)
          .where('status', whereIn: ['completed', 'cancelled', 'missed'])
          .orderBy('startAt', descending: true)
          .limit(pageSize);
      if (after != null) q = q.startAfterDocument(after);
      final snap = await q.get();
      return (items: snap.docs.map(Occurrence.fromDoc).toList(), cursor: snap.docs.length < pageSize ? null : snap.docs.last);
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<({String eventId, String occurrenceId})> createEvent(EventDraft d) async {
    final r = await _fn.call('createEvent', d.toJson());
    return (eventId: r['eventId'] as String, occurrenceId: r['occurrenceId'] as String);
  }

  Future<void> updateOccurrence(String occurrenceId, Map<String, dynamic> changes) =>
      _fn.call('updateEvent', {'scope': 'occurrence', 'occurrenceId': occurrenceId, 'changes': changes});

  Future<void> updateSeries(String eventId, Map<String, dynamic> changes) =>
      _fn.call('updateEvent', {'scope': 'series', 'eventId': eventId, 'changes': changes});

  Future<void> cancelOccurrence(String occurrenceId, String reason) =>
      _fn.call('cancelEvent', {'scope': 'occurrence', 'occurrenceId': occurrenceId, 'reason': reason});

  Future<void> cancelSeries(String eventId, String reason) => _fn.call('cancelEvent', {'scope': 'series', 'eventId': eventId, 'reason': reason});

  Future<void> deleteEvent(String eventId) => _fn.call('deleteEvent', {'eventId': eventId});

  /* -------- attendance -------- */

  Stream<List<Attendance>> watchAttendance(String groupId, String occurrenceId) => _db
      .collection('eventAttendance')
      .where('groupId', isEqualTo: groupId)
      .where('occurrenceId', isEqualTo: occurrenceId)
      .snapshots()
      .map((q) => q.docs.map(Attendance.fromDoc).toList());

  Stream<List<Attendance>> watchMyAttendance(String uid, DateTime from) => _db
      .collection('eventAttendance')
      .where('userId', isEqualTo: uid)
      .where('endAt', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
      .snapshots()
      .map((q) => q.docs.map(Attendance.fromDoc).toList());

  Future<void> setRsvp({required Occurrence occ, required String uid, required String displayName, required Rsvp rsvp}) async {
    try {
      // The event details are copied onto the RSVP so "My Agenda" can list it
      // with one query across all groups.
      await _db.collection('eventAttendance').doc('${occ.id}_$uid').set({
        'occurrenceId': occ.id,
        'eventId': occ.eventId,
        'groupId': occ.groupId,
        'groupName': occ.groupName,
        'title': occ.title,
        'location': occ.location,
        'startAt': Timestamp.fromDate(occ.start),
        'endAt': Timestamp.fromDate(occ.end),
        'userId': uid,
        'displayName': displayName,
        'rsvp': rsvp.name,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      throw AppException.from(e);
    }
    await _fn.backend.hooks.afterRsvp(groupId: occ.groupId, occurrenceId: occ.id);
  }

  /* -------- completion & reports -------- */

  Future<void> completeOccurrence(String occurrenceId, {required String summary, required String problems, required List<String> attendedUserIds}) =>
      _fn.call('completeOccurrence', {'occurrenceId': occurrenceId, 'summary': summary, 'problems': problems, 'attendedUserIds': attendedUserIds});

  Stream<EventReport?> watchReport(String occurrenceId) =>
      _db.collection('eventReports').doc(occurrenceId).snapshots().map((d) => d.exists ? EventReport.fromDoc(d) : null);

  Stream<List<EventFeedback>> watchFeedback(String groupId, String occurrenceId) => _db
      .collection('eventFeedback')
      .where('groupId', isEqualTo: groupId)
      .where('occurrenceId', isEqualTo: occurrenceId)
      .snapshots()
      .map((q) => q.docs.map(EventFeedback.fromDoc).toList());

  Future<void> submitFeedback({required Occurrence occ, required String uid, required String displayName, required int rating, required String comment}) async {
    try {
      final ref = _db.collection('eventFeedback').doc('${occ.id}_$uid');
      final exists = (await ref.get()).exists;
      await ref.set({
        'occurrenceId': occ.id,
        'groupId': occ.groupId,
        'userId': uid,
        'displayName': displayName,
        'rating': rating,
        'comment': comment.trim(),
        if (!exists) 'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      throw AppException.from(e);
    }
  }
}

final eventRepositoryProvider = Provider<EventRepository>((ref) => EventRepository(ref.watch(firestoreProvider), ref.watch(callablesProvider)));

typedef RangeKey = ({DateTime from, DateTime to});

/// Occurrences across all my groups in a date range.
final occurrencesInRangeProvider = StreamProvider.family<List<Occurrence>, RangeKey>((ref, range) {
  final ids = ref.watch(myGroupIdsProvider);
  return ref.watch(eventRepositoryProvider).watchOccurrences(ids, range.from, range.to);
});

final groupOccurrencesProvider = StreamProvider.family<List<Occurrence>, ({String groupId, DateTime from, DateTime to})>(
  (ref, k) => ref.watch(eventRepositoryProvider).watchOccurrences([k.groupId], k.from, k.to),
);

final occurrenceProvider = StreamProvider.family<Occurrence?, String>((ref, id) => ref.watch(eventRepositoryProvider).watchOccurrence(id));

final seriesProvider = StreamProvider.family<EventSeries?, String>((ref, id) => ref.watch(eventRepositoryProvider).watchSeries(id));

final attendanceProvider = StreamProvider.family<List<Attendance>, ({String groupId, String occurrenceId})>(
  (ref, k) => ref.watch(eventRepositoryProvider).watchAttendance(k.groupId, k.occurrenceId),
);

final myAttendanceProvider = StreamProvider<List<Attendance>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  final now = DateTime.now();
  return ref.watch(eventRepositoryProvider).watchMyAttendance(uid, DateTime(now.year, now.month, now.day));
});

final reportProvider = StreamProvider.family<EventReport?, String>((ref, id) => ref.watch(eventRepositoryProvider).watchReport(id));

final feedbackProvider = StreamProvider.family<List<EventFeedback>, ({String groupId, String occurrenceId})>(
  (ref, k) => ref.watch(eventRepositoryProvider).watchFeedback(k.groupId, k.occurrenceId),
);
