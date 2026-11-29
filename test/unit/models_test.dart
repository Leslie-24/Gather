import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/features/announcements/domain/announcement.dart';
import 'package:gather/features/availability/domain/availability_models.dart';
import 'package:gather/features/events/domain/event_models.dart';
import 'package:gather/features/groups/domain/group_models.dart';
import 'package:gather/features/reports/domain/reliability.dart';

void main() {
  late FakeFirebaseFirestore db;
  setUp(() => db = FakeFirebaseFirestore());

  test('Occurrence.fromDoc parses server fields', () async {
    final start = DateTime(2026, 12, 6, 10);
    await db.collection('eventOccurrences').doc('o1').set({
      'eventId': 'e1',
      'groupId': 'g1',
      'groupName': 'Choir',
      'title': 'Rehearsal',
      'startAt': Timestamp.fromDate(start),
      'endAt': Timestamp.fromDate(start.add(const Duration(hours: 2))),
      'status': 'upcoming',
      'responsibilityStatus': 'at_risk',
      'primaryId': 'u1',
      'taskCount': 4,
      'completedTaskCount': 1,
      'reminderMinutes': [60, 1440],
    });
    final o = Occurrence.fromDoc(await db.collection('eventOccurrences').doc('o1').get());
    expect(o.responsibilityStatus, ResponsibilityStatus.atRisk);
    expect(o.responsibilityStatus.needsAttention, isTrue);
    expect(o.taskProgress, 0.25);
    expect(o.isResponsible('u1'), isTrue);
    expect(o.reminderMinutes, [60, 1440]);
    expect(o.span.duration, const Duration(hours: 2));
  });

  test('Group / Membership enums tolerate unknown values', () async {
    await db.collection('groups').doc('g').set({
      'name': 'X',
      'type': 'weird',
      'settings': {'confirmationLeadHours': 12},
    });
    final g = Group.fromDoc(await db.collection('groups').doc('g').get());
    expect(g.type, GroupType.other);
    expect(g.settings.confirmationLeadHours, 12);
    expect(g.settings.membersCanCreateEvents, isTrue);
    expect(MemberRole.parse('admin').isAdmin, isTrue);
    expect(MemberRole.parse(null), MemberRole.member);
  });

  test('Availability results and weekly windows', () async {
    await db.collection('memberAvailability').doc('u').set({
      'timezone': 'Africa/Kigali',
      'windows': {
        '1': [
          {'start': '09:00', 'end': '12:00'},
        ],
      },
    });
    final w = WeeklyAvailability.fromDoc(await db.collection('memberAvailability').doc('u').get(), 'UTC');
    expect(w.timezone, 'Africa/Kigali');
    expect(w.windows[1]!.single.endMinutes, 720);
    expect(w.windows[2], isEmpty);
    expect(w.toMap()['windows']['1'], hasLength(1));

    final r = AvailabilityResults.fromMap({
      'totalMembers': 3,
      'responded': 2,
      'bestSlotIndex': 1,
      'slots': [
        {
          'index': 0,
          'start': 1,
          'end': 2,
          'available': 1,
          'score': 1.3,
          'members': {'a': 'yes'},
        },
      ],
      'suggestions': [
        {
          'start': 10,
          'end': 20,
          'available': 3,
          'total': 3,
          'availableUserIds': ['a', 'b', 'c'],
        },
      ],
      'memberNames': {'a': 'Ann'},
    })!;
    expect(r.bestSlotIndex, 1);
    expect(r.slots.single.members['a'], 'yes');
    expect(r.suggestions.single.userIds, hasLength(3));
  });

  test('receiptStatuses classifies acknowledged / seen / not seen for targets only', () {
    const a = Announcement(
      id: 'a',
      groupId: 'g',
      groupName: 'G',
      title: 't',
      body: 'b',
      authorId: 'admin',
      authorName: 'Admin',
      requireAck: true,
      audience: 'all',
      targetUserIds: [],
      pinned: false,
      seenCount: 0,
      ackCount: 0,
      targetCount: 3,
    );
    final rows = receiptStatuses(
      a,
      const [(userId: 'admin', name: 'Admin'), (userId: 'u1', name: 'Ann'), (userId: 'u2', name: 'Bo'), (userId: 'u3', name: 'Cy')],
      const [
        AnnouncementReceipt(userId: 'u1', displayName: 'Ann', seen: true, acknowledged: true),
        AnnouncementReceipt(userId: 'u2', displayName: 'Bo', seen: true, acknowledged: false),
      ],
    );
    expect(rows.map((r) => (r.userId, r.status)), [('u1', ReceiptStatus.acknowledged), ('u2', ReceiptStatus.seen), ('u3', ReceiptStatus.notSeen)]);
  });

  test('ReliabilityStats parses the callable response', () {
    final s = ReliabilityStats.fromMap({
      'windowDays': 30,
      'totalEvents': 4,
      'completed': 3,
      'missed': 1,
      'cancelled': 0,
      'reliabilityScore': 88.5,
      'confirmationRate': null,
      'trend': [
        {'weekStart': 0, 'completed': 1, 'missed': 0, 'cancelled': 0},
      ],
    });
    expect(s.reliabilityScore, 88.5);
    expect(s.confirmationRate, isNull);
    expect(s.trend.single.completed, 1);
    expect(s.isEmpty, isFalse);
  });
}
