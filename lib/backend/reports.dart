import 'package:cloud_firestore/cloud_firestore.dart';

import 'core.dart';
import 'events.dart';
import 'notify.dart';
import 'schedule_book.dart';

/* ------------------------- pure reliability aggregation ------------------------- */

class OccurrenceStat {
  const OccurrenceStat({
    required this.startAt,
    required this.status,
    required this.hadPrimary,
    this.confirmedAt,
    this.goingCount = 0,
    this.attendedCount = 0,
    this.lastMinuteReplacements = 0,
  });
  final int startAt;
  final String status;
  final bool hadPrimary;
  final int? confirmedAt;
  final int goingCount, attendedCount, lastMinuteReplacements;
}

const _week = 7 * 86400000;

double? _ratio(int a, int b) => b == 0 ? null : (a / b * 1000).round() / 10;

Json computeReliability(
  List<OccurrenceStat> occ, {
  required int outstanding,
  required int overdue,
  required int windowDays,
  required int now,
  int trendWeeks = 8,
}) {
  final past = occ.where((o) => o.startAt <= now).toList();
  int count(String s) => past.where((o) => o.status == s).length;
  final completed = count('completed'), cancelled = count('cancelled'), missed = count('missed'), upcoming = count('upcoming');
  final held = completed + missed;
  final withLead = past.where((o) => o.status != 'cancelled' && o.hadPrimary).toList();
  final confirmed = withLead.where((o) => o.confirmedAt != null).length;
  final done = past.where((o) => o.status == 'completed');
  final going = done.fold<int>(0, (s, o) => s + o.goingCount);
  final attended = done.fold<int>(0, (s, o) => s + o.attendedCount);

  final completionRate = _ratio(completed, held);
  final confirmationRate = _ratio(confirmed, withLead.length);
  // Walk-ins can push attendance above RSVPs; the rate is capped at 100%.
  final attendanceRate = going == 0 ? null : (_ratio(attended, going)! > 100 ? 100.0 : _ratio(attended, going));

  final parts = <(double?, double)>[(completionRate, 0.4), (confirmationRate, 0.35), (attendanceRate, 0.25)];
  final usable = parts.where((p) => p.$1 != null).toList();
  final weight = usable.fold<double>(0, (s, p) => s + p.$2);
  final score = weight == 0 ? null : (usable.fold<double>(0, (s, p) => s + p.$1! * p.$2) / weight * 10).round() / 10;

  final trend = <Json>[];
  final firstWeek = now - trendWeeks * _week;
  for (var i = 0; i < trendWeeks; i++) {
    final ws = firstWeek + i * _week;
    final inWeek = past.where((o) => o.startAt >= ws && o.startAt < ws + _week);
    trend.add({
      'weekStart': ws,
      'completed': inWeek.where((o) => o.status == 'completed').length,
      'missed': inWeek.where((o) => o.status == 'missed').length,
      'cancelled': inWeek.where((o) => o.status == 'cancelled').length,
    });
  }
  return {
    'windowDays': windowDays,
    'totalEvents': past.length,
    'completed': completed,
    'cancelled': cancelled,
    'missed': missed,
    'upcoming': upcoming,
    'completionRate': completionRate,
    'confirmationRate': confirmationRate,
    'attendanceRate': attendanceRate,
    'outstandingTasks': outstanding,
    'overdueTasks': overdue,
    'lastMinuteReplacements': past.fold<int>(0, (s, o) => s + o.lastMinuteReplacements),
    'reliabilityScore': score,
    'trend': trend,
  };
}

/* ------------------------------------------------------------------------- */

class ReportsService {
  ReportsService(this.c);
  final Ctx c;

