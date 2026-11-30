import 'package:cloud_firestore/cloud_firestore.dart';

import 'core.dart';
import 'notify.dart';
import 'schedule_book.dart';
import 'time.dart';

const horizonDays = 180;
const createLimit = 100;
const updateLimit = 75;
const extendLimit = 60;
const maxDurationMs = 7 * 86400000;

class People {
  People({this.primaryId, this.primaryName, this.backupId, this.backupName});
  String? primaryId;
  String? primaryName;
  String? backupId;
  String? backupName;

  Json toMap() => {'primaryId': primaryId, 'primaryName': primaryName, 'backupId': backupId, 'backupName': backupName};

  static People of(Json o) => People(
    primaryId: o['primaryId'] as String?,
    primaryName: o['primaryName'] as String?,
    backupId: o['backupId'] as String?,
    backupName: o['backupName'] as String?,
  );
}

class EventInput {
  String? groupId;
  String? title;
  String? description;
  String? location;
  DateTime? start;
  DateTime? end;
  String? timezone;
  Recurrence? recurrence;
  bool hasPrimary = false;
  String? primaryId;
  bool hasBackup = false;
  String? backupId;
  List<int>? reminderMinutes;
}

Recurrence parseRecurrence(Object? v) {
  if (v is! Map) return const Recurrence();
  final f = Freq.values.firstWhere((x) => x.name == v['freq'], orElse: () => Freq.none);
  if (f == Freq.none) return const Recurrence();
  final interval = ((v['interval'] as num?)?.toInt() ?? 1).clamp(1, 12);
  final byWeekday = (v['byWeekday'] is List ? (v['byWeekday'] as List) : const [])
      .whereType<num>()
      .map((n) => n.toInt())
      .where((n) => n >= 1 && n <= 7)
      .take(7)
      .toList();
  final until = vDate(v['until'], 'Repeat until', optional: true);
  final rawCount = (v['count'] as num?)?.toInt();
  final count = rawCount == null || rawCount <= 0 ? null : rawCount.clamp(1, 365);
  return Recurrence(freq: f, interval: interval, byWeekday: byWeekday, until: until, count: count);
}

EventInput parseEventInput(Json d, {bool partial = false}) {
  final out = EventInput();
  bool has(String k) => !partial || d.containsKey(k);
  if (has('groupId')) out.groupId = vOptId(d['groupId'], 'groupId');
  if (has('title')) out.title = vStr(d['title'], 'Title', min: 2, max: 120);
  if (has('description')) out.description = vStr(d['description'], 'Description', optional: true, max: 2000);
  if (has('location')) out.location = vStr(d['location'], 'Location', optional: true, max: 200);
  if (has('startAt')) out.start = vDate(d['startAt'], 'Start time');
  if (has('endAt')) out.end = vDate(d['endAt'], 'End time');
  if (has('timezone')) out.timezone = safeZone(d['timezone'] as String?);
  if (has('recurrence')) out.recurrence = parseRecurrence(d['recurrence']);
  if (has('primaryId')) {
    out.hasPrimary = true;
    out.primaryId = vOptId(d['primaryId'], 'primaryId');
  }
  if (has('backupId')) {
    out.hasBackup = true;
    out.backupId = vOptId(d['backupId'], 'backupId');
  }
  if (has('reminderMinutes')) {
    final arr = d['reminderMinutes'] is List ? (d['reminderMinutes'] as List) : const [60];
    out.reminderMinutes = arr.whereType<num>().map((n) => n.toInt()).where((n) => n >= 0 && n <= 10080).toSet().take(4).toList();
  }
  return out;
}

void validateTimes(Ctx c, DateTime start, DateTime end, Recurrence rec) {
  if (!end.isAfter(start)) throw const BackendError('invalid-argument', 'The event must end after it starts.');
  if (end.difference(start).inMilliseconds > maxDurationMs) throw const BackendError('invalid-argument', 'Events can last at most 7 days.');
  if (start.isAfter(c.now.add(const Duration(days: 730)))) throw const BackendError('invalid-argument', 'Events can be scheduled up to 2 years ahead.');
  if (rec.until != null && rec.until!.isBefore(start)) throw const BackendError('invalid-argument', "'Repeat until' must be after the first occurrence.");
}

String initialStatus(String? primaryId, String actorId) {
  if (primaryId == null) return 'replacement_needed';
  return primaryId == actorId ? 'confirmed' : 'awaiting_confirmation';
}

DateTime confirmationDeadline(DateTime start, int leadHours, int nowMs) {
  final s = start.millisecondsSinceEpoch;
  final ideal = s - leadHours * 3600000;
  final latest = s - 30 * 60000;
  final t = ideal > nowMs ? ideal : (nowMs + 2 * 3600000 < latest ? nowMs + 2 * 3600000 : latest);
  final clamped = t < nowMs ? nowMs : t;
  return DateTime.fromMillisecondsSinceEpoch(clamped > s ? s : clamped);
}

Json freshRescue() => {'requestSent': false, 'reminderSent': false, 'escalated': false, 'replacementNeededNotified': false, 'requestSentAt': null};

Json recurrenceToFirestore(Recurrence r) => {
  'freq': r.freq.name,
  'interval': r.interval,
  'byWeekday': r.byWeekday,
  'until': r.until == null ? null : Timestamp.fromDate(r.until!),
  'count': r.count,
};

