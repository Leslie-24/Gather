import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import 'core.dart';
import 'events.dart';
import 'notify.dart';
import 'schedule_book.dart';

/* ------------------------- pure rescue decision rules ------------------------- */

/// How long before a deadline the single reminder goes out.
const reminderBeforeDeadlineMs = 6 * 3600000;

/// Confirmation requests are sent once the event is within this window.
const requestWindowMs = 7 * 86400000;

/// At-risk responsibilities with no claim this close to the start need a replacement.
const replacementNeededWindowMs = 6 * 3600000;

/// Never send the reminder right on the heels of the request.
const minGapAfterRequestMs = 3600000;

enum RescueAction { sendConfirmationRequest, sendConfirmationReminder, markAtRisk, escalate, markReplacementNeeded, notifyReplacementNeeded }

class RescueState {
  const RescueState({
    required this.status,
    required this.responsibilityStatus,
    required this.startAt,
    required this.confirmationDeadline,
    required this.primaryId,
    required this.backupId,
    this.requestSent = false,
    this.reminderSent = false,
    this.escalated = false,
    this.replacementNeededNotified = false,
    this.requestSentAt,
  });
  final String status;
  final String responsibilityStatus;
  final int startAt;
  final int confirmationDeadline;
  final String? primaryId;
  final String? backupId;
  final bool requestSent, reminderSent, escalated, replacementNeededNotified;
  final int? requestSentAt;

  static RescueState of(Json o) {
    final r = jsonOf(o['rescue']);
    return RescueState(
      status: (o['status'] ?? 'upcoming') as String,
      responsibilityStatus: (o['responsibilityStatus'] ?? 'replacement_needed') as String,
      startAt: tsMs(o['startAt']),
      confirmationDeadline: o['confirmationDeadline'] == null ? tsMs(o['startAt']) : tsMs(o['confirmationDeadline']),
      primaryId: o['primaryId'] as String?,
      backupId: o['backupId'] as String?,
      requestSent: r['requestSent'] == true,
      reminderSent: r['reminderSent'] == true,
      escalated: r['escalated'] == true,
      replacementNeededNotified: r['replacementNeededNotified'] == true,
      requestSentAt: (r['requestSentAt'] as num?)?.toInt(),
    );
  }
}

List<RescueAction> decideRescueActions(RescueState s, int now) {
  final actions = <RescueAction>[];
  if (s.status != 'upcoming' || s.startAt <= now) return actions;
  final untilStart = s.startAt - now;
  var rs = s.responsibilityStatus;

  if (rs == 'awaiting_confirmation' && s.primaryId != null) {
    if (now >= s.confirmationDeadline) {
      actions.add(RescueAction.markAtRisk);
      rs = 'at_risk';
    } else if (!s.requestSent && untilStart <= requestWindowMs) {
      actions.add(RescueAction.sendConfirmationRequest);
    } else if (s.requestSent &&
        !s.reminderSent &&
        now >= s.confirmationDeadline - reminderBeforeDeadlineMs &&
        now - (s.requestSentAt ?? 0) >= minGapAfterRequestMs) {
      actions.add(RescueAction.sendConfirmationReminder);
    }
  }
  if (rs == 'at_risk') {
    if (!s.escalated) actions.add(RescueAction.escalate);
    if (untilStart <= replacementNeededWindowMs || s.backupId == null) {
      actions.add(RescueAction.markReplacementNeeded);
      rs = 'replacement_needed';
    }
  }
  if (rs == 'replacement_needed' && !s.replacementNeededNotified) actions.add(RescueAction.notifyReplacementNeeded);
  return actions;
}

bool isLastMinute(int startAt, int now) => startAt - now < 24 * 3600000;

/* ------------------------------------------------------------------------- */

class ResponsibilitiesService {
  ResponsibilitiesService(this.c);
  final Ctx c;

  DocumentReference<Json> _occ(String id) => c.doc(Col.occurrences, id);

  Future<Json> _pre(String occurrenceId) async {
    final s = await _occ(occurrenceId).get();
    if (!s.exists) throw const BackendError('not-found', 'Event not found.');
    return s.data()!;
  }

