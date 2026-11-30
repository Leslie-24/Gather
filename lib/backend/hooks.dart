import 'package:cloud_firestore/cloud_firestore.dart';

import 'core.dart';
import 'notify.dart';

/// Follow-up work that Cloud Functions triggers used to do. The repositories
/// call these right after their own writes. Failures are swallowed: the
/// primary write already succeeded and these only refresh derived data.
class Hooks {
  Hooks(this.c);
  final Ctx c;

  Future<void> _safe(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  /// Task created/updated/deleted: refresh the occurrence's task counters and
  /// tell a newly assigned member.
  Future<void> afterTaskWrite({required String groupId, required String occurrenceId, String? taskId, Json? before, Json? after}) => _safe(() async {
    final base = c.col(Col.tasks).where('groupId', isEqualTo: groupId).where('occurrenceId', isEqualTo: occurrenceId);
    final all = (await base.count().get()).count ?? 0;
    final done = (await base.where('completed', isEqualTo: true).count().get()).count ?? 0;
    await c.doc(Col.occurrences, occurrenceId).update({'taskCount': all, 'completedTaskCount': done});
    final assignee = after?['assigneeId'] as String?;
    if (after != null && assignee != null && assignee != before?['assigneeId'] && assignee != c.uid && after['completed'] != true) {
      await notify(
        c,
        userIds: [assignee],
        type: 'task_assigned',
        title: 'New task for you',
        body: '${after['title']}${after['eventTitle'] != null ? ' · ${after['eventTitle']}' : ''}',
        route: '/occurrence/$occurrenceId',
        groupId: groupId,
        dedupeKey: taskId == null ? null : 'task_assigned_${taskId}_$assignee',
      );
    }
  });

  /// RSVP changed: refresh going/maybe/declined counters.
  Future<void> afterRsvp({required String groupId, required String occurrenceId}) => _safe(() async {
    final base = c.col(Col.attendance).where('groupId', isEqualTo: groupId).where('occurrenceId', isEqualTo: occurrenceId);
    final g = (await base.where('rsvp', isEqualTo: 'going').count().get()).count ?? 0;
    final m = (await base.where('rsvp', isEqualTo: 'maybe').count().get()).count ?? 0;
    final d = (await base.where('rsvp', isEqualTo: 'declined').count().get()).count ?? 0;
    await c.doc(Col.occurrences, occurrenceId).update({'goingCount': g, 'maybeCount': m, 'declinedCount': d});
  });

  /// New announcement: record the audience size and notify it.
  Future<void> afterAnnouncementCreated(String id, Json a) => _safe(() async {
    final groupId = a['groupId'] as String;
    final targets = a['audience'] == 'selected' && (a['targetUserIds'] as List?)?.isNotEmpty == true
        ? (a['targetUserIds'] as List).whereType<String>().toList()
        : await groupMemberIds(c, groupId);
    await c.doc(Col.announcements, id).update({'targetCount': targets.where((t) => t != a['authorId']).length});
    final body = '${a['body']}';
    await notify(
      c,
      userIds: targets,
      exclude: [a['authorId'] as String?],
      type: 'announcement',
      title: '${a['groupName']}: ${a['title']}',
      body: a['requireAck'] == true
          ? '${body.length > 120 ? body.substring(0, 120) : body} — acknowledgment requested'
          : (body.length > 140 ? body.substring(0, 140) : body),
      route: '/announcement/$id',
      groupId: groupId,
      dedupeKey: 'announcement_$id',
    );
  });

  /// Seen/acknowledged receipt written: refresh the announcement counters.
  Future<void> afterReceipt({required String groupId, required String announcementId}) => _safe(() async {
    final base = c.col(Col.receipts).where('groupId', isEqualTo: groupId).where('announcementId', isEqualTo: announcementId);
    final seen = (await base.where('seen', isEqualTo: true).count().get()).count ?? 0;
    final ack = (await base.where('acknowledged', isEqualTo: true).count().get()).count ?? 0;
    await c.doc(Col.announcements, announcementId).update({'seenCount': seen, 'ackCount': ack});
  });

  /// Group renamed / retyped: refresh denormalised copies.
  Future<void> afterGroupUpdated(String groupId, {required String name, required String type, required bool nameChanged}) => _safe(() async {
    final ops = <void Function(WriteBatch)>[];
    final mem = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).get();
    for (final d in mem.docs) {
      ops.add((b) => b.update(d.reference, {'groupName': name, 'groupType': type}));
    }
    if (nameChanged) {
      final occ = await c.col(Col.occurrences).where('groupId', isEqualTo: groupId).where('status', isEqualTo: 'upcoming').get();
      for (final d in occ.docs) {
        ops.add((b) => b.update(d.reference, {'groupName': name}));
      }
      final resp = await c.col(Col.responsibilities).where('groupId', isEqualTo: groupId).where('active', isEqualTo: true).get();
      for (final d in resp.docs) {
        ops.add((b) => b.update(d.reference, {'groupName': name}));
      }
      final ev = await c.col(Col.events).where('groupId', isEqualTo: groupId).get();
      for (final d in ev.docs) {
        ops.add((b) => b.update(d.reference, {'groupName': name}));
      }
    }
    await commitInChunks(c.db, ops);
  });

  /// Own profile changed: refresh my membership copies in every group.
  Future<void> afterProfileUpdated({required String displayName, String? photoUrl, String? email}) => _safe(() async {
    final mem = await c.col(Col.memberships).where('userId', isEqualTo: c.uid).get();
    await commitInChunks(c.db, [
      for (final d in mem.docs) (b) => b.update(d.reference, {'displayName': displayName, 'photoUrl': photoUrl, 'email': email}),
    ]);
  });
}
