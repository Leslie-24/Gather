import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'core.dart';
import 'events.dart';
import 'notify.dart';
import 'reports.dart';
import 'responsibilities.dart';

/// Replaces the scheduled Cloud Functions. Runs on a member's device when the
/// app starts, resumes, and every 15 minutes while it is open (and from the
/// background worker). Every step is idempotent and safe to run concurrently
/// on several devices: state changes are claimed in transactions and
/// notifications use deterministic ids.
class Maintenance {
  Maintenance(this.c);
  final Ctx c;

  Future<void> runForGroups(List<String> groupIds) async {
    for (final g in groupIds) {
      await _step('rescue', () => ResponsibilitiesService(c).runRescueMonitor(g));
      await _step('missed', () => ResponsibilitiesService(c).runMissedEventMonitor(g));
      await _step('tasks', () => taskDeadlines(g));
      await _step('ack', () => ackReminders(g));
      await _step('extend', () => EventsService(c).extendRecurringSeries(g));
      await _step('reliability', () => _reliabilityIfStale(g));
    }
    await _step('lock', reconcileMyLock);
  }

  Future<void> _step(String name, Future<Object?> Function() f) async {
    try {
      await f();
    } catch (e) {
      debugPrint('maintenance.$name failed: $e');
    }
  }

  /// Due-soon (2h) and overdue task alerts, each sent once.
  Future<int> taskDeadlines(String groupId) async {
    final now = c.nowMs;
    final q = await c
        .col(Col.tasks)
        .where('groupId', isEqualTo: groupId)
        .where('completed', isEqualTo: false)
        .where('dueAt', isLessThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(now + 2 * 3600000))
        .where('dueAt', isGreaterThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(now - 3 * 86400000))
        .limit(100)
        .get();
    var sent = 0;
    for (final d in q.docs) {
      final t = d.data();
      final assignee = t['assigneeId'] as String?;
      if (assignee == null) continue;
      final due = tsMs(t['dueAt']);
      final overdue = due <= now;
      if (overdue ? t['overdueNotified'] == true : t['dueSoonNotified'] == true) continue;
      final claimed = await c.db.runTransaction((tx) async {
        final s = await tx.get(d.reference);
        final x = s.data();
        if (x == null || x['completed'] == true) return false;
        if (overdue ? x['overdueNotified'] == true : x['dueSoonNotified'] == true) return false;
        tx.update(d.reference, overdue ? {'overdueNotified': true, 'dueSoonNotified': true} : {'dueSoonNotified': true});
        return true;
      });
      if (!claimed) continue;
      sent += await notify(
        c,
        userIds: [assignee],
        type: overdue ? 'task_overdue' : 'task_due_soon',
        title: overdue ? 'Task overdue' : 'Task due soon',
        body: overdue ? '"${t['title']}" is past its deadline.' : '"${t['title']}" is due within 2 hours.',
        route: '/occurrence/${t['occurrenceId']}',
        groupId: groupId,
        dedupeKey: '${overdue ? 'task_overdue' : 'task_due'}_${d.id}_$due',
      );
    }
    return sent;
  }

  /// Remind targets who have not acknowledged after 24h (once per announcement).
  Future<int> ackReminders(String groupId) async {
    final q = await c
        .col(Col.announcements)
        .where('groupId', isEqualTo: groupId)
        .where('requireAck', isEqualTo: true)
        .where('ackReminderSent', isEqualTo: false)
        .where('createdAt', isLessThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(c.nowMs - 24 * 3600000))
        .limit(20)
        .get();
    var n = 0;
    for (final d in q.docs) {
      final claimed = await c.db.runTransaction((tx) async {
        final s = await tx.get(d.reference);
        if (s.data()?['ackReminderSent'] != false) return false;
        tx.update(d.reference, {'ackReminderSent': true});
        return true;
      });
      if (!claimed) continue;
      final a = d.data();
      final targets = a['audience'] == 'selected' && (a['targetUserIds'] as List?)?.isNotEmpty == true
          ? (a['targetUserIds'] as List).whereType<String>().toList()
          : await groupMemberIds(c, groupId);
      final acked = await c
          .col(Col.receipts)
          .where('groupId', isEqualTo: groupId)
          .where('announcementId', isEqualTo: d.id)
          .where('acknowledged', isEqualTo: true)
          .get();
      final done = acked.docs.map((r) => r.data()['userId'] as String).toSet();
      await notify(
        c,
        userIds: targets.where((t) => !done.contains(t)),
        exclude: [a['authorId'] as String?],
        type: 'ack_reminder',
        title: 'Acknowledgment needed',
        body: 'Please acknowledge "${a['title']}" from ${a['groupName']}.',
        route: '/announcement/${d.id}',
        groupId: groupId,
        dedupeKey: 'ackrem_${d.id}',
      );
      n++;
    }
    return n;
  }

  Future<void> _reliabilityIfStale(String groupId) async {
    final g = await c.doc(Col.groups, groupId).get();
    final at = g.data()?['reliabilityUpdatedAt'];
    if (at != null && c.nowMs - tsMs(at) < 24 * 3600000) return;
    await ReportsService(c).refreshReliabilityScore(groupId);
  }

  /// Self-healing for my scheduling lock: adds active responsibilities that are
  /// missing and drops entries whose responsibility no longer exists. An entry
  /// is only dropped if it was already present before the query ran, so an
  /// assignment committed concurrently is never lost.
  Future<void> reconcileMyLock() async {
    final ref = c.doc(Col.locks, c.uid);
    final before = jsonOf((await ref.get()).data()?['items']);
    final q = await c
        .col(Col.responsibilities)
        .where('userId', isEqualTo: c.uid)
        .where('active', isEqualTo: true)
        .where('endAt', isGreaterThan: Timestamp.fromDate(c.now))
        .get();
    final active = <String, Json>{
      for (final d in q.docs)
        d.id: {
          's': tsMs(d.data()['startAt']),
          'e': tsMs(d.data()['endAt']),
          'occ': d.data()['occurrenceId'],
          'role': d.data()['role'],
          'title': d.data()['title'] ?? '',
          'groupName': d.data()['groupName'] ?? '',
          'groupId': d.data()['groupId'] ?? '',
        },
    };
    await c.db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final items = jsonOf(snap.data()?['items']);
      var changed = false;
      for (final e in active.entries) {
        final cur = jsonOf(items[e.key]);
        if (cur['s'] != e.value['s'] || cur['e'] != e.value['e']) {
          items[e.key] = e.value;
          changed = true;
        }
      }
      final stale = items.keys.where((k) => !active.containsKey(k) && before.containsKey(k) && (jsonOf(items[k])['e'] as num? ?? 0) > c.nowMs).toList();
      for (final k in stale) {
        items.remove(k);
        changed = true;
      }
      if (changed) tx.set(ref, {'items': items, 'updatedAt': FieldValue.serverTimestamp()});
    });
  }
}