  Future<Json> completeOccurrence(Json data) async {
    final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
    final summary = vStr(data['summary'], 'Summary', min: 3, max: 3000);
    final problems = vStr(data['problems'], 'Problems encountered', optional: true, max: 2000);
    final attendedIds = (data['attendedUserIds'] is List ? data['attendedUserIds'] as List : const []).whereType<String>().take(500).toList();
    final occRef = c.doc(Col.occurrences, occurrenceId);
    final pre = await occRef.get();
    if (!pre.exists) throw const BackendError('not-found', 'Event not found.');
    final o = pre.data()!;
    final groupId = o['groupId'] as String;
    final member = await requireMember(c, groupId);
    if (o['primaryId'] != c.uid && o['backupId'] != c.uid && !isAdminRole(member['role']) && o['createdBy'] != c.uid) {
      throw const BackendError('permission-denied', 'Only the responsible members, organiser or an administrator can file the report.');
    }
    if (o['status'] != 'upcoming' && o['status'] != 'missed') throw BackendError('failed-precondition', 'This event is already ${o['status']}.');
    if (tsMs(o['startAt']) > c.nowMs) throw const BackendError('failed-precondition', 'An event can only be completed after it starts.');

    final tasks = await c.col(Col.tasks).where('groupId', isEqualTo: groupId).where('occurrenceId', isEqualTo: occurrenceId).get();
    Json brief(QueryDocumentSnapshot<Json> t) => {'id': t.id, 'title': t.data()['title'], 'assigneeName': t.data()['assigneeName']};
    final doneTasks = tasks.docs.where((t) => t.data()['completed'] == true).map(brief).toList();
    final openTasks = tasks.docs.where((t) => t.data()['completed'] != true).map(brief).toList();
    final memberSnap = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).get();
    final members = {for (final d in memberSnap.docs) d.data()['userId'] as String: d.data()['displayName'] as String? ?? 'Member'};
    final attended = attendedIds.where(members.containsKey).toSet();
    final attendance = await c.col(Col.attendance).where('groupId', isEqualTo: groupId).where('occurrenceId', isEqualTo: occurrenceId).get();
    final memberName = member['displayName'] as String? ?? 'Member';