Recurrence recurrenceFromFirestore(Object? v) {
  if (v is! Map) return const Recurrence();
  return Recurrence(
    freq: Freq.values.firstWhere((x) => x.name == v['freq'], orElse: () => Freq.none),
    interval: (v['interval'] as num?)?.toInt() ?? 1,
    byWeekday: (v['byWeekday'] is List ? v['byWeekday'] as List : const []).whereType<num>().map((n) => n.toInt()).toList(),
    until: v['until'] == null ? null : tsDate(v['until']),
    count: (v['count'] as num?)?.toInt(),
  );
}

class OccBase {
  OccBase({
    required this.eventId,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.description,
    required this.location,
    required this.timezone,
    required this.isRecurring,
    required this.reminderMinutes,
    required this.createdBy,
  });
  final String eventId, groupId, groupName, title, description, location, timezone, createdBy;
  final bool isRecurring;
  final List<int> reminderMinutes;

  Json toMap() => {
    'eventId': eventId,
    'groupId': groupId,
    'groupName': groupName,
    'title': title,
    'description': description,
    'location': location,
    'timezone': timezone,
    'isRecurring': isRecurring,
    'reminderMinutes': reminderMinutes,
    'createdBy': createdBy,
  };

  static OccBase ofOccurrence(Json o) => OccBase(
    eventId: o['eventId'] as String,
    groupId: o['groupId'] as String,
    groupName: (o['groupName'] ?? '') as String,
    title: (o['title'] ?? '') as String,
    description: (o['description'] ?? '') as String,
    location: (o['location'] ?? '') as String,
    timezone: (o['timezone'] ?? 'UTC') as String,
    isRecurring: o['isRecurring'] == true,
    reminderMinutes: (o['reminderMinutes'] is List ? o['reminderMinutes'] as List : const []).whereType<num>().map((n) => n.toInt()).toList(),
    createdBy: (o['createdBy'] ?? '') as String,
  );
}

Json occurrenceDoc(Ctx c, OccBase base, Slot slot, People people, String status, int leadHours) {
  final selfConfirmed = status == 'confirmed' && people.primaryId == c.uid;
  return {
    ...base.toMap(),
    'startAt': Timestamp.fromDate(slot.start),
    'endAt': Timestamp.fromDate(slot.end),
    'originalStartAt': Timestamp.fromDate(slot.originalStart),
    'isException': false,
    'status': 'upcoming',
    ...people.toMap(),
    'responsibilityStatus': status,
    'confirmationDeadline': Timestamp.fromDate(confirmationDeadline(slot.start, leadHours, c.nowMs)),
    'confirmedAt': selfConfirmed ? FieldValue.serverTimestamp() : null,
    'confirmedOnTime': selfConfirmed ? true : null,
    'rescue': freshRescue(),
    'pendingHandoverId': null,
    'taskCount': 0,
    'completedTaskCount': 0,
    'goingCount': 0,
    'maybeCount': 0,
    'declinedCount': 0,
    'attendedCount': 0,
    'lastMinuteReplacements': 0,
    'reportSubmitted': false,
    'updatedAt': FieldValue.serverTimestamp(),
    'createdAt': FieldValue.serverTimestamp(),
  };
}

DocumentReference<Json> respRef(Ctx c, String occurrenceId, String role) => c.doc(Col.responsibilities, '${occurrenceId}_$role');

/// Writes (or removes) both responsibility index docs and the matching lock entries.
void writeResponsibilities(Ctx c, Transaction tx, ScheduleBook book, String occId, People p, OccBase base, DateTime start, DateTime end, String status) {
  Json doc(String role, String uid, String st) => {
    'userId': uid,
    'occurrenceId': occId,
    'eventId': base.eventId,
    'groupId': base.groupId,
    'groupName': base.groupName,
    'title': base.title,
    'location': base.location,
    'role': role,
    'startAt': Timestamp.fromDate(start),
    'endAt': Timestamp.fromDate(end),
    'status': st,
    'active': true,
    'updatedAt': FieldValue.serverTimestamp(),
  };
  if (p.primaryId != null) {
    tx.set(respRef(c, occId, 'primary'), doc('primary', p.primaryId!, status));
  } else {
    tx.delete(respRef(c, occId, 'primary'));
  }
  if (p.backupId != null) {
    tx.set(respRef(c, occId, 'backup'), doc('backup', p.backupId!, 'standby'));
  } else {
    tx.delete(respRef(c, occId, 'backup'));
  }
  final s = start.millisecondsSinceEpoch, e = end.millisecondsSinceEpoch;
  book.hold(occId, 'primary', p.primaryId, s: s, e: e, title: base.title, groupName: base.groupName, groupId: base.groupId);
  book.hold(occId, 'backup', p.backupId, s: s, e: e, title: base.title, groupName: base.groupName, groupId: base.groupId);
}

