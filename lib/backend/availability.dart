import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import 'core.dart';
import 'events.dart';
import 'notify.dart';
import 'time.dart';

/* ------------------------------ pure algorithm ------------------------------ */

class MemberInput {
  MemberInput({required this.userId, required this.name, this.answers = const {}, this.weekly, this.busy = const []});
  final String userId;
  final String name;

  /// slot index (as string) -> yes | maybe | no
  final Map<String, String> answers;

  /// {timezone, windows: {"1".."7": [{start: "HH:mm", end: "HH:mm"}]}}
  final Json? weekly;
  final List<Interval> busy;
}

int _minutes(String hhmm) {
  final p = hhmm.split(':');
  return int.parse(p[0]) * 60 + (p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
}

/// true = inside a declared window, false = outside all windows, null = nothing declared.
bool? withinWeekly(Json? weekly, Interval iv) {
  if (weekly == null) return null;
  final windows = jsonOf(weekly['windows']);
  if (windows.values.every((w) => w is! List || w.isEmpty)) return null;
  final loc = zoneOf(weekly['timezone'] as String?);
  final s = tz.TZDateTime.from(iv.start, loc);
  final e = tz.TZDateTime.from(iv.end, loc);
  final sameDay = s.year == e.year && s.month == e.month && s.day == e.day;
  if (!sameDay && !(e.hour == 0 && e.minute == 0 && e.difference(s).inMinutes <= 24 * 60)) return false;
  final day = (windows['${s.weekday}'] is List ? windows['${s.weekday}'] as List : const []).map(jsonOf);
  final sm = s.hour * 60 + s.minute;
  final em = sameDay ? e.hour * 60 + e.minute : 24 * 60;
  return day.any((w) => _minutes(w['start'] as String) <= sm && em <= _minutes(w['end'] as String));
}

String memberState(MemberInput m, Interval iv, int? slotIndex) {
  if (m.busy.any((b) => overlaps(b, iv))) return 'conflict';
  final a = slotIndex == null ? null : m.answers['$slotIndex'];
  if (a != null) return a;
  final w = withinWeekly(m.weekly, iv);
  if (w == true) return 'likely';
  if (w == false) return 'unlikely';
  return 'unknown';
}

List<Json> evaluateSlots(List<Interval> slots, List<MemberInput> members) {
  final out = <Json>[];
  for (var i = 0; i < slots.length; i++) {
    final slot = slots[i];
    var available = 0, maybe = 0, unavailable = 0, conflicts = 0, likely = 0, noResponse = 0;
    final states = <String, String>{};
    for (final m in members) {
      final st = memberState(m, slot, i);
      states[m.userId] = st;
      switch (st) {
        case 'yes':
          available++;
        case 'maybe':
          maybe++;
        case 'no':
          unavailable++;
        case 'conflict':
          conflicts++;
          unavailable++;
        case 'likely':
          likely++;
          noResponse++;
        default:
          noResponse++;
      }
    }
    out.add({
      'index': i,
      'start': slot.start.millisecondsSinceEpoch,
      'end': slot.end.millisecondsSinceEpoch,
      'available': available,
      'maybe': maybe,
      'unavailable': unavailable,
      'conflicts': conflicts,
      'likely': likely,
      'noResponse': noResponse,
      'score': ((available + 0.5 * maybe + 0.3 * likely) * 100).round() / 100,
      'members': states,
    });
  }
  return out;
}

List<Json> rankSlots(List<Json> results) => [...results]
  ..sort((a, b) {
    final s = (b['score'] as num).compareTo(a['score'] as num);
    if (s != 0) return s;
    final c = (a['conflicts'] as int).compareTo(b['conflicts'] as int);
    if (c != 0) return c;
    return (a['start'] as int).compareTo(b['start'] as int);
  });

/// Sweeps the range in [stepMinutes] steps and returns the best non-overlapping
/// windows of the requested duration where most members are free.
List<Json> suggestTimes(
  DateTime rangeStart,
  DateTime rangeEnd,
  int durationMinutes,
  String timezone,
  List<MemberInput> members, {
  int stepMinutes = 30,
  int dayStartHour = 8,
  int dayEndHour = 21,
  int max = 5,
}) {
  final loc = zoneOf(timezone);
  final dur = Duration(minutes: durationMinutes);
  var t = tz.TZDateTime.from(rangeStart, loc);
  final rem = t.minute % stepMinutes;
  if (rem != 0 || t.second != 0 || t.millisecond != 0) {
    t = tz.TZDateTime(loc, t.year, t.month, t.day, t.hour, t.minute - rem + stepMinutes);
  }
  final candidates = <Json>[];
  var guard = 0;
  while (!t.add(dur).isAfter(rangeEnd) && guard++ < 5000) {
    final endLocal = t.add(dur);
    final sameDay = endLocal.year == t.year && endLocal.month == t.month && endLocal.day == t.day;
    final startMin = t.hour * 60 + t.minute;
    final endMin = sameDay ? endLocal.hour * 60 + endLocal.minute : 24 * 60 + endLocal.hour * 60 + endLocal.minute;
    if (startMin >= dayStartHour * 60 && endMin <= dayEndHour * 60) {
      final iv = Interval(t, endLocal);
      final free = members.where((m) => !m.busy.any((b) => overlaps(b, iv)) && withinWeekly(m.weekly, iv) != false).toList();
      if (free.isNotEmpty) {
        candidates.add({
          'start': t.millisecondsSinceEpoch,
          'end': endLocal.millisecondsSinceEpoch,
          'available': free.length,
          'total': members.length,
          'availableUserIds': free.map((m) => m.userId).toList(),
        });
      }
    }
    t = t.add(Duration(minutes: stepMinutes));
  }
  candidates.sort((a, b) {
    final c = (b['available'] as int).compareTo(a['available'] as int);
    return c != 0 ? c : (a['start'] as int).compareTo(b['start'] as int);
  });
  final picked = <Json>[];
  for (final cnd in candidates) {
    if (picked.any((p) => (cnd['start'] as int) < (p['end'] as int) && (p['start'] as int) < (cnd['end'] as int))) continue;
    picked.add(cnd);
    if (picked.length >= max) break;
  }
  return picked;
}

/* ------------------------------------------------------------------------- */

class AvailabilityService {
  AvailabilityService(this.c);
  final Ctx c;

  /// Busy time of each member comes from their scheduling lock (responsibilities
  /// across all groups, times only) plus their "going" RSVPs in this group.
  Future<Json?> recomputeProposal(String proposalId) async {
    final ref = c.doc(Col.proposals, proposalId);
    final snap = await ref.get();
    if (!snap.exists) return null;
    final p = snap.data()!;
    if (p['status'] != 'open') return null;
    final groupId = p['groupId'] as String;
    final slots = [for (final s in (p['slots'] is List ? p['slots'] as List : const []).map(jsonOf)) Interval(tsDate(s['start']), tsDate(s['end']))];
    final rangeStart = tsDate(p['rangeStart']), rangeEnd = tsDate(p['rangeEnd']);
    final from = [rangeStart, ...slots.map((s) => s.start)].reduce((a, b) => a.isBefore(b) ? a : b).millisecondsSinceEpoch;
    final to = [rangeEnd, ...slots.map((s) => s.end)].reduce((a, b) => a.isAfter(b) ? a : b).millisecondsSinceEpoch;

    final memberSnap = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).limit(300).get();
    final responses = await c.col(Col.proposalResponses).where('groupId', isEqualTo: groupId).where('proposalId', isEqualTo: proposalId).get();
    final answers = {for (final d in responses.docs) d.data()['userId'] as String: jsonOf(d.data()['answers']).map((k, v) => MapEntry(k, '$v'))};
    final going = await c
        .col(Col.attendance)
        .where('groupId', isEqualTo: groupId)
        .where('rsvp', isEqualTo: 'going')
        .where('endAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(from))
        .get();
    final goingBusy = <String, List<Interval>>{};
    for (final d in going.docs) {
      final x = d.data();
      if (x['startAt'] == null || tsMs(x['startAt']) >= to) continue;
      (goingBusy[x['userId'] as String] ??= []).add(Interval(tsDate(x['startAt']), tsDate(x['endAt'])));
    }

    final members = <MemberInput>[];
    for (final m in memberSnap.docs) {
      final uid = m.data()['userId'] as String;
      final weekly = await c.doc(Col.memberAvailability, uid).get();
      final lock = await c.doc(Col.locks, uid).get();
      final busy = <Interval>[...?goingBusy[uid]];
      for (final v in jsonOf(lock.data()?['items']).values.map(jsonOf)) {
        final s = (v['s'] as num).toInt(), e = (v['e'] as num).toInt();
        if (e > from && s < to) busy.add(Interval(DateTime.fromMillisecondsSinceEpoch(s), DateTime.fromMillisecondsSinceEpoch(e)));
      }
      members.add(
        MemberInput(userId: uid, name: m.data()['displayName'] as String? ?? 'Member', answers: answers[uid] ?? const {}, weekly: weekly.data(), busy: busy),
      );
    }
    final slotResults = evaluateSlots(slots, members);
    final ranked = rankSlots(slotResults);
    final results = {
      'totalMembers': members.length,
      'responded': answers.length,
      'slots': slotResults,
      'bestSlotIndex': ranked.isEmpty ? null : ranked.first['index'],
      'suggestions': suggestTimes(rangeStart, rangeEnd, (p['durationMinutes'] as num).toInt(), (p['timezone'] ?? 'UTC') as String, members),
      'memberNames': {for (final m in members) m.userId: m.name},
      'computedAt': FieldValue.serverTimestamp(),
    };
    await ref.update({'results': results, 'responseCount': answers.length});
    return results;
  }

  Future<Json> createProposal(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final m = await requireMember(c, groupId);
    final title = vStr(data['title'], 'Title', min: 2, max: 120);
    final description = vStr(data['description'], 'Description', optional: true, max: 1000);
    final duration = ((data['durationMinutes'] as num?)?.toInt() ?? 60).clamp(15, 720);
    final timezone = safeZone(data['timezone'] as String?);
    final rangeStart = vDate(data['rangeStart'], 'Range start')!;
    final rangeEnd = vDate(data['rangeEnd'], 'Range end')!;
    if (!rangeEnd.isAfter(rangeStart)) throw const BackendError('invalid-argument', 'The date range must end after it starts.');
    if (rangeEnd.difference(rangeStart).inDays > 31) throw const BackendError('invalid-argument', 'The search range can be at most 31 days.');
    final raw = (data['slots'] is List ? data['slots'] as List : const []).take(20).map(jsonOf).toList();
    final slots = [
      for (var i = 0; i < raw.length; i++)
        () {
          final s = vDate(raw[i]['start'], 'Slot ${i + 1} start')!;
          return {'start': Timestamp.fromDate(s), 'end': Timestamp.fromDate(s.add(Duration(minutes: duration)))};
        }(),
    ];
    final deadline = vDate(data['deadline'], 'Response deadline', optional: true);
    final ref = c.col(Col.proposals).doc();
    await ref.set({
      'groupId': groupId,
      'groupName': m['groupName'],
      'title': title,
      'description': description,
      'durationMinutes': duration,
      'timezone': timezone,
      'rangeStart': Timestamp.fromDate(rangeStart),
      'rangeEnd': Timestamp.fromDate(rangeEnd),
      'slots': slots,
      'deadline': deadline == null ? null : Timestamp.fromDate(deadline),
      'status': 'open',
      'createdBy': c.uid,
      'createdByName': m['displayName'],
      'responseCount': 0,
      'results': null,
      'finalSlot': null,
      'eventId': null,
      'createdAt': FieldValue.serverTimestamp(),
    });
    await recomputeProposal(ref.id);
    await notify(
      c,
      userIds: await groupMemberIds(c, groupId),
      exclude: [c.uid],
      type: 'availability_proposal',
      title: 'When works for you? · ${m['groupName']}',
      body: '${m['displayName']} is finding a time for "$title". Share your availability.',
      route: '/availability/${ref.id}',
      groupId: groupId,
      dedupeKey: 'proposal_${ref.id}',
    );
    return {'proposalId': ref.id};
  }

  Future<Json> finalizeProposal(Json data) async {
    final proposalId = vId(data['proposalId'], 'proposalId');
    final ref = c.doc(Col.proposals, proposalId);
    final snap = await ref.get();
    if (!snap.exists) throw const BackendError('not-found', 'Proposal not found.');
    final p = snap.data()!;
    final groupId = p['groupId'] as String;
    final m = await requireMember(c, groupId);
    if (p['createdBy'] != c.uid && !isAdminRole(m['role'])) {
      throw const BackendError('permission-denied', 'Only the organiser or an administrator can finalise.');
    }
    if (p['status'] != 'open') throw const BackendError('failed-precondition', 'This proposal was already finalised.');
    DateTime start;
    if (data['slotIndex'] != null) {
      final list = p['slots'] is List ? p['slots'] as List : const [];
      final i = (data['slotIndex'] as num).toInt();
      if (i < 0 || i >= list.length) throw const BackendError('invalid-argument', 'Unknown time option.');
      start = tsDate(jsonOf(list[i])['start']);
    } else {
      start = vDate(data['start'], 'Start')!;
    }
    final end = start.add(Duration(minutes: (p['durationMinutes'] as num).toInt()));
    final input = EventInput()
      ..groupId = groupId
      ..title = p['title'] as String
      ..description = (p['description'] ?? '') as String
      ..location = vStr(data['location'], 'Location', optional: true, max: 200)
      ..start = start
      ..end = end
      ..timezone = (p['timezone'] ?? 'UTC') as String
      ..recurrence = const Recurrence()
      ..primaryId = vOptId(data['primaryId'], 'primaryId')
      ..backupId = vOptId(data['backupId'], 'backupId')
      ..reminderMinutes = const [60, 1440];
    final created = await EventsService(c).createEventCore(input);
    await ref.update({
      'status': 'finalized',
      'finalSlot': {'start': Timestamp.fromDate(start), 'end': Timestamp.fromDate(end)},
      'eventId': created['eventId'],
      'occurrenceId': created['occurrenceId'],
      'finalizedAt': FieldValue.serverTimestamp(),
      'finalizedBy': c.uid,
    });
    await notify(
      c,
      userIds: await groupMemberIds(c, groupId),
      exclude: [c.uid],
      type: 'availability_result',
      title: 'Time confirmed',
      body: '"${p['title']}" is set for ${DateFormat('EEE, MMM d · h:mm a').format(start)}.',
      route: '/occurrence/${created['occurrenceId']}',
      groupId: groupId,
      dedupeKey: 'proposal_final_$proposalId',
    );
    return created;
  }

  Future<Json> refresh(Json data) async {
    final proposalId = vId(data['proposalId'], 'proposalId');
    final p = await c.doc(Col.proposals, proposalId).get();
    if (!p.exists) throw const BackendError('not-found', 'Proposal not found.');
    await requireMember(c, p.data()!['groupId'] as String);
    await recomputeProposal(proposalId);
    return {'ok': true};
  }

  /// After a member changes their weekly availability, refresh open proposals in their groups.
  Future<void> recomputeOpenProposalsFor(List<String> groupIds) async {
    for (final g in groupIds) {
      final open = await c.col(Col.proposals).where('groupId', isEqualTo: g).where('status', isEqualTo: 'open').limit(10).get();
      for (final d in open.docs) {
        try {
          await recomputeProposal(d.id);
        } catch (_) {}
      }
    }
  }
}