  Future<Json> assign(Json data) async {
    final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
    final role = vOneOf(data['role'], 'role', ['primary', 'backup']);
    final userId = data['userId'] == null ? null : vId(data['userId'], 'userId');
    final pre = await _pre(occurrenceId);
    final actor = await requireMember(c, pre['groupId'] as String);
    if (!isAdminRole(actor['role']) && pre['createdBy'] != c.uid) {
      throw const BackendError('permission-denied', 'Only the organiser or an administrator can assign responsibilities.');
    }
    final res = await c.db.runTransaction((tx) async {
      final o = (await tx.get(_occ(occurrenceId))).data()!;
      if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'Only upcoming events can be reassigned.');
      final cur = People.of(o);
      final nextPrimary = role == 'primary' ? userId : (cur.primaryId == userId ? null : cur.primaryId);
      final nextBackup = role == 'backup' ? userId : (cur.backupId == userId ? null : cur.backupId);
      final people = await resolvePeople(c, tx, o['groupId'] as String, nextPrimary, nextBackup);
      final book = ScheduleBook(c, tx);
      await book.load([cur.primaryId, cur.backupId, people.primaryId, people.backupId]);
      if (userId != null) {
        final name = (role == 'primary' ? people.primaryName : people.backupName) ?? 'This member';
        book.check(userId, name, [(occ: occurrenceId, s: tsMs(o['startAt']), e: tsMs(o['endAt']))], ignoreOcc: {occurrenceId});
      }
      final upd = <String, dynamic>{...people.toMap(), 'updatedAt': FieldValue.serverTimestamp()};
      var status = (o['responsibilityStatus'] ?? 'replacement_needed') as String;
      final primaryChanged = role == 'primary' && cur.primaryId != people.primaryId;
      var lastMinute = false;
      if (primaryChanged) {
        final inRescue = status == 'at_risk' || status == 'replacement_needed';
        if (people.primaryId == null) {
          status = 'replacement_needed';
        } else if (inRescue) {
          status = 'reassigned';
        } else {
          status = initialStatus(people.primaryId, c.uid);
        }
        upd['responsibilityStatus'] = status;
        upd['rescue'] = status == 'reassigned' ? {...freshRescue(), 'requestSent': true, 'reminderSent': true} : freshRescue();
        upd['confirmedAt'] = status == 'confirmed' || status == 'reassigned' ? FieldValue.serverTimestamp() : null;
        upd['confirmedOnTime'] = status == 'confirmed' ? true : (status == 'reassigned' ? false : null);
        upd['reassignedFrom'] = cur.primaryId;
        lastMinute = cur.primaryId != null && isLastMinute(tsMs(o['startAt']), c.nowMs);
        if (lastMinute) upd['lastMinuteReplacements'] = FieldValue.increment(1);
      }
      writeResponsibilities(c, tx, book, occurrenceId, people, OccBase.ofOccurrence(o), tsDate(o['startAt']), tsDate(o['endAt']), status);
      tx.update(_occ(occurrenceId), upd);
      book.write();
      return (o: o, people: people, previous: role == 'primary' ? cur.primaryId : cur.backupId, lastMinute: lastMinute);
    });
    final actorName = actor['displayName'] as String? ?? 'Member';
    final o = res.o;
    if (userId != null && userId != c.uid) {
      await notify(
        c,
        userIds: [userId],
        type: 'responsibility_assigned',
        title: role == 'primary' ? "You're responsible for an event" : "You're a backup",
        body: '$actorName assigned you as ${role == 'primary' ? 'lead' : 'backup'} for "${o['title']}" (${o['groupName']}).',
        route: '/occurrence/$occurrenceId',
        groupId: o['groupId'] as String,
      );
    }
    if (res.previous != null && res.previous != userId && res.previous != c.uid) {
      await notify(
        c,
        userIds: [res.previous],
        type: 'responsibility_reassigned',
        title: 'Responsibility reassigned',
        body: 'You are no longer the ${role == 'primary' ? 'lead' : 'backup'} for "${o['title']}".',
        route: '/occurrence/$occurrenceId',
        groupId: o['groupId'] as String,
      );
    }
    final who = role == 'primary' ? res.people.primaryName : res.people.backupName;
    await logActivity(
      c,
      groupId: o['groupId'] as String,
      actorName: actorName,
      type: 'responsibility_assigned',
      message: userId != null ? '$actorName assigned $who as $role for ${o['title']}' : '$actorName cleared the $role for ${o['title']}',
      occurrenceId: occurrenceId,
      eventId: o['eventId'] as String?,
      meta: {'role': role, 'from': res.previous, 'to': userId, 'lastMinute': res.lastMinute},
    );
    return {'ok': true};
  }

  Future<Json> confirm(Json data) async {
    final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
    final res = await c.db.runTransaction((tx) async {
      final snap = await tx.get(_occ(occurrenceId));
      if (!snap.exists) throw const BackendError('not-found', 'Event not found.');
      final o = snap.data()!;
      if (o['primaryId'] != c.uid) throw const BackendError('permission-denied', 'Only the responsible member can confirm.');
      if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'This event is no longer upcoming.');
      if (o['responsibilityStatus'] == 'confirmed') return (o: o, already: true);
      final onTime = c.nowMs <= tsMs(o['confirmationDeadline'] ?? o['startAt']);
      tx.update(_occ(occurrenceId), {
        'responsibilityStatus': 'confirmed',
        'confirmedAt': FieldValue.serverTimestamp(),
        'confirmedOnTime': onTime,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      tx.set(respRef(c, occurrenceId, 'primary'), {'status': 'confirmed'}, SetOptions(merge: true));
      return (o: o, already: false);
    });
    if (!res.already) {
      final name = res.o['primaryName'] as String? ?? 'Member';
      await logActivity(
        c,
        groupId: res.o['groupId'] as String,
        actorName: name,
        type: 'responsibility_confirmed',
        message: '$name confirmed ${res.o['title']}',
        occurrenceId: occurrenceId,
        eventId: res.o['eventId'] as String?,
      );
    }
    return {'ok': true};
  }

  Future<Json> decline(Json data) async {
    final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
    final reason = vStr(data['reason'], 'Reason', optional: true, max: 300);
    final res = await c.db.runTransaction((tx) async {
      final snap = await tx.get(_occ(occurrenceId));
      if (!snap.exists) throw const BackendError('not-found', 'Event not found.');
      final o = snap.data()!;
      if (o['primaryId'] != c.uid) throw const BackendError('permission-denied', 'Only the responsible member can decline.');
      if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'This event is no longer upcoming.');
      final status = o['backupId'] != null ? 'at_risk' : 'replacement_needed';
      tx.update(_occ(occurrenceId), {
        'responsibilityStatus': status,
        'declineReason': reason,
        'confirmedAt': null,
        'rescue.escalated': false,
        'rescue.replacementNeededNotified': false,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      tx.set(respRef(c, occurrenceId, 'primary'), {'status': status}, SetOptions(merge: true));
      return (o: o, status: status);
    });
    final name = res.o['primaryName'] as String? ?? 'Member';
    await logActivity(
      c,
      groupId: res.o['groupId'] as String,
      actorName: name,
      type: 'responsibility_declined',
      message: '$name can no longer lead ${res.o['title']}${reason.isEmpty ? '' : ': $reason'}',
      occurrenceId: occurrenceId,
      eventId: res.o['eventId'] as String?,
    );
    // Start the rescue workflow immediately so people hear about it now.
    await processOccurrenceRescue(occurrenceId);
    return {'ok': true, 'status': res.status};
  }

  Future<Json> claim(Json data) async {
    final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
    final pre = await _pre(occurrenceId);
    final member = await requireMember(c, pre['groupId'] as String);
    final res = await c.db.runTransaction((tx) async {
      final o = (await tx.get(_occ(occurrenceId))).data()!;
      if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'This event is no longer upcoming.');
      final rs = o['responsibilityStatus'] as String?;
      final isBackup = o['backupId'] == c.uid;
      final open = rs == 'replacement_needed' || (rs == 'at_risk' && (isBackup || isAdminRole(member['role'])));
      if (!open) {
        throw BackendError(
          'failed-precondition',
          rs == 'at_risk' ? 'Only the designated backup can claim this right now.' : 'This responsibility is not open for claiming.',
        );
      }
      if (o['primaryId'] == c.uid) throw const BackendError('failed-precondition', 'You are already responsible.');
      final book = ScheduleBook(c, tx);
      await book.load([c.uid, o['primaryId'] as String?, o['backupId'] as String?]);
      book.check(c.uid, 'You', [(occ: occurrenceId, s: tsMs(o['startAt']), e: tsMs(o['endAt']))], ignoreOcc: {occurrenceId});
      final people = People(
        primaryId: c.uid,
        primaryName: member['displayName'] as String?,
        backupId: isBackup ? null : o['backupId'] as String?,
        backupName: isBackup ? null : o['backupName'] as String?,
      );
      final lastMinute = isLastMinute(tsMs(o['startAt']), c.nowMs);
      writeResponsibilities(c, tx, book, occurrenceId, people, OccBase.ofOccurrence(o), tsDate(o['startAt']), tsDate(o['endAt']), 'reassigned');
      tx.update(_occ(occurrenceId), {
        ...people.toMap(),
        'responsibilityStatus': 'reassigned',
        'reassignedFrom': o['primaryId'],
        'confirmedAt': FieldValue.serverTimestamp(),
        'confirmedOnTime': false,
        'rescue': {...freshRescue(), 'requestSent': true, 'reminderSent': true},
        'lastMinuteReplacements': FieldValue.increment(lastMinute ? 1 : 0),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      book.write();
      return (o: o, lastMinute: lastMinute);
    });
    final name = member['displayName'] as String? ?? 'Member';
    final o = res.o;
    await logActivity(
      c,
      groupId: o['groupId'] as String,
      actorName: name,
      type: 'responsibility_claimed',
      message: '$name stepped in to lead ${o['title']}',
      occurrenceId: occurrenceId,
      eventId: o['eventId'] as String?,
      meta: {'from': o['primaryId'], 'to': c.uid, 'lastMinute': res.lastMinute},
    );
    await notify(
      c,
      userIds: [o['primaryId'] as String?, ...await groupAdminIds(c, o['groupId'] as String)],
      exclude: [c.uid],
      type: 'responsibility_reassigned',
      title: 'Responsibility rescued',
      body: '$name is now leading "${o['title']}".',
      route: '/occurrence/$occurrenceId',
      groupId: o['groupId'] as String,
      dedupeKey: 'claimed_${occurrenceId}_${c.uid}',
    );
    return {'ok': true};
  }

  /* ------------------------------ handovers ------------------------------ */

  Future<Json> requestHandover(Json data) async {
    final occurrenceId = vId(data['occurrenceId'], 'occurrenceId');
    final role = vOneOf(data['role'], 'role', ['primary', 'backup'], 'primary');
    final toUserId = vId(data['toUserId'], 'toUserId');
    final reason = vStr(data['reason'], 'Reason', optional: true, max: 300);
    if (toUserId == c.uid) throw const BackendError('invalid-argument', 'Choose another member.');
    final o = await _pre(occurrenceId);
    if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'This event is no longer upcoming.');
    final holder = role == 'primary' ? o['primaryId'] : o['backupId'];
    if (holder != c.uid) throw const BackendError('permission-denied', 'You can only hand over a responsibility you hold.');
    final groupId = o['groupId'] as String;
    final from = await requireMember(c, groupId);
    final to = await getMembership(c, groupId, toUserId);
    if (to == null) throw const BackendError('failed-precondition', 'The replacement must be a member of the group.');
    final pending = await c
        .col(Col.handovers)
        .where('groupId', isEqualTo: groupId)
        .where('occurrenceId', isEqualTo: occurrenceId)
        .where('role', isEqualTo: role)
        .where('status', isEqualTo: 'pending')
        .limit(1)
        .get();
    if (pending.docs.isNotEmpty) throw const BackendError('already-exists', 'A handover request is already pending for this responsibility.');

    // Early, non-binding check for immediate feedback; the binding one runs on acceptance.
    final lock = await c.doc(Col.locks, toUserId).get();
    final s = tsMs(o['startAt']), e = tsMs(o['endAt']);
    final clashes = <Json>[];
    for (final v in jsonOf(lock.data()?['items']).values) {
      final it = jsonOf(v);
      if (it['occ'] == occurrenceId) continue;
      final is_ = (it['s'] as num).toInt(), ie = (it['e'] as num).toInt();
      if (is_ < e && s < ie) clashes.add({...it, 'occurrenceId': it['occ'], 'startAt': is_, 'endAt': ie});
    }
    if (clashes.isNotEmpty) throw conflictError(clashes, to['displayName'] as String? ?? 'This member');

    final ref = c.col(Col.handovers).doc();
    final otherHolder = role == 'primary' ? o['backupId'] : o['primaryId'];
    final batch = c.db.batch();
    batch.set(ref, {
      'occurrenceId': occurrenceId,
      'eventId': o['eventId'],
      'groupId': groupId,
      'groupName': o['groupName'],
      'eventTitle': o['title'],
      'startAt': o['startAt'],
      'endAt': o['endAt'],
      'role': role,
      'fromUserId': c.uid,
      'fromName': from['displayName'],
      'fromPhotoUrl': from['photoUrl'],
      'toUserId': toUserId,
      'toName': to['displayName'],
      'reason': reason,
      'status': 'pending',
      'swapsWithOtherRole': otherHolder == toUserId,
      'createdAt': FieldValue.serverTimestamp(),
      'respondedAt': null,
      'responseNote': '',
    });
    batch.update(_occ(occurrenceId), {'pendingHandoverId': ref.id, 'updatedAt': FieldValue.serverTimestamp()});
    await batch.commit();
    final fromName = from['displayName'] as String? ?? 'Member';
    await notify(
      c,
      userIds: [toUserId],
      type: 'handover_request',
      title: 'Transfer request',
      body: '$fromName asked you to take over as ${role == 'primary' ? 'lead' : 'backup'} for "${o['title']}" (${o['groupName']}).',
      route: '/handover/${ref.id}',
      groupId: groupId,
      dedupeKey: 'handover_${ref.id}',
    );
    await logActivity(
      c,
      groupId: groupId,
      actorName: fromName,
      type: 'handover_requested',
      message: '$fromName requested a handover of ${o['title']} to ${to['displayName']}',
      occurrenceId: occurrenceId,
      eventId: o['eventId'] as String?,
    );
    return {'handoverId': ref.id};
  }

  Future<Json> respondHandover(Json data) async {
    final handoverId = vId(data['handoverId'], 'handoverId');
    final accept = data['accept'] == true;
    final note = vStr(data['note'], 'Note', optional: true, max: 300);
    final hRef = c.doc(Col.handovers, handoverId);
    final res = await c.db.runTransaction((tx) async {
      final hs = await tx.get(hRef);
      if (!hs.exists) throw const BackendError('not-found', 'Handover request not found.');
      final h = hs.data()!;
      if (h['toUserId'] != c.uid) throw const BackendError('permission-denied', 'This request was sent to someone else.');
      if (h['status'] != 'pending') throw BackendError('failed-precondition', 'This request was already ${h['status']}.');
      final occRef = _occ(h['occurrenceId'] as String);
      final os = await tx.get(occRef);
      if (!os.exists) throw const BackendError('not-found', 'Event no longer exists.');
      final o = os.data()!;
      if (!accept) {
        tx.update(hRef, {'status': 'rejected', 'respondedAt': FieldValue.serverTimestamp(), 'responseNote': note});
        tx.update(occRef, {'pendingHandoverId': null});
        return (h: h, accepted: false, lastMinute: false);
      }
      if (o['status'] != 'upcoming') throw const BackendError('failed-precondition', 'This event is no longer upcoming.');
      final role = h['role'] as String;
      final holder = role == 'primary' ? o['primaryId'] : o['backupId'];
      if (holder != h['fromUserId']) {
        tx.update(hRef, {'status': 'expired', 'respondedAt': FieldValue.serverTimestamp()});
        tx.update(occRef, {'pendingHandoverId': null});
        return (h: h, accepted: false, lastMinute: false);
      }
      final mem = await tx.get(c.doc(Col.memberships, membershipId(o['groupId'] as String, c.uid)));
      if (!mem.exists) throw const BackendError('permission-denied', 'You are no longer a member of this group.');
      final book = ScheduleBook(c, tx);
      await book.load([c.uid, o['primaryId'] as String?, o['backupId'] as String?]);
      // Binding conflict check, serialized by the lock documents.
      book.check(c.uid, 'You', [(occ: occRef.id, s: tsMs(o['startAt']), e: tsMs(o['endAt']))], ignoreOcc: {occRef.id});
      final name = mem.data()!['displayName'] as String?;
      final people = People.of(o);
      if (role == 'primary') {
        people.primaryId = c.uid;
        people.primaryName = name;
        if (people.backupId == c.uid) {
          people.backupId = null;
          people.backupName = null;
        }
      } else {
        people.backupId = c.uid;
        people.backupName = name;
      }
      final lastMinute = isLastMinute(tsMs(o['startAt']), c.nowMs);
      final upd = <String, dynamic>{...people.toMap(), 'pendingHandoverId': null, 'updatedAt': FieldValue.serverTimestamp()};
      var status = (o['responsibilityStatus'] ?? 'awaiting_confirmation') as String;
      if (role == 'primary') {
        status = 'confirmed';
        upd['responsibilityStatus'] = status;
        upd['confirmedAt'] = FieldValue.serverTimestamp();
        upd['confirmedOnTime'] = c.nowMs <= tsMs(o['confirmationDeadline'] ?? o['startAt']);
        upd['rescue'] = {...freshRescue(), 'requestSent': true, 'reminderSent': true};
        if (lastMinute) upd['lastMinuteReplacements'] = FieldValue.increment(1);
      }
      writeResponsibilities(c, tx, book, occRef.id, people, OccBase.ofOccurrence(o), tsDate(o['startAt']), tsDate(o['endAt']), status);
      tx.update(occRef, upd);
      tx.update(hRef, {'status': 'accepted', 'respondedAt': FieldValue.serverTimestamp(), 'responseNote': note});
      book.write();
      return (h: h, accepted: true, lastMinute: lastMinute);
    });
    final h = res.h;
    await notify(
      c,
      userIds: [h['fromUserId'] as String?],
      type: res.accepted ? 'handover_accepted' : 'handover_rejected',
      title: res.accepted ? 'Handover accepted' : 'Handover declined',
      body: res.accepted
          ? '${h['toName']} accepted responsibility for "${h['eventTitle']}".'
          : '${h['toName']} declined to take over "${h['eventTitle']}"${note.isEmpty ? '.' : ': $note'} You are still responsible.',
      route: '/occurrence/${h['occurrenceId']}',
      groupId: h['groupId'] as String?,
      dedupeKey: 'handover_resp_$handoverId',
    );
    if (res.accepted) {
      await notify(
        c,
        userIds: await groupAdminIds(c, h['groupId'] as String),
        exclude: [c.uid, h['fromUserId'] as String?],
        type: 'handover_accepted',
        title: 'Responsibility handed over',
        body: '${h['toName']} replaced ${h['fromName']} for "${h['eventTitle']}".',
        route: '/occurrence/${h['occurrenceId']}',
        groupId: h['groupId'] as String?,
        dedupeKey: 'handover_admin_$handoverId',
      );
    }
    await logActivity(
      c,
      groupId: h['groupId'] as String,
      actorName: (h['toName'] ?? 'Member') as String,
      type: res.accepted ? 'handover_accepted' : 'handover_rejected',
      message: res.accepted
          ? '${h['toName']} took over ${h['eventTitle']} from ${h['fromName']}'
          : '${h['toName']} declined the handover of ${h['eventTitle']}',
      occurrenceId: h['occurrenceId'] as String?,
      eventId: h['eventId'] as String?,
      meta: {'role': h['role'], 'from': h['fromUserId'], 'to': h['toUserId'], 'lastMinute': res.lastMinute, 'handoverId': handoverId},
    );
    return {'ok': true, 'accepted': res.accepted};
  }

  Future<Json> cancelHandover(Json data) async {
    final handoverId = vId(data['handoverId'], 'handoverId');
    final ref = c.doc(Col.handovers, handoverId);
    await c.db.runTransaction((tx) async {
      final h = await tx.get(ref);
      if (!h.exists) throw const BackendError('not-found', 'Handover request not found.');
      if (h.data()!['fromUserId'] != c.uid) throw const BackendError('permission-denied', 'Only the requester can cancel.');
      if (h.data()!['status'] != 'pending') throw const BackendError('failed-precondition', 'This request is no longer pending.');
      tx.update(ref, {'status': 'cancelled', 'respondedAt': FieldValue.serverTimestamp()});
      tx.update(_occ(h.data()!['occurrenceId'] as String), {'pendingHandoverId': null});
    });
    return {'ok': true};
  }

  /* ------------------------- automatic rescue monitor ------------------------- */

  /// Applies the rescue actions due for one occurrence. The state flags are
  /// claimed in a transaction BEFORE notifications go out, so two members'
  /// devices running the monitor at once never double-notify.
  Future<List<RescueAction>> processOccurrenceRescue(String occurrenceId) async {
    final ref = _occ(occurrenceId);
    final now = c.nowMs;
    final claimed = await c.db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return null;
      final o = snap.data()!;
      final actions = decideRescueActions(RescueState.of(o), now);
      if (actions.isEmpty) return null;
      final upd = <String, dynamic>{};
      for (final a in actions) {
        switch (a) {
          case RescueAction.sendConfirmationRequest:
            upd['rescue.requestSent'] = true;
            upd['rescue.requestSentAt'] = now;
          case RescueAction.sendConfirmationReminder:
            upd['rescue.reminderSent'] = true;
          case RescueAction.markAtRisk:
            upd['responsibilityStatus'] = 'at_risk';
          case RescueAction.escalate:
            upd['rescue.escalated'] = true;
          case RescueAction.markReplacementNeeded:
            upd['responsibilityStatus'] = 'replacement_needed';
          case RescueAction.notifyReplacementNeeded:
            upd['rescue.replacementNeededNotified'] = true;
        }
      }
      upd['updatedAt'] = FieldValue.serverTimestamp();
      tx.update(ref, upd);
      if (upd['responsibilityStatus'] is String && o['primaryId'] != null) {
        tx.set(respRef(c, occurrenceId, 'primary'), {'status': upd['responsibilityStatus']}, SetOptions(merge: true));
      }
      return (o: o, actions: actions);
    });
    if (claimed == null) return const [];
    final o = claimed.o;
    final groupId = o['groupId'] as String;
    final route = '/occurrence/$occurrenceId';
    final when = DateFormat('EEE h:mm a').format(tsDate(o['startAt']));
    final primaryId = o['primaryId'] as String?;
    final backupId = o['backupId'] as String?;
    for (final a in claimed.actions) {
      switch (a) {
        case RescueAction.sendConfirmationRequest:
          await notify(
            c,
            userIds: [primaryId],
            type: 'confirmation_request',
            title: 'Please confirm your responsibility',
            body: 'Can you still lead "${o['title']}" (${o['groupName']}) on $when? Tap to confirm or hand over.',
            route: route,
            groupId: groupId,
            dedupeKey: 'confreq_${occurrenceId}_$primaryId',
          );
        case RescueAction.sendConfirmationReminder:
          await notify(
            c,
            userIds: [primaryId],
            type: 'confirmation_reminder',
            title: 'Confirmation needed soon',
            body: '"${o['title']}" will be marked at risk if you don\'t confirm before the deadline.',
            route: route,
            groupId: groupId,
            dedupeKey: 'confrem_${occurrenceId}_$primaryId',
          );
        case RescueAction.escalate:
          await notify(
            c,
            userIds: await groupAdminIds(c, groupId),
            exclude: [primaryId],
            type: 'rescue_alert',
            title: 'Responsibility at risk',
            body:
                "${o['primaryName'] ?? 'The lead'} hasn't confirmed \"${o['title']}\" ($when).${o['backupName'] != null ? ' Backup: ${o['backupName']}.' : ' No backup assigned.'}",
            route: route,
            groupId: groupId,
            dedupeKey: 'escalate_admin_${occurrenceId}_$primaryId',
          );
          if (backupId != null) {
            await notify(
              c,
              userIds: [backupId],
              type: 'rescue_alert',
              title: 'You may need to step in',
              body: '"${o['title']}" is unconfirmed. Tap to claim the lead role.',
              route: route,
              groupId: groupId,
              dedupeKey: 'escalate_backup_${occurrenceId}_$backupId',
            );
          }
        case RescueAction.notifyReplacementNeeded:
          await notify(
            c,
            userIds: [...await groupAdminIds(c, groupId), backupId],
            exclude: [primaryId],
            type: 'replacement_needed',
            title: 'Replacement needed',
            body: '"${o['title']}" ($when) has no confirmed lead. Assign someone or claim it.',
            route: route,
            groupId: groupId,
            dedupeKey: 'replneeded_${occurrenceId}_${tsMs(o['startAt'])}',
          );
        case RescueAction.markAtRisk:
        case RescueAction.markReplacementNeeded:
          break;
      }
    }
    return claimed.actions;
  }

  /// Rescue checks for every upcoming occurrence of a group in the next 8 days.
  Future<int> runRescueMonitor(String groupId) async {
    final now = c.nowMs;
    final q = await c
        .col(Col.occurrences)
        .where('groupId', isEqualTo: groupId)
        .where('status', isEqualTo: 'upcoming')
        .where('startAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(now))
        .where('startAt', isLessThanOrEqualTo: Timestamp.fromMillisecondsSinceEpoch(now + 8 * 86400000))
        .get();
    var acted = 0;
    for (final d in q.docs) {
      if (decideRescueActions(RescueState.of(d.data()), now).isEmpty) continue;
      await processOccurrenceRescue(d.id);
      acted++;
    }
    return acted;
  }

  /// An upcoming occurrence that ended 12h+ ago without a report becomes "missed".
  Future<int> runMissedEventMonitor(String groupId) async {
    final q = await c
        .col(Col.occurrences)
        .where('groupId', isEqualTo: groupId)
        .where('status', isEqualTo: 'upcoming')
        .where('endAt', isLessThan: Timestamp.fromMillisecondsSinceEpoch(c.nowMs - 12 * 3600000))
        .limit(50)
        .get();
    var marked = 0;
    for (final d in q.docs) {
      final ok = await c.db.runTransaction((tx) async {
        final s = await tx.get(d.reference);
        if (s.data()?['status'] != 'upcoming') return false;
        // All reads before any write.
        final resp = [
          for (final role in ['primary', 'backup']) await tx.get(respRef(c, d.id, role)),
        ];
        tx.update(d.reference, {'status': 'missed', 'missedAt': FieldValue.serverTimestamp()});
        for (final rs in resp) {
          if (rs.exists) tx.update(rs.reference, {'active': false});
        }
        return true;
      });
      if (!ok) continue;
      marked++;
      final o = d.data();
      await notify(
        c,
        userIds: [o['primaryId'] as String?, ...await groupAdminIds(c, groupId)],
        type: 'event_missed',
        title: 'Event report missing',
        body: 'No completion report was filed for "${o['title']}". It has been marked as missed — you can still file a late report.',
        route: '/occurrence/${d.id}',
        groupId: groupId,
        dedupeKey: 'missed_${d.id}',
      );
    }
    return marked;
  }
}