Future<People> resolvePeople(Ctx c, Transaction tx, String groupId, String? primaryId, String? backupId) async {
  if (primaryId != null && primaryId == backupId) throw const BackendError('invalid-argument', 'The backup must be a different member than the primary.');
  final p = primaryId == null ? null : await tx.get(c.doc(Col.memberships, membershipId(groupId, primaryId)));
  final b = backupId == null ? null : await tx.get(c.doc(Col.memberships, membershipId(groupId, backupId)));
  if (primaryId != null && !(p?.exists ?? false)) throw const BackendError('failed-precondition', 'The responsible person must be a member of the group.');
  if (backupId != null && !(b?.exists ?? false)) throw const BackendError('failed-precondition', 'The backup must be a member of the group.');
  return People(primaryId: primaryId, primaryName: p?.data()?['displayName'] as String?, backupId: backupId, backupName: b?.data()?['displayName'] as String?);
}

typedef Cand = ({String occ, int s, int e});

void checkPeople(ScheduleBook book, People p, List<Cand> cands, {Set<String> ignore = const {}}) {
  if (p.primaryId != null) book.check(p.primaryId!, p.primaryName ?? 'This member', cands, ignoreOcc: ignore);
  if (p.backupId != null) book.check(p.backupId!, p.backupName ?? 'The backup', cands, ignoreOcc: ignore);
}

/* ------------------------------------------------------------------------- */

class EventsService {
  EventsService(this.c);
  final Ctx c;

  Future<Json> createEvent(Json data) async {
    final input = parseEventInput(data);
    if (input.groupId == null) throw const BackendError('invalid-argument', 'groupId is required.');
    return createEventCore(input);
  }

