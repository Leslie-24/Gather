import 'package:flutter_test/flutter_test.dart';
import 'package:gather/features/agenda/domain/agenda.dart';
import 'package:gather/features/events/domain/event_models.dart';
import 'package:gather/features/responsibilities/domain/handover.dart';
import 'package:gather/features/tasks/domain/event_task.dart';

final now = DateTime(2026, 12, 1, 9);

Responsibility resp(String occ, String role, DateTime start, {String status = 'confirmed', String group = 'g1', bool active = true}) => Responsibility(
  id: '${occ}_$role',
  userId: 'me',
  occurrenceId: occ,
  groupId: group,
  groupName: 'Group $group',
  title: 'Event $occ',
  location: '',
  role: role,
  start: start,
  end: start.add(const Duration(hours: 2)),
  status: status,
  active: active,
);

Attendance att(String occ, DateTime start, {Rsvp rsvp = Rsvp.going, String group = 'g2'}) => Attendance(
  id: '${occ}_me',
  occurrenceId: occ,
  groupId: group,
  userId: 'me',
  displayName: 'Me',
  rsvp: rsvp,
  title: 'Attend $occ',
  groupName: 'Group $group',
  start: start,
  end: start.add(const Duration(hours: 1)),
);

EventTask task(String id, {DateTime? due, bool done = false}) => EventTask(
  id: id,
  occurrenceId: 'o9',
  eventId: 'e9',
  groupId: 'g1',
  title: 'Task $id',
  completed: done,
  priority: 'normal',
  createdBy: 'x',
  assigneeId: 'me',
  dueAt: due,
  eventTitle: 'Some event',
);

void main() {
  test('merges sources, dedupes occurrences and sorts by time', () {
    final items = buildAgenda(
      responsibilities: [
        resp('o1', 'primary', now.add(const Duration(days: 2))),
        resp('o2', 'backup', now.add(const Duration(days: 1))),
        resp('old', 'primary', now.subtract(const Duration(days: 2))), // past
        resp('off', 'primary', now.add(const Duration(days: 3)), active: false),
      ],
      attendance: [
        att('o1', now.add(const Duration(days: 2))), // already responsible → deduped
        att('o3', now.add(const Duration(hours: 5))),
        att('o4', now.add(const Duration(hours: 6)), rsvp: Rsvp.declined),
      ],
      tasks: [
        task('t1', due: now.add(const Duration(hours: 3))),
        task('t2', done: true),
      ],
      incomingHandovers: [
        Handover(
          id: 'h1',
          occurrenceId: 'o5',
          groupId: 'g3',
          groupName: 'G3',
          eventTitle: 'Handover event',
          start: now.add(const Duration(days: 4)),
          end: now.add(const Duration(days: 4, hours: 1)),
          role: 'primary',
          fromUserId: 'a',
          fromName: 'A',
          toUserId: 'me',
          toName: 'Me',
          reason: '',
          status: HandoverStatus.pending,
        ),
      ],
      now: now,
    );
    expect(items.map((i) => i.occurrenceId), ['o9', 'o3', 'o2', 'o1', 'o5']);
    expect(items.firstWhere((i) => i.occurrenceId == 'o1').kind, AgendaKind.responsible);
    expect(items.where((i) => i.kind == AgendaKind.task), hasLength(1));
  });

  test('filters by role, group, status and date', () {
    final items = buildAgenda(
      responsibilities: [
        resp('o1', 'primary', now.add(const Duration(days: 1)), status: 'awaiting_confirmation'),
        resp('o2', 'primary', now.add(const Duration(days: 2))),
      ],
      attendance: [att('o3', now.add(const Duration(days: 1)))],
      tasks: [task('t1', due: now.subtract(const Duration(hours: 1)))],
      incomingHandovers: const [],
      now: now,
    );
    expect(applyAgendaFilter(items, const AgendaFilter(role: AgendaRoleFilter.responsible), now), hasLength(2));
    expect(applyAgendaFilter(items, const AgendaFilter(role: AgendaRoleFilter.attending), now), hasLength(1));
    expect(applyAgendaFilter(items, const AgendaFilter(groupIds: {'g2'}), now).single.occurrenceId, 'o3');
    final needs = applyAgendaFilter(items, const AgendaFilter(status: AgendaStatusFilter.needsAction), now);
    expect(needs.map((i) => i.occurrenceId), containsAll(['o1', 'o9']));
    expect(applyAgendaFilter(items, const AgendaFilter(status: AgendaStatusFilter.overdue), now).single.kind, AgendaKind.task);
    final dated = applyAgendaFilter(items, AgendaFilter(from: now.add(const Duration(days: 2)), to: now.add(const Duration(days: 3))), now);
    expect(dated.single.occurrenceId, 'o2');
  });

  test('groupByDay and overlap warnings', () {
    final items = buildAgenda(
      responsibilities: [resp('o1', 'primary', DateTime(2026, 12, 2, 10))],
      attendance: [att('o2', DateTime(2026, 12, 2, 11)), att('o3', DateTime(2026, 12, 3, 11))],
      tasks: const [],
      incomingHandovers: const [],
      now: now,
    );
    final byDay = groupByDay(items);
    expect(byDay.keys, [DateTime(2026, 12, 2), DateTime(2026, 12, 3)]);
    final overlaps = agendaOverlaps(items);
    expect(overlaps, hasLength(1));
    expect({overlaps.single.$1.occurrenceId, overlaps.single.$2.occurrenceId}, {'o1', 'o2'});
  });

  test('task progress', () {
    expect(taskProgress([task('a', done: true), task('b'), task('c', done: true), task('d')]), 0.5);
    expect(taskProgress(const []), 0);
  });
}