    await c.db.runTransaction((tx) async {
      final cur = (await tx.get(occRef)).data()!;
      if (cur['status'] != 'upcoming' && cur['status'] != 'missed') throw BackendError('failed-precondition', 'This event is already ${cur['status']}.');
      final resp = [
        for (final role in ['primary', 'backup']) await tx.get(respRef(c, occurrenceId, role)),
      ];
      final book = ScheduleBook(c, tx);
      await book.load([cur['primaryId'] as String?, cur['backupId'] as String?]);
      tx.set(c.doc(Col.reports, occurrenceId), {
        'occurrenceId': occurrenceId,
        'eventId': o['eventId'],
        'groupId': groupId,
        'groupName': o['groupName'],
        'title': o['title'],
        'startAt': o['startAt'],
        'summary': summary,
        'problems': problems,
        'completedTasks': doneTasks.take(200).toList(),
        'unfinishedTasks': openTasks.take(200).toList(),
        'attendedCount': attended.length,
        'goingCount': cur['goingCount'] ?? 0,
        'late': cur['status'] == 'missed',
        'submittedBy': c.uid,
        'submittedByName': memberName,
        'submittedAt': FieldValue.serverTimestamp(),
      });
      tx.update(occRef, {
        'status': 'completed',
        'completedAt': FieldValue.serverTimestamp(),
        'completedBy': c.uid,
        'attendedCount': attended.length,
        'reportSubmitted': true,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      for (final r in resp) {
        if (r.exists) tx.update(r.reference, {'active': false});
      }
      book.release(occurrenceId);
      book.write();
    });

    final ops = <void Function(WriteBatch)>[];
    final seen = <String>{};
    for (final a in attendance.docs) {
      final u = a.data()['userId'] as String;
      seen.add(u);
      ops.add((b) => b.update(a.reference, {'attended': attended.contains(u), 'updatedAt': FieldValue.serverTimestamp()}));
    }
    for (final u in attended.where((u) => !seen.contains(u))) {
      ops.add(
        (b) => b.set(c.doc(Col.attendance, '${occurrenceId}_$u'), {
          'occurrenceId': occurrenceId,
          'eventId': o['eventId'],
          'groupId': groupId,
          'groupName': o['groupName'],
          'title': o['title'],
          'location': o['location'] ?? '',
          'startAt': o['startAt'],
          'endAt': o['endAt'],
          'userId': u,
          'displayName': members[u],
          'rsvp': 'going',
          'attended': true,
          'walkIn': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      );
    }
    if (ops.isNotEmpty) await commitInChunks(c.db, ops);

    await logActivity(
      c,
      groupId: groupId,
      actorName: memberName,
      type: 'event_completed',
      message: '$memberName filed the report for ${o['title']}',
      occurrenceId: occurrenceId,
      eventId: o['eventId'] as String?,
    );
    await notify(
      c,
      userIds: members.keys,
      exclude: [c.uid],
      type: 'event_completed',
      title: 'Event completed',
      body: '${o['title']}: ${doneTasks.length}/${tasks.docs.length} tasks done, ${attended.length} attended. Share your feedback.',
      route: '/occurrence/$occurrenceId/report',
      groupId: groupId,
      dedupeKey: 'completed_$occurrenceId',
    );
    return {'ok': true, 'completedTasks': doneTasks.length, 'unfinishedTasks': openTasks.length, 'attended': attended.length};
  }

  Future<Json> loadReliability(String groupId, int windowDays) async {
    final now = c.nowMs;
    final since = now - (windowDays > 56 ? windowDays : 56) * 86400000;
    final q = await c
        .col(Col.occurrences)
        .where('groupId', isEqualTo: groupId)
        .where('startAt', isGreaterThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(since))
        .where('startAt', isLessThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(now))
        .get();
    final all = [
      for (final d in q.docs)
        OccurrenceStat(
          startAt: tsMs(d.data()['startAt']),
          status: (d.data()['status'] ?? 'upcoming') as String,
          hadPrimary: d.data()['primaryId'] != null || d.data()['reassignedFrom'] != null,
          confirmedAt: d.data()['confirmedAt'] == null ? null : tsMs(d.data()['confirmedAt']),
          goingCount: (d.data()['goingCount'] as num?)?.toInt() ?? 0,
          attendedCount: (d.data()['attendedCount'] as num?)?.toInt() ?? 0,
          lastMinuteReplacements: (d.data()['lastMinuteReplacements'] as num?)?.toInt() ?? 0,
        ),
    ];
    final open = c.col(Col.tasks).where('groupId', isEqualTo: groupId).where('completed', isEqualTo: false);
    final outstanding = (await open.count().get()).count ?? 0;
    final overdue = (await open.where('dueAt', isLessThan: Timestamp.fromMillisecondsSinceEpoch(now)).count().get()).count ?? 0;
    final windowStart = now - windowDays * 86400000;
    final result = computeReliability(
      all.where((o) => o.startAt >= windowStart).toList(),
      outstanding: outstanding,
      overdue: overdue,
      windowDays: windowDays,
      now: now,
    );
    // The trend always covers the last 8 weeks regardless of the window.
    result['trend'] = computeReliability(all, outstanding: 0, overdue: 0, windowDays: 56, now: now)['trend'];
    return result;
  }

  Future<Json> getGroupReliability(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    await requireMember(c, groupId);
    final days = [7, 30, 90, 365].contains(data['days']) ? data['days'] as int : 30;
    return loadReliability(groupId, days);
  }

  /// Daily: refresh the 30-day reliability badge shown on group cards.
  Future<void> refreshReliabilityScore(String groupId) async {
    final r = await loadReliability(groupId, 30);
    await c.doc(Col.groups, groupId).update({'reliabilityScore': r['reliabilityScore'], 'reliabilityUpdatedAt': FieldValue.serverTimestamp()});
  }
}