  /// Shared by createEvent and availability finalisation.
  Future<Json> createEventCore(EventInput input) async {
    final start = input.start!, end = input.end!;
    final rec = input.recurrence ?? const Recurrence();
    validateTimes(c, start, end, rec);
    if (start.isBefore(c.now.subtract(const Duration(days: 1)))) throw const BackendError('invalid-argument', 'Events cannot start in the past.');
    final groupId = input.groupId!;
    final member = await requireMember(c, groupId);
    final eventRef = c.col(Col.events).doc();
    final tzName = input.timezone ?? 'UTC';
    final horizon = (start.isAfter(c.now) ? start : c.now).add(const Duration(days: horizonDays));
    final slots = expandOccurrences(start, end, tzName, rec, start, horizon, limit: createLimit);
    if (slots.isEmpty) throw const BackendError('invalid-argument', 'The repeat rule produces no occurrences.');
    final horizonEnd = slots.length >= createLimit ? slots.last.originalStart.add(const Duration(milliseconds: 1)) : horizon;
    String occId(Slot s) => occurrenceIdFor(eventRef.id, s.originalStart);

    final res = await c.db.runTransaction((tx) async {
      final group = await tx.get(c.doc(Col.groups, groupId));
      if (!group.exists) throw const BackendError('not-found', 'Group not found.');
      final settings = jsonOf(group.data()!['settings']);
      if (settings['membersCanCreateEvents'] == false && !isAdminRole(member['role'])) {
        throw const BackendError('permission-denied', 'Only administrators can create events in this group.');
      }
      final people = await resolvePeople(c, tx, groupId, input.primaryId, input.backupId);
      final book = ScheduleBook(c, tx);
      await book.load([people.primaryId, people.backupId]);
      checkPeople(book, people, [for (final s in slots) (occ: occId(s), s: s.start.millisecondsSinceEpoch, e: s.end.millisecondsSinceEpoch)]);
      // ---- writes ----
      final lead = (settings['confirmationLeadHours'] as num?)?.toInt() ?? 24;
      final groupName = group.data()!['name'] as String;
      tx.set(eventRef, {
        'groupId': groupId,
        'groupName': groupName,
        'title': input.title,
        'description': input.description ?? '',
        'location': input.location ?? '',
        'startAt': Timestamp.fromDate(start),
        'endAt': Timestamp.fromDate(end),
        'timezone': tzName,
        'recurrence': recurrenceToFirestore(rec),
        ...people.toMap(),
        'reminderMinutes': input.reminderMinutes ?? const [60],
        'status': 'active',
        'createdBy': c.uid,
        'createdByName': member['displayName'],
        'horizonEnd': Timestamp.fromDate(horizonEnd),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      final base = OccBase(
        eventId: eventRef.id,
        groupId: groupId,
        groupName: groupName,
        title: input.title!,
        description: input.description ?? '',
        location: input.location ?? '',
        timezone: tzName,
        isRecurring: rec.repeats,
        reminderMinutes: input.reminderMinutes ?? const [60],
        createdBy: c.uid,
      );
      final status = initialStatus(people.primaryId, c.uid);
      for (final s in slots) {
        final oid = occId(s);
        tx.set(c.doc(Col.occurrences, oid), occurrenceDoc(c, base, s, people, status, lead));
        writeResponsibilities(c, tx, book, oid, people, base, s.start, s.end, status);
      }
      book.write();
      return (people: people, groupName: groupName);
    });

    final first = occId(slots.first);
    final actorName = member['displayName'] as String? ?? 'Member';
    await logActivity(
      c,
      groupId: groupId,
      actorName: actorName,
      type: 'event_created',
      message: '$actorName scheduled ${input.title}',
      eventId: eventRef.id,
      occurrenceId: first,
    );
    final p = res.people;
    if (p.primaryId != null && p.primaryId != c.uid) {
      await notify(
        c,
        userIds: [p.primaryId],
        type: 'responsibility_assigned',
        title: "You're responsible for an event",
        body: '$actorName made you the lead for "${input.title}" (${res.groupName}). Please confirm.',
        route: '/occurrence/$first',
        groupId: groupId,
        dedupeKey: 'assigned_${first}_primary_${p.primaryId}',
      );
    }
    if (p.backupId != null && p.backupId != c.uid) {
      await notify(
        c,
        userIds: [p.backupId],
        type: 'responsibility_assigned',
        title: "You're a backup",
        body: 'You are the designated backup for "${input.title}" (${res.groupName}).',
        route: '/occurrence/$first',
        groupId: groupId,
        dedupeKey: 'assigned_${first}_backup_${p.backupId}',
      );
    }
    await notify(
      c,
      userIds: await groupMemberIds(c, groupId),
      exclude: [c.uid, p.primaryId, p.backupId],
      type: 'event_invitation',
      title: 'New event in ${res.groupName}',
      body: '${input.title} — tap to RSVP.',
      route: '/occurrence/$first',
      groupId: groupId,
      dedupeKey: 'invite_$first',
    );
    return {'eventId': eventRef.id, 'occurrenceId': first, 'occurrenceCount': slots.length};
  }

  Future<Json> _requireEditor(String groupId, String createdBy) async {
    final m = await requireMember(c, groupId);
    if (!isAdminRole(m['role']) && createdBy != c.uid) {
      throw const BackendError('permission-denied', 'Only the organiser or an administrator can change this event.');
    }
    return m;
  }

  Future<Json> updateEvent(Json data) async {
    final scope = vOneOf(data['scope'], 'scope', ['occurrence', 'series'], 'occurrence');
    final changes = parseEventInput(jsonOf(data['changes']), partial: true)..groupId = null;
    if (scope == 'occurrence') return _updateOccurrence(vId(data['occurrenceId'], 'occurrenceId'), changes);
    return _updateSeries(vId(data['eventId'], 'eventId'), changes);
  }

  Future<Json> _updateOccurrence(String occurrenceId, EventInput ch) async {
    final occRef = c.doc(Col.occurrences, occurrenceId);
    final pre = await occRef.get();
    if (!pre.exists) throw const BackendError('not-found', 'Event not found.');
    final actor = await _requireEditor(pre.data()!['groupId'] as String, (pre.data()!['createdBy'] ?? '') as String);
    final res = await c.db.runTransaction((tx) async {
      final snap = await tx.get(occRef);
      final o = snap.data()!;
      if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'Only upcoming events can be edited.');
      final start = ch.start ?? tsDate(o['startAt']);
      final end = ch.end ?? tsDate(o['endAt']);
      validateTimes(c, start, end, const Recurrence());
      final old = People.of(o);
      final people = await resolvePeople(
        c,
        tx,
        o['groupId'] as String,
        ch.hasPrimary ? ch.primaryId : old.primaryId,
        ch.hasBackup ? ch.backupId : old.backupId,
      );
      final timeChanged = start.millisecondsSinceEpoch != tsMs(o['startAt']) || end.millisecondsSinceEpoch != tsMs(o['endAt']);
      final primaryChanged = people.primaryId != old.primaryId;
      final group = await tx.get(c.doc(Col.groups, o['groupId'] as String));
      final lead = (jsonOf(group.data()?['settings'])['confirmationLeadHours'] as num?)?.toInt() ?? 24;
      final book = ScheduleBook(c, tx);
      await book.load([old.primaryId, old.backupId, people.primaryId, people.backupId]);
      if (timeChanged || primaryChanged || people.backupId != old.backupId) {
        checkPeople(book, people, [(occ: occurrenceId, s: start.millisecondsSinceEpoch, e: end.millisecondsSinceEpoch)], ignore: {occurrenceId});
      }
      final upd = <String, dynamic>{
        ...people.toMap(),
        'startAt': Timestamp.fromDate(start),
        'endAt': Timestamp.fromDate(end),
        'isException': true,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (ch.title != null) upd['title'] = ch.title;
      if (ch.description != null) upd['description'] = ch.description;
      if (ch.location != null) upd['location'] = ch.location;
      if (ch.reminderMinutes != null) {
        upd['reminderMinutes'] = ch.reminderMinutes;
        upd['remindersSent'] = <int>[];
      }
      var status = o['responsibilityStatus'] as String? ?? 'replacement_needed';
      if (timeChanged || primaryChanged) {
        status = initialStatus(people.primaryId, c.uid);
        upd['responsibilityStatus'] = status;
        upd['confirmationDeadline'] = Timestamp.fromDate(confirmationDeadline(start, lead, c.nowMs));
        upd['confirmedAt'] = status == 'confirmed' ? FieldValue.serverTimestamp() : null;
        upd['confirmedOnTime'] = status == 'confirmed' ? true : null;
        upd['rescue'] = freshRescue();
      }
      final base = OccBase.ofOccurrence({...o, ...upd});
      writeResponsibilities(c, tx, book, occurrenceId, people, base, start, end, status);
      tx.update(occRef, upd);
      book.write();
      return (o: o, people: people, primaryChanged: primaryChanged, title: base.title, base: base, start: start, end: end, timeChanged: timeChanged);
    });
    await syncOccurrenceCopies(c, res.o['groupId'] as String, occurrenceId, title: res.title, location: res.base.location, start: res.start, end: res.end);
    final going = await goingUserIds(res.o['groupId'] as String, occurrenceId);
    final actorName = actor['displayName'] as String? ?? 'Member';
    await notify(
      c,
      userIds: [res.people.primaryId, res.people.backupId, ...going],
      exclude: [c.uid],
      type: res.primaryChanged && res.people.primaryId != null ? 'responsibility_assigned' : 'event_updated',
      title: res.primaryChanged ? 'Responsibility updated' : 'Event updated',
      body: '$actorName updated "${res.title}".',
      route: '/occurrence/$occurrenceId',
      groupId: res.o['groupId'] as String,
    );
    return {'ok': true};
  }

  Future<List<String>> goingUserIds(String groupId, String occurrenceId) async {
    final q = await c
        .col(Col.attendance)
        .where('groupId', isEqualTo: groupId)
        .where('occurrenceId', isEqualTo: occurrenceId)
        .where('rsvp', whereIn: ['going', 'maybe'])
        .get();
    return q.docs.map((d) => d.data()['userId'] as String).toList();
  }

  Future<Json> _updateSeries(String eventId, EventInput ch) async {
    final eventRef = c.doc(Col.events, eventId);
    final pre = await eventRef.get();
    if (!pre.exists) throw const BackendError('not-found', 'Event not found.');
    final groupId = pre.data()!['groupId'] as String;
    final actor = await _requireEditor(groupId, (pre.data()!['createdBy'] ?? '') as String);
    final now = c.now;
    final existingQ = await c
        .col(Col.occurrences)
        .where('groupId', isEqualTo: groupId)
        .where('eventId', isEqualTo: eventId)
        .where('status', isEqualTo: 'upcoming')
        .where('startAt', isGreaterThanOrEqualTo: Timestamp.fromDate(now))
        .get();
    final existingIds = existingQ.docs.map((d) => d.id).toList();

    final result = await c.db.runTransaction((tx) async {
      final ev = await tx.get(eventRef);
      final e = ev.data()!;
      if (e['status'] != 'active') throw const BackendError('failed-precondition', 'This event series was cancelled.');
      final existing = <String, Json>{};
      for (final id in existingIds) {
        final s = await tx.get(c.doc(Col.occurrences, id));
        if (s.exists && s.data()!['status'] == 'upcoming') existing[id] = s.data()!;
      }
      final start = ch.start ?? tsDate(e['startAt']);
      final end = ch.end ?? tsDate(e['endAt']);
      final rec = ch.recurrence ?? recurrenceFromFirestore(e['recurrence']);
      final tzName = ch.timezone ?? (e['timezone'] as String? ?? 'UTC');
      validateTimes(c, start, end, rec);
      final old = People.of(e);
      final people = await resolvePeople(c, tx, groupId, ch.hasPrimary ? ch.primaryId : old.primaryId, ch.hasBackup ? ch.backupId : old.backupId);
      final group = await tx.get(c.doc(Col.groups, groupId));
      final lead = (jsonOf(group.data()?['settings'])['confirmationLeadHours'] as num?)?.toInt() ?? 24;
      final horizon = now.add(const Duration(days: horizonDays));
      final slots = expandOccurrences(start, end, tzName, rec, now, horizon, limit: updateLimit).where((s) => !s.start.isBefore(now)).toList();
      String occId(Slot s) => occurrenceIdFor(eventId, s.originalStart);
      final regenerated = slots.where((s) => existing[occId(s)]?['isException'] != true).toList();
      final book = ScheduleBook(c, tx);
      await book.load([
        people.primaryId,
        people.backupId,
        for (final o in existing.values) ...[o['primaryId'] as String?, o['backupId'] as String?],
      ]);
      checkPeople(book, people, [
        for (final s in regenerated) (occ: occId(s), s: s.start.millisecondsSinceEpoch, e: s.end.millisecondsSinceEpoch),
      ], ignore: existing.keys.toSet());
      // ---- writes ----
      final title = ch.title ?? e['title'] as String;
      final description = ch.description ?? (e['description'] ?? '') as String;
      final location = ch.location ?? (e['location'] ?? '') as String;
      final reminders =
          ch.reminderMinutes ?? (e['reminderMinutes'] is List ? (e['reminderMinutes'] as List).whereType<num>().map((n) => n.toInt()).toList() : <int>[60]);
      final horizonEnd = slots.length >= updateLimit ? slots.last.originalStart.add(const Duration(milliseconds: 1)) : horizon;
      tx.update(eventRef, {
        'title': title,
        'description': description,
        'location': location,
        'startAt': Timestamp.fromDate(start),
        'endAt': Timestamp.fromDate(end),
        'timezone': tzName,
        'recurrence': recurrenceToFirestore(rec),
        ...people.toMap(),
        'reminderMinutes': reminders,
        'horizonEnd': Timestamp.fromDate(horizonEnd),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      final base = OccBase(
        eventId: eventId,
        groupId: groupId,
        groupName: (e['groupName'] ?? '') as String,
        title: title,
        description: description,
        location: location,
        timezone: tzName,
        isRecurring: rec.repeats,
        reminderMinutes: reminders,
        createdBy: (e['createdBy'] ?? '') as String,
      );
      final keep = <String>{};
      for (final s in slots) {
        final oid = occId(s);
        keep.add(oid);
        final prev = existing[oid];
        if (prev?['isException'] == true) continue;
        final ref = c.doc(Col.occurrences, oid);
        if (prev != null && prev['primaryId'] == people.primaryId && tsMs(prev['startAt']) == s.start.millisecondsSinceEpoch) {
          final st = (prev['responsibilityStatus'] ?? 'awaiting_confirmation') as String;
          tx.update(ref, {
            ...base.toMap(),
            ...people.toMap(),
            'startAt': Timestamp.fromDate(s.start),
            'endAt': Timestamp.fromDate(s.end),
            'updatedAt': FieldValue.serverTimestamp(),
          });
          writeResponsibilities(c, tx, book, oid, people, base, s.start, s.end, st);
        } else {
          final st = initialStatus(people.primaryId, c.uid);
          final doc = occurrenceDoc(c, base, s, people, st, lead);
          if (prev != null) {
            for (final k in ['taskCount', 'completedTaskCount', 'goingCount', 'maybeCount', 'declinedCount', 'createdAt']) {
              doc.remove(k);
            }
            tx.update(ref, doc);
          } else {
            tx.set(ref, doc);
          }
          writeResponsibilities(c, tx, book, oid, people, base, s.start, s.end, st);
        }
      }
      var removed = 0;
      for (final entry in existing.entries) {
        if (keep.contains(entry.key) || entry.value['isException'] == true) continue;
        tx.delete(c.doc(Col.occurrences, entry.key));
        tx.delete(respRef(c, entry.key, 'primary'));
        tx.delete(respRef(c, entry.key, 'backup'));
        book.release(entry.key);
        removed++;
      }
      book.write();
      return (title: title, count: slots.length, removed: removed, first: slots.isEmpty ? null : occId(slots.first), base: base, keep: keep);
    });
    // Keep RSVP / task copies in sync for regenerated occurrences.
    for (final oid in result.keep) {
      final o = await c.doc(Col.occurrences, oid).get();
      if (!o.exists) continue;
      final d = o.data()!;
      await syncOccurrenceCopies(
        c,
        groupId,
        oid,
        title: d['title'] as String,
        location: (d['location'] ?? '') as String,
        start: tsDate(d['startAt']),
        end: tsDate(d['endAt']),
      );
    }
    final actorName = actor['displayName'] as String? ?? 'Member';
    await logActivity(
      c,
      groupId: groupId,
      actorName: actorName,
      type: 'event_updated',
      message: '$actorName updated the series ${result.title}',
      eventId: eventId,
    );
    await notify(
      c,
      userIds: await groupMemberIds(c, groupId),
      exclude: [c.uid],
      type: 'event_updated',
      title: 'Event series updated',
      body: '$actorName updated "${result.title}".',
      route: result.first != null ? '/occurrence/${result.first}' : '/groups/$groupId',
      groupId: groupId,
    );
    return {'ok': true, 'occurrenceCount': result.count, 'removed': result.removed};
  }

  Future<Json> cancelEvent(Json data) async {
    final scope = vOneOf(data['scope'], 'scope', ['occurrence', 'series'], 'occurrence');
    final reason = vStr(data['reason'], 'Reason', optional: true, max: 300);
    final suffix = reason.isEmpty ? '.' : ': $reason';
    if (scope == 'occurrence') {
      final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
      final occRef = c.doc(Col.occurrences, occurrenceId);
      final pre = await occRef.get();
      if (!pre.exists) throw const BackendError('not-found', 'Event not found.');
      final o = pre.data()!;
      final groupId = o['groupId'] as String;
      final actor = await _requireEditor(groupId, (o['createdBy'] ?? '') as String);
      await c.db.runTransaction((tx) async {
        final snap = await tx.get(occRef);
        final cur = snap.data()!;
        if (cur['status'] != 'upcoming') throw const BackendError('failed-precondition', 'Only upcoming events can be cancelled.');
        final book = ScheduleBook(c, tx);
        await book.load([cur['primaryId'] as String?, cur['backupId'] as String?]);
        tx.update(occRef, {
          'status': 'cancelled',
          'cancelReason': reason,
          'cancelledAt': FieldValue.serverTimestamp(),
          'cancelledBy': c.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        tx.delete(respRef(c, occurrenceId, 'primary'));
        tx.delete(respRef(c, occurrenceId, 'backup'));
        book.release(occurrenceId);
        book.write();
      });
      final actorName = actor['displayName'] as String? ?? 'Member';
      await logActivity(
        c,
        groupId: groupId,
        actorName: actorName,
        type: 'event_cancelled',
        message: '$actorName cancelled ${o['title']}',
        occurrenceId: occurrenceId,
        eventId: o['eventId'] as String?,
      );
      await notify(
        c,
        userIds: await groupMemberIds(c, groupId),
        exclude: [c.uid],
        type: 'event_cancelled',
        title: 'Event cancelled',
        body: '"${o['title']}" was cancelled$suffix',
        route: '/occurrence/$occurrenceId',
        groupId: groupId,
        dedupeKey: 'cancel_$occurrenceId',
      );
      return {'ok': true};
    }
    final eventId = vId(data['eventId'], 'eventId');
    final eventRef = c.doc(Col.events, eventId);
    final ev = await eventRef.get();
    if (!ev.exists) throw const BackendError('not-found', 'Event not found.');
    final e = ev.data()!;
    final groupId = e['groupId'] as String;
    final actor = await _requireEditor(groupId, (e['createdBy'] ?? '') as String);
    final future = await c
        .col(Col.occurrences)
        .where('groupId', isEqualTo: groupId)
        .where('eventId', isEqualTo: eventId)
        .where('status', isEqualTo: 'upcoming')
        .get();
    final ids = future.docs.map((d) => d.id).toList();
    // Cancel in chunks so each transaction stays well under the write limits.
    for (var i = 0; i < (ids.isEmpty ? 1 : ids.length); i += 100) {
      final chunk = ids.isEmpty ? <String>[] : ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
      await c.db.runTransaction((tx) async {
        final snaps = <DocumentSnapshot<Json>>[];
        for (final id in chunk) {
          snaps.add(await tx.get(c.doc(Col.occurrences, id)));
        }
        final book = ScheduleBook(c, tx);
        await book.load([
          for (final s in snaps) ...[s.data()?['primaryId'] as String?, s.data()?['backupId'] as String?],
        ]);
        if (i == 0) tx.update(eventRef, {'status': 'cancelled', 'cancelReason': reason, 'updatedAt': FieldValue.serverTimestamp()});
        for (final s in snaps) {
          if (!s.exists || s.data()!['status'] != 'upcoming') continue;
          tx.update(s.reference, {
            'status': 'cancelled',
            'cancelReason': reason,
            'cancelledAt': FieldValue.serverTimestamp(),
            'cancelledBy': c.uid,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          tx.delete(respRef(c, s.id, 'primary'));
          tx.delete(respRef(c, s.id, 'backup'));
          book.release(s.id);
        }
        book.write();
      });
    }
    final actorName = actor['displayName'] as String? ?? 'Member';
    await logActivity(
      c,
      groupId: groupId,
      actorName: actorName,
      type: 'event_cancelled',
      message: '$actorName cancelled the series ${e['title']}',
      eventId: eventId,
    );
    await notify(
      c,
      userIds: await groupMemberIds(c, groupId),
      exclude: [c.uid],
      type: 'event_cancelled',
      title: 'Event series cancelled',
      body: 'All upcoming "${e['title']}" events were cancelled$suffix',
      route: '/groups/$groupId',
      groupId: groupId,
    );
    return {'ok': true, 'cancelled': ids.length};
  }

  Future<Json> deleteEvent(Json data) async {
    final eventId = vId(data['eventId'], 'eventId');
    final eventRef = c.doc(Col.events, eventId);
    final ev = await eventRef.get();
    if (!ev.exists) throw const BackendError('not-found', 'Event not found.');
    final e = ev.data()!;
    final groupId = e['groupId'] as String;
    final m = await requireMember(c, groupId);
    if (!isAdminRole(m['role']) && e['createdBy'] != c.uid) {
      throw const BackendError('permission-denied', 'Only the organiser or an administrator can delete this event.');
    }
    final occ = await c.col(Col.occurrences).where('groupId', isEqualTo: groupId).where('eventId', isEqualTo: eventId).get();
    final holders = <String, Set<String>>{};
    for (final d in occ.docs) {
      for (final u in [d.data()['primaryId'], d.data()['backupId']]) {
        if (u is String) (holders[u] ??= {}).add(d.id);
      }
    }
    final ops = <void Function(WriteBatch)>[];
    // Children first: their delete rules may still look up the occurrence / event.
    for (final col in [Col.tasks, Col.attendance, Col.handovers, Col.reports, Col.feedback, Col.responsibilities, Col.occurrences]) {
      final q = await c.col(col).where('groupId', isEqualTo: groupId).where('eventId', isEqualTo: eventId).get();
      for (final d in q.docs) {
        ops.add((b) => b.delete(d.reference));
      }
    }
    ops.add((b) => b.delete(eventRef));
    await commitInChunks(c.db, ops);
    await releaseFromLocks(c, holders);
    final name = m['displayName'] as String? ?? 'Member';
    await logActivity(c, groupId: groupId, actorName: name, type: 'event_deleted', message: '$name deleted ${e['title']}');
    return {'ok': true};
  }

  /// Keeps ~6 months of occurrences generated for recurring series of [groupId].
  /// A person with a clash on a new occurrence is left off it (status replacement_needed).
  Future<int> extendRecurringSeries(String groupId) async {
    final threshold = Timestamp.fromDate(c.now.add(const Duration(days: horizonDays - 30)));
    final q = await c
        .col(Col.events)
        .where('groupId', isEqualTo: groupId)
        .where('status', isEqualTo: 'active')
        .where('horizonEnd', isLessThan: threshold)
        .limit(20)
        .get();
    var created = 0;
    for (final ev in q.docs) {
      final e = ev.data();
      final rec = recurrenceFromFirestore(e['recurrence']);
      if (!rec.repeats) continue;
      final from = tsDate(e['horizonEnd']);
      final to = c.now.add(const Duration(days: horizonDays));
      final slots = expandOccurrences(
        tsDate(e['startAt']),
        tsDate(e['endAt']),
        (e['timezone'] ?? 'UTC') as String,
        rec,
        from,
        to,
        limit: extendLimit,
      ).where((s) => !s.originalStart.isBefore(from)).toList();
      final newHorizon = slots.length >= extendLimit ? slots.last.originalStart.add(const Duration(milliseconds: 1)) : to;
      String occId(Slot s) => occurrenceIdFor(ev.id, s.originalStart);
      await c.db.runTransaction((tx) async {
        final fresh = await tx.get(ev.reference);
        if (tsMs(fresh.data()?['horizonEnd']) != from.millisecondsSinceEpoch) return; // another member already extended it
        if (slots.isEmpty) {
          tx.update(ev.reference, {'horizonEnd': Timestamp.fromDate(newHorizon)});
          return;
        }
        final group = await tx.get(c.doc(Col.groups, groupId));
        final lead = (jsonOf(group.data()?['settings'])['confirmationLeadHours'] as num?)?.toInt() ?? 24;
        final people = People.of(e);
        final book = ScheduleBook(c, tx);
        await book.load([people.primaryId, people.backupId]);
        final cands = [for (final s in slots) (occ: occId(s), s: s.start.millisecondsSinceEpoch, e: s.end.millisecondsSinceEpoch)];
        final clashP = people.primaryId == null ? <int>{} : book.conflicts(people.primaryId!, cands).map((x) => x['candidateStart'] as int).toSet();
        final clashB = people.backupId == null ? <int>{} : book.conflicts(people.backupId!, cands).map((x) => x['candidateStart'] as int).toSet();
        final base = OccBase(
          eventId: ev.id,
          groupId: groupId,
          groupName: (e['groupName'] ?? '') as String,
          title: (e['title'] ?? '') as String,
          description: (e['description'] ?? '') as String,
          location: (e['location'] ?? '') as String,
          timezone: (e['timezone'] ?? 'UTC') as String,
          isRecurring: true,
          reminderMinutes: (e['reminderMinutes'] is List ? e['reminderMinutes'] as List : const []).whereType<num>().map((n) => n.toInt()).toList(),
          createdBy: (e['createdBy'] ?? '') as String,
        );
        for (final s in slots) {
          final ms = s.start.millisecondsSinceEpoch;
          final p = People(
            primaryId: clashP.contains(ms) ? null : people.primaryId,
            primaryName: clashP.contains(ms) ? null : people.primaryName,
            backupId: clashB.contains(ms) ? null : people.backupId,
            backupName: clashB.contains(ms) ? null : people.backupName,
          );
          final status = p.primaryId != null ? 'awaiting_confirmation' : 'replacement_needed';
          final oid = occId(s);
          tx.set(c.doc(Col.occurrences, oid), occurrenceDoc(c, base, s, p, status, lead));
          writeResponsibilities(c, tx, book, oid, p, base, s.start, s.end, status);
        }
        tx.update(ev.reference, {'horizonEnd': Timestamp.fromDate(newHorizon)});
        book.write();
        created += slots.length;
      });
    }
    return created;
  }
}

/// Propagates an occurrence's title/time to the denormalised RSVP and task copies.
Future<void> syncOccurrenceCopies(
  Ctx c,
  String groupId,
  String occurrenceId, {
  required String title,
  required String location,
  required DateTime start,
  required DateTime end,
}) async {
  try {
    final ops = <void Function(WriteBatch)>[];
    final att = await c.col(Col.attendance).where('groupId', isEqualTo: groupId).where('occurrenceId', isEqualTo: occurrenceId).get();
    for (final d in att.docs) {
      final x = d.data();
      if (x['title'] == title &&
          x['location'] == location &&
          tsMs(x['startAt']) == start.millisecondsSinceEpoch &&
          tsMs(x['endAt']) == end.millisecondsSinceEpoch) {
        continue;
      }
      ops.add((b) => b.update(d.reference, {'title': title, 'location': location, 'startAt': Timestamp.fromDate(start), 'endAt': Timestamp.fromDate(end)}));
    }
    final tasks = await c.col(Col.tasks).where('groupId', isEqualTo: groupId).where('occurrenceId', isEqualTo: occurrenceId).get();
    for (final d in tasks.docs) {
      if (d.data()['eventTitle'] == title && tsMs(d.data()['eventStartAt']) == start.millisecondsSinceEpoch) continue;
      ops.add((b) => b.update(d.reference, {'eventTitle': title, 'eventStartAt': Timestamp.fromDate(start)}));
    }
    if (ops.isNotEmpty) await commitInChunks(c.db, ops);
  } catch (_) {
    // Copies are cosmetic; the occurrence itself is the source of truth.
  }
}

/// Removes lock entries for occurrences that no longer exist (delete cascades).
Future<void> releaseFromLocks(Ctx c, Map<String, Set<String>> occIdsByUser) async {
  for (final entry in occIdsByUser.entries) {
    await c.db.runTransaction((tx) async {
      final ref = c.doc(Col.locks, entry.key);
      final snap = await tx.get(ref);
      final items = jsonOf(snap.data()?['items']);
      final before = items.length;
      items.removeWhere((k, v) => entry.value.contains(jsonOf(v)['occ']));
      if (items.length != before) tx.set(ref, {'items': items, 'updatedAt': FieldValue.serverTimestamp()});
    });
  }
}
