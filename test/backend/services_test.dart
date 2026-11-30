// End-to-end tests of the on-device backend (lib/backend) against an
// in-memory Firestore. They exercise the same transactions the app runs.
// Security rules are tested separately against the emulator (rules-tests/).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/backend/core.dart';
import 'package:gather/backend/gather_backend.dart';
import 'package:gather/backend/maintenance.dart';
import 'package:gather/backend/responsibilities.dart';

const h = Duration(hours: 1);

class World {
  World() : db = FakeFirebaseFirestore();
  final FakeFirebaseFirestore db;
  DateTime clock = DateTime.now();

  Ctx ctx(String uid) => Ctx(db: db, uid: uid, email: '$uid@example.com', emailVerified: true, clock: () => clock);
  GatherBackend as(String uid) => GatherBackend(db, () => ctx(uid));

  Future<void> user(String uid) =>
      db.collection('users').doc(uid).set({'displayName': uid[0].toUpperCase() + uid.substring(1), 'email': '$uid@example.com', 'photoUrl': null});

  /// Group owned by [owner] with the given members (joined by invite code).
  Future<String> group(String owner, List<String> members, {String name = 'Sunday Choir'}) async {
    await user(owner);
    final g = (await as(owner).call('createGroup', {'name': name, 'type': 'choir'}))['groupId'] as String;
    final code = (await as(owner).call('createInviteCode', {'groupId': g}))['code'] as String;
    for (final m in members) {
      await user(m);
      await as(m).call('joinGroupWithCode', {'code': code});
    }
    return g;
  }

  Future<Map<String, dynamic>> occ(String id) async => (await db.collection('eventOccurrences').doc(id).get()).data()!;

  Future<String> event(
    String actor,
    String groupId,
    DateTime start, {
    Duration length = const Duration(hours: 2),
    String? primary,
    String? backup,
    Map<String, dynamic>? recurrence,
    String title = 'Rehearsal',
  }) async {
    final r = await as(actor).call('createEvent', {
      'groupId': groupId,
      'title': title,
      'startAt': start.millisecondsSinceEpoch,
      'endAt': start.add(length).millisecondsSinceEpoch,
      'timezone': 'UTC',
      'primaryId': primary,
      'backupId': backup,
      'recurrence': ?recurrence,
    });
    return r['occurrenceId'] as String;
  }

  Future<List<Map<String, dynamic>>> inbox(String uid) async =>
      (await db.collection('users').doc(uid).collection('notifications').get()).docs.map((d) => d.data()).toList();
}

Matcher conflict() => throwsA(isA<BackendError>().having((e) => e.code, 'code', 'schedule-conflict'));
Matcher denied() => throwsA(isA<BackendError>().having((e) => e.code, 'code', 'permission-denied'));

DateTime at(int days, int hour) {
  final n = DateTime.now().toUtc();
  return DateTime.utc(n.year, n.month, n.day + days, hour);
}

