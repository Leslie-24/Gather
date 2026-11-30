// Pure backend logic (ported from the former Cloud Functions unit tests).
import 'package:flutter_test/flutter_test.dart';
import 'package:gather/backend/availability.dart';
import 'package:gather/backend/core.dart';
import 'package:gather/backend/events.dart';
import 'package:gather/backend/reports.dart';
import 'package:gather/backend/responsibilities.dart';
import 'package:gather/backend/schedule_book.dart';
import 'package:gather/backend/time.dart';

DateTime d(String iso) => DateTime.parse(iso);
Interval iv(String iso, [int hours = 2]) => Interval(d(iso), d(iso).add(Duration(hours: hours)));

const h = 3600000;
final now = DateTime.parse('2026-12-01T12:00:00Z').millisecondsSinceEpoch;

void main() {
  group('overlaps', () {
    test('detects the spec example (family 10-12 vs choir 11-13)', () {
      expect(overlaps(iv('2026-12-06T10:00:00Z'), iv('2026-12-06T11:00:00Z')), isTrue);
    });
    test('back-to-back is not a conflict', () {
      expect(overlaps(iv('2026-12-06T10:00:00Z'), iv('2026-12-06T12:00:00Z', 1)), isFalse);
    });
    test('events crossing midnight', () {
      final party = Interval(d('2026-12-31T22:00:00Z'), d('2027-01-01T02:00:00Z'));
      expect(overlaps(party, iv('2027-01-01T01:00:00Z')), isTrue);
      expect(overlaps(party, Interval(d('2027-01-01T02:30:00Z'), d('2027-01-01T04:00:00Z'))), isFalse);
    });
    test('containment', () {
      expect(overlaps(Interval(d('2026-12-06T09:00:00Z'), d('2026-12-06T18:00:00Z')), iv('2026-12-06T11:00:00Z', 1)), isTrue);
    });
    test('compares absolute instants across timezones', () {
      final kigali = Interval(d('2026-12-06T10:00:00+02:00'), d('2026-12-06T12:00:00+02:00'));
      final london = Interval(d('2026-12-06T09:30:00Z'), d('2026-12-06T10:30:00Z'));
      expect(overlaps(kigali, london), isTrue);
    });
  });

  group('expandOccurrences', () {
    final from = d('2026-01-01T00:00:00Z');
    final to = d('2027-12-31T00:00:00Z');
    String iso(DateTime x) => x.toUtc().toIso8601String();

    test('single occurrence for non-recurring events', () {
      expect(expandOccurrences(d('2026-12-06T10:00:00Z'), d('2026-12-06T12:00:00Z'), 'UTC', null, from, to), hasLength(1));
    });
    test('daily with interval and count', () {
      final r = expandOccurrences(
        d('2026-12-01T08:00:00Z'),
        d('2026-12-01T09:00:00Z'),
        'UTC',
        const Recurrence(freq: Freq.daily, interval: 2, count: 4),
        from,
        to,
      );
      expect(r.map((x) => iso(x.start)), ['2026-12-01T08:00:00.000Z', '2026-12-03T08:00:00.000Z', '2026-12-05T08:00:00.000Z', '2026-12-07T08:00:00.000Z']);
    });
    test('weekly on several weekdays, respecting until', () {
      final r = expandOccurrences(
        d('2026-12-01T18:00:00Z'),
        d('2026-12-01T19:00:00Z'),
        'UTC',
        Recurrence(freq: Freq.weekly, byWeekday: const [2, 4], until: d('2026-12-15T23:59:00Z')),
        from,
        to,
      );
      expect(r.map((x) => iso(x.start).substring(0, 10)), ['2026-12-01', '2026-12-03', '2026-12-08', '2026-12-10', '2026-12-15']);
    });
    test('keeps wall-clock time across DST changes', () {
      final start = d('2027-03-07T15:00:00Z'); // 10:00 EST
      final r = expandOccurrences(start, start.add(const Duration(hours: 1)), 'America/New_York', const Recurrence(freq: Freq.weekly, count: 2), from, to);
      expect(iso(r[0].start), '2027-03-07T15:00:00.000Z');
      expect(iso(r[1].start), '2027-03-14T14:00:00.000Z'); // 10:00 EDT
    });
    test('clamps monthly day-31 events to the month end', () {
      final r = expandOccurrences(d('2027-01-31T12:00:00Z'), d('2027-01-31T13:00:00Z'), 'UTC', const Recurrence(freq: Freq.monthly, count: 3), from, to);
      expect(r.map((x) => iso(x.start).substring(0, 10)), ['2027-01-31', '2027-02-28', '2027-03-31']);
    });
    test('filters to the window but counts from the series start', () {
      final r = expandOccurrences(
        d('2026-12-01T08:00:00Z'),
        d('2026-12-01T09:00:00Z'),
        'UTC',
        const Recurrence(freq: Freq.daily, count: 5),
        d('2026-12-03T00:00:00Z'),
        to,
      );
      expect(r, hasLength(3));
    });
    test('stable occurrence ids from the original start', () {
      final r = expandOccurrences(d('2026-12-01T08:00:00Z'), d('2026-12-01T09:00:00Z'), 'UTC', const Recurrence(freq: Freq.daily, count: 2), from, to);
      expect(occurrenceIdFor('ev1', r[1].originalStart), 'ev1_${d('2026-12-02T08:00:00Z').millisecondsSinceEpoch}');
    });
    test('rejects zero-length events', () {
      expect(() => expandOccurrences(d('2026-12-01T08:00:00Z'), d('2026-12-01T08:00:00Z'), 'UTC', null, from, to), throwsArgumentError);
    });
    test('an unknown timezone falls back to UTC', () {
      expect(safeZone('Not/AZone'), 'UTC');
      expect(safeZone('Africa/Kigali'), 'Africa/Kigali');
    });
  });

  group('conflict message', () {
    test('names the event, group and person', () {
      final msg = formatConflictMessage([
        {
          'title': 'Choir rehearsal',
          'groupName': 'Sunday Choir',
          'startAt': d('2026-12-06T11:00:00Z').millisecondsSinceEpoch,
          'endAt': d('2026-12-06T13:00:00Z').millisecondsSinceEpoch,
        },
      ], 'Elena');
      expect(msg, contains('Choir rehearsal'));
      expect(msg, contains('Sunday Choir'));
      expect(msg, startsWith('Elena is already responsible'));
      expect(
        formatConflictMessage([
          {'title': 'X', 'groupName': 'Y', 'startAt': 0, 'endAt': 1},
        ], 'You'),
        startsWith('You are already responsible'),
      );
    });
  });

  group('automatic responsibility rescue rules', () {
    RescueState state({
      String rs = 'awaiting_confirmation',
      String status = 'upcoming',
      String? backupId = 'backup',
      bool req = false,
      bool rem = false,
      bool esc = false,
      bool repl = false,
      int? reqAt,
    }) => RescueState(
      status: status,
      responsibilityStatus: rs,
      startAt: now + 48 * h,
      confirmationDeadline: now + 24 * h,
      primaryId: 'lead',
      backupId: backupId,
      requestSent: req,
      reminderSent: rem,
      escalated: esc,
      replacementNeededNotified: repl,
      requestSentAt: reqAt,
    );
    List<RescueAction> kinds(RescueState s, [int? t]) => decideRescueActions(s, t ?? now);

    test('sends a confirmation request once', () {
      expect(kinds(state()), [RescueAction.sendConfirmationRequest]);
      expect(kinds(state(req: true, reqAt: now)), isEmpty);
    });
    test('reminder 6h before the deadline, never right after the request', () {
      expect(kinds(state(req: true, reqAt: now), now + 19 * h), [RescueAction.sendConfirmationReminder]);
      expect(kinds(state(req: true, reqAt: now + 19 * h - 60000), now + 19 * h), isEmpty);
    });
    test('at-risk and escalation after a missed deadline', () {
      expect(kinds(state(req: true, rem: true), now + 25 * h), [RescueAction.markAtRisk, RescueAction.escalate]);
    });
    test('replacement needed when there is no backup', () {
      expect(kinds(state(backupId: null, req: true, rem: true), now + 25 * h), [
        RescueAction.markAtRisk,
        RescueAction.escalate,
        RescueAction.markReplacementNeeded,
        RescueAction.notifyReplacementNeeded,
      ]);
    });
    test('at-risk becomes replacement-needed close to the start', () {
      expect(kinds(state(rs: 'at_risk', req: true, rem: true, esc: true), now + 43 * h), [
        RescueAction.markReplacementNeeded,
        RescueAction.notifyReplacementNeeded,
      ]);
    });
    test('nothing for confirmed, cancelled, past or already-notified', () {
      expect(kinds(state(rs: 'confirmed')), isEmpty);
      expect(kinds(state(status: 'cancelled')), isEmpty);
      expect(kinds(state(), now + 49 * h), isEmpty);
      expect(kinds(state(rs: 'replacement_needed', req: true, rem: true, esc: true, repl: true)), isEmpty);
    });
  });

  group('event model helpers', () {
    test('self-assignment auto-confirms; no lead means replacement needed', () {
      expect(initialStatus('me', 'me'), 'confirmed');
      expect(initialStatus('other', 'me'), 'awaiting_confirmation');
      expect(initialStatus(null, 'me'), 'replacement_needed');
    });
    test('confirmation deadline', () {
      expect(confirmationDeadline(DateTime.fromMillisecondsSinceEpoch(now + 72 * h), 24, now).millisecondsSinceEpoch, now + 48 * h);
      final soon = DateTime.fromMillisecondsSinceEpoch(now + 3 * h);
      final dl = confirmationDeadline(soon, 24, now).millisecondsSinceEpoch;
      expect(dl, greaterThanOrEqualTo(now));
      expect(dl, lessThan(soon.millisecondsSinceEpoch));
    });
    test('unambiguous invite codes', () {
      expect(generateInviteCode(), matches(RegExp(r'^[A-HJ-NP-Z2-9]{8}$')));
    });
    test('input validation', () {
      expect(() => parseEventInput({'groupId': 'g', 'title': 'x', 'startAt': 1, 'endAt': 2}), throwsA(isA<BackendError>()));
      final e = parseEventInput({
        'groupId': 'g',
        'title': 'Dinner',
        'startAt': 1,
        'endAt': 2,
        'reminderMinutes': [60, 60, 99999, 15],
      });
      expect(e.reminderMinutes, [60, 15]);
      expect(parseRecurrence({'freq': 'weekly', 'interval': 50}).interval, 12);
    });
  });

  group('reliability dashboard aggregation', () {
    OccurrenceStat occ({int? startAt, String status = 'completed', int? confirmedAt = 1, int going = 10, int attended = 8, int lastMinute = 0}) =>
        OccurrenceStat(
          startAt: startAt ?? now - 2 * 86400000,
          status: status,
          hadPrimary: true,
          confirmedAt: confirmedAt,
          goingCount: going,
          attendedCount: attended,
          lastMinuteReplacements: lastMinute,
        );
    test('nulls, not fake numbers, for an empty group', () {
      final r = computeReliability([], outstanding: 0, overdue: 0, windowDays: 30, now: now);
      expect(r['totalEvents'], 0);
      expect(r['reliabilityScore'], isNull);
      expect(r['confirmationRate'], isNull);
    });
    test('rates from real records', () {
      final r = computeReliability(
        [
          occ(),
          occ(status: 'missed', confirmedAt: null, going: 5, attended: 0),
          occ(status: 'cancelled'),
          occ(lastMinute: 1),
          occ(startAt: now + 86400000, status: 'upcoming'),
        ],
        outstanding: 4,
        overdue: 1,
        windowDays: 30,
        now: now,
      );
      expect(r['totalEvents'], 4);
      expect(r['completed'], 2);
      expect(r['missed'], 1);
      expect(r['cancelled'], 1);
      expect(r['completionRate'], closeTo(66.7, 0.05));
      expect(r['confirmationRate'], closeTo(66.7, 0.05));
      expect(r['attendanceRate'], 80);
      expect(r['lastMinuteReplacements'], 1);
      expect(r['outstandingTasks'], 4);
      expect(r['trend'], hasLength(8));
      expect(r['reliabilityScore'], isNotNull);
    });
  });

  group('availability finder', () {
    final weekdays9to17 = {
      'timezone': 'UTC',
      'windows': {
        for (final dday in ['1', '2', '3', '4', '5'])
          dday: [
            {'start': '09:00', 'end': '17:00'},
          ],
      },
    };
    test('weekly windows when there is no explicit answer', () {
      expect(withinWeekly(weekdays9to17, iv('2026-12-02T10:00:00Z')), isTrue); // Wed
      expect(withinWeekly(weekdays9to17, iv('2026-12-02T16:00:00Z')), isFalse);
      expect(withinWeekly(weekdays9to17, iv('2026-12-05T10:00:00Z')), isFalse); // Sat
      expect(withinWeekly(null, iv('2026-12-05T10:00:00Z')), isNull);
    });
    test('scores slots; existing commitments override answers', () {
      final slots = [iv('2026-12-02T10:00:00Z'), iv('2026-12-02T18:00:00Z')];
      final members = [
        MemberInput(userId: 'a', name: 'A', answers: const {'0': 'yes', '1': 'yes'}),
        MemberInput(userId: 'b', name: 'B', answers: const {'0': 'yes', '1': 'no'}),
        MemberInput(userId: 'c', name: 'C', answers: const {'1': 'yes'}, busy: [iv('2026-12-02T09:00:00Z', 3)]),
        MemberInput(userId: 'd', name: 'D', weekly: weekdays9to17),
      ];
      final res = evaluateSlots(slots, members);
      expect(res[0]['available'], 2);
      expect(res[0]['conflicts'], 1);
      expect(res[0]['likely'], 1);
      expect(res[1]['available'], 2);
      expect(res[1]['unavailable'], 1);
      expect(rankSlots(res).first['index'], 0);
    });
    test('suggests the best non-overlapping free windows', () {
      final members = [
        MemberInput(userId: 'a', name: 'A', weekly: weekdays9to17),
        MemberInput(userId: 'b', name: 'B', weekly: weekdays9to17, busy: [iv('2026-12-02T09:00:00Z', 4)]),
        MemberInput(userId: 'c', name: 'C'),
      ];
      final s = suggestTimes(d('2026-12-02T00:00:00Z'), d('2026-12-03T00:00:00Z'), 120, 'UTC', members, max: 3);
      expect(s.first['available'], 3);
      expect(DateTime.fromMillisecondsSinceEpoch(s.first['start'] as int, isUtc: true).toIso8601String(), '2026-12-02T13:00:00.000Z');
      for (var i = 1; i < s.length; i++) {
        for (var j = 0; j < i; j++) {
          final a = s[i], b = s[j];
          expect((a['start'] as int) >= (b['end'] as int) || (b['start'] as int) >= (a['end'] as int), isTrue);
        }
      }
    });
  });
}
