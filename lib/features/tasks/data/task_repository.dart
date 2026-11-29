import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/firestore_x.dart';
import '../../authentication/data/auth_repository.dart';
import '../../events/domain/event_models.dart';
import '../domain/event_task.dart';

class TaskRepository {
  TaskRepository(this._db);
  final FirebaseFirestore _db;

  CollectionReference<Json> get _col => _db.collection('eventTasks');

  Stream<List<EventTask>> watchForOccurrence(String groupId, String occurrenceId) => _col
      .where('groupId', isEqualTo: groupId)
      .where('occurrenceId', isEqualTo: occurrenceId)
      .orderBy('createdAt')
      .snapshots()
      .map((q) => q.docs.map(EventTask.fromDoc).toList());

  Stream<List<EventTask>> watchMine(String uid) => _col
      .where('assigneeId', isEqualTo: uid)
      .where('completed', isEqualTo: false)
      .orderBy('dueAt')
      .limit(100)
      .snapshots()
      .map((q) => q.docs.map(EventTask.fromDoc).toList());

  Future<void> create({
    required Occurrence occ,
    required String uid,
    required String title,
    String? notes,
    String? assigneeId,
    String? assigneeName,
    DateTime? dueAt,
    String priority = 'normal',
  }) async {
    try {
      await _col.add({
        'occurrenceId': occ.id,
        'eventId': occ.eventId,
        'groupId': occ.groupId,
        'eventTitle': occ.title,
        'eventStartAt': Timestamp.fromDate(occ.start),
        'title': title.trim(),
        'notes': (notes ?? '').trim().isEmpty ? null : notes!.trim(),
        'assigneeId': assigneeId,
        'assigneeName': assigneeName,
        'dueAt': dueAt == null ? null : Timestamp.fromDate(dueAt),
        'priority': priority,
        'completed': false,
        'createdBy': uid,
        'updatedBy': uid,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> update(
    EventTask t, {
    required String uid,
    required String title,
    String? notes,
    String? assigneeId,
    String? assigneeName,
    DateTime? dueAt,
    required String priority,
  }) async {
    try {
      await _col.doc(t.id).update({
        'title': title.trim(),
        'notes': (notes ?? '').trim().isEmpty ? null : notes!.trim(),
        'assigneeId': assigneeId,
        'assigneeName': assigneeName,
        'dueAt': dueAt == null ? null : Timestamp.fromDate(dueAt),
        'priority': priority,
        'updatedBy': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> setCompleted(EventTask t, {required bool completed, required String uid, required String name}) async {
    try {
      await _col.doc(t.id).update({
        'completed': completed,
        'completedAt': completed ? FieldValue.serverTimestamp() : null,
        'completedBy': completed ? uid : null,
        'completedByName': completed ? name : null,
        'updatedBy': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<void> delete(String taskId) async {
    try {
      await _col.doc(taskId).delete();
    } catch (e) {
      throw AppException.from(e);
    }
  }
}

final taskRepositoryProvider = Provider<TaskRepository>((ref) => TaskRepository(ref.watch(firestoreProvider)));

final occurrenceTasksProvider = StreamProvider.family<List<EventTask>, ({String groupId, String occurrenceId})>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchForOccurrence(k.groupId, k.occurrenceId),
);

final myTasksProvider = StreamProvider<List<EventTask>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(taskRepositoryProvider).watchMine(uid);
});