void main() {
  late World w;
  setUp(() => w = World());

  group('groups & invitations', () {
    test('creator is owner; people join by code; member count follows', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final m = await w.db.collection('memberships').doc('${g}_owner').get();
      expect(m.data()!['role'], 'owner');
      expect((await w.db.collection('groups').doc(g).get()).data()!['memberCount'], 3);
      final again = await w.as('ann').call('joinGroupWithCode', {
        'code': (await w.db.collection('invitations').where('groupId', isEqualTo: g).get()).docs.first.id,
      });
      expect(again['alreadyMember'], isTrue);
      expect((await w.inbox('owner')).where((n) => n['type'] == 'group_joined'), hasLength(2));
    });

    test('invalid / expired codes and non-admin invites are refused', () async {
      final g = await w.group('owner', ['ann']);
      await w.user('zed');
      await expectLater(w.as('zed').call('joinGroupWithCode', {'code': 'ZZZZ9999'}), throwsA(isA<BackendError>().having((e) => e.code, 'code', 'not-found')));
      final code = (await w.as('owner').call('createInviteCode', {'groupId': g}))['code'] as String;
      w.clock = w.clock.add(const Duration(days: 8));
      await expectLater(w.as('zed').call('joinGroupWithCode', {'code': code}), throwsA(isA<BackendError>().having((e) => e.code, 'code', 'deadline-exceeded')));
      await expectLater(w.as('ann').call('createInviteCode', {'groupId': g}), denied());
    });

    test('roles: only the owner demotes admins; transfer then leave', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      await w.as('owner').call('setMemberRole', {'groupId': g, 'userId': 'ann', 'role': 'admin'});
      await expectLater(w.as('ann').call('setMemberRole', {'groupId': g, 'userId': 'owner', 'role': 'member'}), denied());
      await expectLater(w.as('owner').call('leaveGroup', {'groupId': g}), throwsA(isA<BackendError>()));
      await w.as('owner').call('transferOwnership', {'groupId': g, 'userId': 'ann'});
      expect((await w.db.collection('groups').doc(g).get()).data()!['ownerId'], 'ann');
      await w.as('owner').call('leaveGroup', {'groupId': g});
      expect((await w.db.collection('memberships').doc('${g}_owner').get()).exists, isFalse);
      expect((await w.db.collection('groups').doc(g).get()).data()!['memberCount'], 2);
    });

    test('email invitations only for the addressed, verified user', () async {
      final g = await w.group('owner', []);
      await w.user('newbie');
      final inv = (await w.as('owner').call('inviteByEmail', {'groupId': g, 'email': 'newbie@example.com'}))['invitationId'] as String;
      expect((await w.inbox('newbie')).single['type'], 'group_invite');
      await w.user('other');
      await expectLater(w.as('other').call('respondToInvite', {'invitationId': inv, 'accept': true}), denied());
      final unverified = GatherBackend(w.db, () => Ctx(db: w.db, uid: 'newbie', email: 'newbie@example.com'));
      await expectLater(unverified.call('respondToInvite', {'invitationId': inv, 'accept': true}), throwsA(isA<BackendError>()));
      final r = await w.as('newbie').call('respondToInvite', {'invitationId': inv, 'accept': true});
      expect(r['joined'], isTrue);
    });

    test('deleting a group removes its data and memberships', () async {
      final g = await w.group('owner', ['ann']);
      await w.event('owner', g, at(3, 10), primary: 'ann');
      await w.as('owner').call('deleteGroup', {'groupId': g});
      for (final c in ['eventOccurrences', 'responsibilities', 'events', 'memberships', 'invitations']) {
        expect((await w.db.collection(c).where('groupId', isEqualTo: g).get()).docs, isEmpty, reason: c);
      }
      final lock = await w.db.collection('userSchedulingLocks').doc('ann').get();
      expect((lock.data()?['items'] as Map?) ?? {}, isEmpty);
    });
  });

  group('cross-group conflict detection', () {
    test('the spec example: family 10-12 vs choir 11-13 for the same person', () async {
      final fam = await w.group('elena', ['mum'], name: 'Family');
      final choir = await w.group('director', ['elena'], name: 'Sunday Choir');
      await w.event('elena', fam, at(5, 10), primary: 'elena', title: 'Family lunch');
      await expectLater(w.event('director', choir, at(5, 11), primary: 'elena'), conflict());
      // back-to-back is fine
      await w.event('director', choir, at(5, 12), primary: 'elena');
    });

    test('the conflict error names the clashing event and group', () async {
      final fam = await w.group('elena', [], name: 'Family');
      await w.event('elena', fam, at(5, 10), primary: 'elena', title: 'Family lunch');
      try {
        await w.event('elena', fam, at(5, 11), primary: 'elena');
        fail('expected a conflict');
      } on BackendError catch (e) {
        expect(e.message, contains('Family lunch'));
        expect(e.conflicts.single['groupName'], 'Family');
      }
      // The lock document itself holds times only — no titles or group names.
      final items = (await w.db.collection('userSchedulingLocks').doc('elena').get()).data()!['items'] as Map;
      for (final it in items.values) {
        expect((it as Map).keys.toSet(), {'s', 'e', 'occ', 'role', 'groupId'});
      }
    });

    test('every occurrence of a recurring series is checked', () async {
      final g = await w.group('owner', ['ann']);
      await w.event('owner', g, at(15, 9), primary: 'ann', title: 'One-off');
      await expectLater(w.event('owner', g, at(1, 9), primary: 'ann', recurrence: {'freq': 'weekly', 'count': 4}), conflict());
      await expectLater(w.event('owner', g, at(1, 9), primary: 'ann', recurrence: {'freq': 'daily', 'count': 20}), conflict());
      await w.event('owner', g, at(1, 9), primary: 'ann', recurrence: {'freq': 'daily', 'count': 10, 'interval': 20});
    });

    test('backups count, and events crossing midnight are handled', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      await w.event('owner', g, at(3, 22), length: const Duration(hours: 4), primary: 'bob', backup: 'ann', title: 'Vigil');
      await expectLater(w.event('owner', g, DateTime.utc(at(4, 0).year, at(4, 0).month, at(4, 0).day, 1), primary: 'ann'), conflict());
    });

    test('assigning and moving re-check conflicts; the lock follows', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final a = await w.event('owner', g, at(6, 10), primary: 'ann');
      final b = await w.event('owner', g, at(6, 14), primary: 'bob');
      await expectLater(w.as('owner').call('assignResponsibility', {'occurrenceId': b, 'role': 'backup', 'userId': 'ann'}), completes);
      await expectLater(
        w.as('owner').call('updateEvent', {
          'scope': 'occurrence',
          'occurrenceId': a,
          'changes': {'startAt': at(6, 13).millisecondsSinceEpoch, 'endAt': at(6, 15).millisecondsSinceEpoch},
        }),
        conflict(),
      );
      final lock = (await w.db.collection('userSchedulingLocks').doc('ann').get()).data()!['items'] as Map;
      expect(lock.keys, containsAll(['${a}_primary', '${b}_backup']));
    });

    test('cancelling frees the person for that slot', () async {
      final g = await w.group('owner', ['ann']);
      final a = await w.event('owner', g, at(6, 10), primary: 'ann');
      await w.as('owner').call('cancelEvent', {'scope': 'occurrence', 'occurrenceId': a, 'reason': 'Rain'});
      await w.event('owner', g, at(6, 10), primary: 'ann');
    });
  });

  group('recurring edits', () {
    test('an occurrence edit becomes an exception; series edits regenerate the rest', () async {
      final g = await w.group('owner', ['ann']);
      final first = await w.event('owner', g, at(2, 18), primary: 'ann', recurrence: {'freq': 'weekly', 'count': 4});
      final eventId = (await w.occ(first))['eventId'] as String;
      await w.as('owner').call('updateEvent', {
        'scope': 'occurrence',
        'occurrenceId': first,
        'changes': {'title': 'Special rehearsal'},
      });
      await w.as('owner').call('updateEvent', {
        'scope': 'series',
        'eventId': eventId,
        'changes': {'title': 'Weekly rehearsal', 'location': 'Hall B'},
      });
      final all = await w.db.collection('eventOccurrences').where('eventId', isEqualTo: eventId).get();
      expect(all.docs, hasLength(4));
      expect(all.docs.where((d) => d.data()['title'] == 'Special rehearsal'), hasLength(1));
      expect(all.docs.where((d) => d.data()['title'] == 'Weekly rehearsal'), hasLength(3));
      await w.as('owner').call('cancelEvent', {'scope': 'series', 'eventId': eventId});
      final cancelled = await w.db.collection('eventOccurrences').where('eventId', isEqualTo: eventId).where('status', isEqualTo: 'cancelled').get();
      expect(cancelled.docs, hasLength(4));
    });

    test('the series is topped up by maintenance (any member\'s app)', () async {
      final g = await w.group('owner', ['ann']);
      final first = await w.event('owner', g, at(1, 7), primary: 'ann', recurrence: {'freq': 'daily'});
      final eventId = (await w.occ(first))['eventId'] as String;
      expect((await w.db.collection('eventOccurrences').where('eventId', isEqualTo: eventId).get()).docs, hasLength(100));
      w.clock = w.clock.add(const Duration(days: 80));
      final created = await Maintenance(w.ctx('ann'))
          .runForGroups([g])
          .then((_) async => (await w.db.collection('eventOccurrences').where('eventId', isEqualTo: eventId).get()).docs.length);
      expect(created, greaterThan(100));
    });
  });

  group('handover, decline, claim and rescue', () {
    test('handover needs acceptance and re-checks conflicts', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final o = await w.event('owner', g, at(4, 10), primary: 'ann');
      await w.event('owner', g, at(4, 11), primary: 'bob', title: 'Clash');
      await expectLater(w.as('ann').call('requestHandover', {'occurrenceId': o, 'role': 'primary', 'toUserId': 'bob'}), conflict());
      final o2 = await w.event('owner', g, at(8, 10), primary: 'ann');
      final hid =
          (await w.as('ann').call('requestHandover', {'occurrenceId': o2, 'role': 'primary', 'toUserId': 'bob', 'reason': 'Travelling'}))['handoverId']
              as String;
      expect((await w.occ(o2))['primaryId'], 'ann');
      await expectLater(w.as('owner').call('respondHandover', {'handoverId': hid, 'accept': true}), denied());
      await w.as('bob').call('respondHandover', {'handoverId': hid, 'accept': true});
      final after = await w.occ(o2);
      expect(after['primaryId'], 'bob');
      expect(after['responsibilityStatus'], 'confirmed');
      expect((await w.inbox('ann')).map((n) => n['type']), contains('handover_accepted'));
    });

    test('rejection keeps the original owner', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final o = await w.event('owner', g, at(4, 10), primary: 'ann');
      final hid = (await w.as('ann').call('requestHandover', {'occurrenceId': o, 'role': 'primary', 'toUserId': 'bob'}))['handoverId'] as String;
      await w.as('bob').call('respondHandover', {'handoverId': hid, 'accept': false, 'note': 'Sorry'});
      expect((await w.occ(o))['primaryId'], 'ann');
    });

    test('rescue: unconfirmed -> request -> at risk -> backup claims -> reassigned', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final o = await w.event('owner', g, at(3, 10), primary: 'ann', backup: 'bob');
      await Maintenance(w.ctx('bob')).runForGroups([g]);
      expect(((await w.occ(o))['rescue'] as Map)['requestSent'], isTrue);
      expect((await w.inbox('ann')).map((n) => n['type']), contains('confirmation_request'));
      // Past the confirmation deadline (24h before the start).
      w.clock = w.clock.add(const Duration(hours: 50));
      await Maintenance(w.ctx('owner')).runForGroups([g]);
      expect((await w.occ(o))['responsibilityStatus'], 'at_risk');
      expect((await w.inbox('bob')).map((n) => n['type']), contains('rescue_alert'));
      // Running the monitor again on another device does not notify twice.
      await Maintenance(w.ctx('ann')).runForGroups([g]);
      expect((await w.inbox('bob')).where((n) => n['type'] == 'rescue_alert'), hasLength(1));
      await w.as('bob').call('claimResponsibility', {'occurrenceId': o});
      final after = await w.occ(o);
      expect(after['primaryId'], 'bob');
      expect(after['responsibilityStatus'], 'reassigned');
    });

    test('decline without a backup -> replacement needed -> admin reassigns', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final o = await w.event('owner', g, at(5, 10), primary: 'ann');
      final r = await w.as('ann').call('declineResponsibility', {'occurrenceId': o, 'reason': 'Sick'});
      expect(r['status'], 'replacement_needed');
      expect((await w.inbox('owner')).map((n) => n['type']), contains('replacement_needed'));
      await w.as('owner').call('assignResponsibility', {'occurrenceId': o, 'role': 'primary', 'userId': 'bob'});
      expect((await w.occ(o))['responsibilityStatus'], 'reassigned');
      await expectLater(w.as('ann').call('assignResponsibility', {'occurrenceId': o, 'role': 'primary', 'userId': 'ann'}), denied());
    });

    test('leaving a group releases future responsibilities', () async {
      final g = await w.group('owner', ['ann']);
      final o = await w.event('owner', g, at(5, 10), primary: 'ann');
      await w.as('ann').call('leaveGroup', {'groupId': g});
      final after = await w.occ(o);
      expect(after['primaryId'], isNull);
      expect(after['responsibilityStatus'], 'replacement_needed');
      final lock = (await w.db.collection('userSchedulingLocks').doc('ann').get()).data()!['items'] as Map;
      expect(lock, isEmpty);
    });

    test('events without a report become missed', () async {
      final g = await w.group('owner', ['ann']);
      final o = await w.event('owner', g, at(1, 10), primary: 'ann');
      w.clock = w.clock.add(const Duration(days: 3));
      await ResponsibilitiesService(w.ctx('ann')).runMissedEventMonitor(g);
      expect((await w.occ(o))['status'], 'missed');
    });
  });

  group('tasks, reports, reliability, availability, announcements', () {
    test('completion report and reliability from records', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final o = await w.event('owner', g, at(1, 10), primary: 'ann');
      await w.db.collection('eventTasks').add({'groupId': g, 'occurrenceId': o, 'title': 'Chairs', 'completed': true});
      await w.db.collection('eventTasks').add({'groupId': g, 'occurrenceId': o, 'title': 'Snacks', 'completed': false});
      await expectLater(w.as('ann').call('completeOccurrence', {'occurrenceId': o, 'summary': 'Went well'}), throwsA(isA<BackendError>()));
      w.clock = w.clock.add(const Duration(days: 1, hours: 23));
      final r = await w.as('ann').call('completeOccurrence', {
        'occurrenceId': o,
        'summary': 'Went well',
        'attendedUserIds': ['ann', 'bob', 'stranger'],
      });
      expect(r['attended'], 2);
      expect(r['completedTasks'], 1);
      expect((await w.occ(o))['status'], 'completed');
      final walkIn = await w.db.collection('eventAttendance').doc('${o}_bob').get();
      expect(walkIn.data()!['walkIn'], isTrue);
      final rel = await w.as('bob').call('getGroupReliability', {'groupId': g, 'days': 30});
      expect(rel['completed'], 1);
      expect(rel['outstandingTasks'], 1);
    });

    test('availability: answers + existing commitments, then finalise into an event', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final s1 = at(10, 10), s2 = at(10, 15);
      await w.event('owner', g, at(10, 9), length: const Duration(hours: 3), primary: 'bob', title: 'Busy');
      final pid =
          (await w.as('owner').call('createAvailabilityProposal', {
                'groupId': g,
                'title': 'Retreat',
                'durationMinutes': 120,
                'timezone': 'UTC',
                'rangeStart': at(10, 0).millisecondsSinceEpoch,
                'rangeEnd': at(11, 0).millisecondsSinceEpoch,
                'slots': [
                  {'start': s1.millisecondsSinceEpoch},
                  {'start': s2.millisecondsSinceEpoch},
                ],
              }))['proposalId']
              as String;
      await w.db.collection('availabilityResponses').doc('${pid}_ann').set({
        'proposalId': pid,
        'groupId': g,
        'userId': 'ann',
        'answers': {'0': 'yes', '1': 'yes'},
      });
      await w.as('ann').backend.availability.recomputeProposal(pid);
      final res = (await w.db.collection('availabilityProposals').doc(pid).get()).data()!['results'] as Map;
      final slots = (res['slots'] as List).cast<Map>();
      expect((slots[0]['members'] as Map)['bob'], 'conflict');
      expect(res['bestSlotIndex'], 1);
      final created = await w.as('owner').call('finalizeAvailabilityProposal', {'proposalId': pid, 'slotIndex': 1});
      expect((await w.occ(created['occurrenceId'] as String))['title'], 'Retreat');
    });

    test('announcements notify targets; receipts update counters; ack reminders once', () async {
      final g = await w.group('owner', ['ann', 'bob']);
      final ref = await w.db.collection('announcements').add({
        'groupId': g,
        'groupName': 'Choir',
        'title': 'Robes',
        'body': 'Bring robes',
        'authorId': 'owner',
        'requireAck': true,
        'audience': 'all',
        'targetUserIds': <String>[],
        'ackReminderSent': false,
        'createdAt': Timestamp.fromDate(w.clock),
      });
      final hooks = w.as('owner').hooks;
      await hooks.afterAnnouncementCreated(ref.id, (await ref.get()).data()!);
      expect((await ref.get()).data()!['targetCount'], 2);
      expect((await w.inbox('ann')).single['type'], 'announcement');
      await w.db.collection('announcementReceipts').doc('${ref.id}_ann').set({
        'announcementId': ref.id,
        'groupId': g,
        'userId': 'ann',
        'seen': true,
        'acknowledged': true,
      });
      await w.as('ann').hooks.afterReceipt(groupId: g, announcementId: ref.id);
      expect((await ref.get()).data()!['ackCount'], 1);
      w.clock = w.clock.add(const Duration(hours: 25));
      await Maintenance(w.ctx('bob')).ackReminders(g);
      await Maintenance(w.ctx('ann')).ackReminders(g);
      expect((await w.inbox('bob')).where((n) => n['type'] == 'ack_reminder'), hasLength(1));
      expect((await w.inbox('ann')).where((n) => n['type'] == 'ack_reminder'), isEmpty);
    });

    test('task deadline alerts are sent once', () async {
      final g = await w.group('owner', ['ann']);
      final o = await w.event('owner', g, at(3, 10), primary: 'owner');
      await w.db.collection('eventTasks').add({
        'groupId': g,
        'occurrenceId': o,
        'title': 'Print',
        'completed': false,
        'assigneeId': 'ann',
        'dueAt': Timestamp.fromDate(w.clock.add(const Duration(hours: 1))),
      });
      final m = Maintenance(w.ctx('owner'));
      expect(await m.taskDeadlines(g), 1);
      expect(await m.taskDeadlines(g), 0);
      w.clock = w.clock.add(const Duration(hours: 2));
      expect(await m.taskDeadlines(g), 1);
      expect((await w.inbox('ann')).map((n) => n['type']), containsAll(['task_due_soon', 'task_overdue']));
    });

    test('lock reconciliation heals a missing entry', () async {
      final g = await w.group('owner', ['ann']);
      final o = await w.event('owner', g, at(4, 10), primary: 'ann');
      await w.db.collection('userSchedulingLocks').doc('ann').set({'items': <String, dynamic>{}});
      await Maintenance(w.ctx('ann')).reconcileMyLock();
      final items = (await w.db.collection('userSchedulingLocks').doc('ann').get()).data()!['items'] as Map;
      expect(items.keys, contains('${o}_primary'));
    });
  });

  test('account deletion removes my data', () async {
    final g = await w.group('owner', ['ann']);
    await w.event('owner', g, at(4, 10), primary: 'ann');
    await w.as('ann').call('deleteAccountData');
    expect((await w.db.collection('users').doc('ann').get()).exists, isFalse);
    expect((await w.db.collection('memberships').doc('${g}_ann').get()).exists, isFalse);
    await expectLater(w.as('owner').call('deleteAccountData'), completes);
  });
}

extension on GatherBackend {
  GatherBackend get backend => this;
}
