import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'core.dart';

const categoryOf = <String, String>{
  'event_reminder': 'events',
  'event_invitation': 'events',
  'event_updated': 'events',
  'event_cancelled': 'events',
  'responsibility_assigned': 'responsibilities',
  'confirmation_request': 'responsibilities',
  'confirmation_reminder': 'responsibilities',
  'handover_request': 'responsibilities',
  'handover_accepted': 'responsibilities',
  'handover_rejected': 'responsibilities',
  'rescue_alert': 'responsibilities',
  'replacement_needed': 'responsibilities',
  'responsibility_reassigned': 'responsibilities',
  'task_assigned': 'tasks',
  'task_due_soon': 'tasks',
  'task_overdue': 'tasks',
  'availability_proposal': 'availability',
  'availability_result': 'availability',
  'announcement': 'announcements',
  'ack_reminder': 'announcements',
  'event_completed': 'reports',
  'event_missed': 'reports',
  'group_invite': 'groups',
  'group_joined': 'groups',
};

/// Writes an in-app notification for every recipient. Each recipient's device
/// shows it as a system notification (see LocalNotifier).
///
/// With a [dedupeKey] the document id is deterministic; a second write is an
/// update, which the security rules reject, so each user gets it at most once.
/// Delivery is best-effort: a failure never fails the action that caused it.
Future<int> notify(
  Ctx c, {
  required Iterable<String?> userIds,
  required String type,
  required String title,
  required String body,
  required String route,
  String? groupId,
  String? dedupeKey,
  Iterable<String?> exclude = const [],
}) async {
  final ex = exclude.whereType<String>().toSet();
  final ids = userIds.whereType<String>().where((u) => u.isNotEmpty && !ex.contains(u)).toSet();
  var delivered = 0;
  await Future.wait(
    ids.map((uid) async {
      final col = c.col(Col.users).doc(uid).collection('notifications');
      final ref = dedupeKey != null ? col.doc(safeKey(dedupeKey)) : col.doc();
      try {
        if (dedupeKey != null && uid == c.uid) {
          // Own inbox is readable, so dedupe explicitly.
          if ((await ref.get()).exists) return;
        }
        await ref.set({
          'type': type,
          'category': categoryOf[type] ?? 'groups',
          'title': title,
          'body': body,
          'route': route,
          'groupId': groupId,
          'senderId': c.uid,
          'read': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
        delivered++;
      } on FirebaseException catch (e) {
        // permission-denied on a deterministic id == already delivered.
        if (e.code != 'permission-denied') debugPrint('notify($type → $uid) failed: ${e.code}');
      } catch (e) {
        debugPrint('notify($type → $uid) failed: $e');
      }
    }),
  );
  return delivered;
}

Future<void> logActivity(
  Ctx c, {
  required String groupId,
  required String actorName,
  required String type,
  required String message,
  String? occurrenceId,
  String? eventId,
  Json meta = const {},
}) async {
  try {
    await c.col(Col.activity).add({
      'groupId': groupId,
      'actorId': c.uid,
      'actorName': actorName,
      'type': type,
      'message': message,
      'occurrenceId': occurrenceId,
      'eventId': eventId,
      'meta': meta,
      'createdAt': FieldValue.serverTimestamp(),
    });
  } catch (e) {
    debugPrint('logActivity($type) failed: $e');
  }
}
