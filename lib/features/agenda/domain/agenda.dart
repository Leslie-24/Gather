import '../../../core/utils/scheduling.dart';
import '../../events/domain/event_models.dart';
import '../../responsibilities/domain/handover.dart';
import '../../tasks/domain/event_task.dart';

enum AgendaKind { responsible, backup, attending, task, handover }

enum AgendaRoleFilter {
  all('All Duties'),
  responsible("I'm Responsible"),
  attending('Attending'),
  tasks('Tasks Assigned'),
  handovers('Handovers');

  const AgendaRoleFilter(this.label);
  final String label;
}

enum AgendaStatusFilter {
  any('Any status'),
  needsAction('Needs action'),
  confirmed('Confirmed'),
  overdue('Overdue');

  const AgendaStatusFilter(this.label);
  final String label;
}

/// One row in the merged personal agenda.
class AgendaItem {
  const AgendaItem({
    required this.kind,
    required this.id,
    required this.occurrenceId,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.start,
    this.end,
    this.location = '',
    this.status,
    this.task,
    this.handover,
  });

  final AgendaKind kind;
  final String id;
  final String occurrenceId;
  final String groupId;
  final String groupName;
  final String title;
  final DateTime start;
  final DateTime? end;
  final String location;
  final String? status;
  final EventTask? task;
  final Handover? handover;

  TimeSpan get span => TimeSpan(start, end ?? start.add(const Duration(minutes: 1)));

  bool get isEvent => kind == AgendaKind.responsible || kind == AgendaKind.backup || kind == AgendaKind.attending;

  bool get needsAction {
    switch (kind) {
      case AgendaKind.responsible:
        return status == ResponsibilityStatus.awaitingConfirmation.value ||
            status == ResponsibilityStatus.atRisk.value ||
            status == ResponsibilityStatus.replacementNeeded.value;
      case AgendaKind.task:
        return true;
      case AgendaKind.handover:
        return true;
      default:
        return false;
    }
  }

  bool isOverdue(DateTime now) => kind == AgendaKind.task && task!.isOverdue(now);
}

class AgendaFilter {
  const AgendaFilter({this.role = AgendaRoleFilter.all, this.status = AgendaStatusFilter.any, this.groupIds = const {}, this.from, this.to});

  final AgendaRoleFilter role;
  final AgendaStatusFilter status;

  /// Empty = all groups.
  final Set<String> groupIds;
  final DateTime? from;
  final DateTime? to;

  AgendaFilter copyWith({AgendaRoleFilter? role, AgendaStatusFilter? status, Set<String>? groupIds, DateTime? from, DateTime? to, bool clearDates = false}) {
    return AgendaFilter(
      role: role ?? this.role,
      status: status ?? this.status,
      groupIds: groupIds ?? this.groupIds,
      from: clearDates ? null : (from ?? this.from),
      to: clearDates ? null : (to ?? this.to),
    );
  }
}

/// Merge responsibilities, RSVPs, tasks and incoming handovers into one agenda.
/// An event appears once, with the strongest role (responsible > backup > attending).
List<AgendaItem> buildAgenda({
  required List<Responsibility> responsibilities,
  required List<Attendance> attendance,
  required List<EventTask> tasks,
  required List<Handover> incomingHandovers,
  required DateTime now,
}) {
  final items = <AgendaItem>[];
  final seenOccurrences = <String>{};
  final sortedResp = [...responsibilities]..sort((a, b) => a.isPrimary == b.isPrimary ? 0 : (a.isPrimary ? -1 : 1));
  for (final r in sortedResp) {
    if (!r.active || r.end.isBefore(now) || !seenOccurrences.add(r.occurrenceId)) continue;
    items.add(
      AgendaItem(
        kind: r.isPrimary ? AgendaKind.responsible : AgendaKind.backup,
        id: r.id,
        occurrenceId: r.occurrenceId,
        groupId: r.groupId,
        groupName: r.groupName,
        title: r.title,
        start: r.start,
        end: r.end,
        location: r.location,
        status: r.status,
      ),
    );
  }
  for (final a in attendance) {
    if (a.rsvp == Rsvp.declined || a.start == null || a.end == null || a.end!.isBefore(now)) continue;
    if (!seenOccurrences.add(a.occurrenceId)) continue;
    items.add(
      AgendaItem(
        kind: AgendaKind.attending,
        id: a.id,
        occurrenceId: a.occurrenceId,
        groupId: a.groupId,
        groupName: a.groupName,
        title: a.title,
        start: a.start!,
        end: a.end,
        location: a.location,
        status: a.rsvp.name,
      ),
    );
  }
  for (final t in tasks) {
    if (t.completed) continue;
    items.add(
      AgendaItem(
        kind: AgendaKind.task,
        id: t.id,
        occurrenceId: t.occurrenceId,
        groupId: t.groupId,
        groupName: t.eventTitle ?? '',
        title: t.title,
        start: t.dueAt ?? t.eventStart ?? now,
        status: t.isOverdue(now) ? 'overdue' : 'open',
        task: t,
      ),
    );
  }
  for (final h in incomingHandovers) {
    if (!h.isPending) continue;
    items.add(
      AgendaItem(
        kind: AgendaKind.handover,
        id: h.id,
        occurrenceId: h.occurrenceId,
        groupId: h.groupId,
        groupName: h.groupName,
        title: h.eventTitle,
        start: h.start,
        end: h.end,
        status: 'pending',
        handover: h,
      ),
    );
  }
  items.sort((a, b) => a.start.compareTo(b.start));
  return items;
}

List<AgendaItem> applyAgendaFilter(List<AgendaItem> items, AgendaFilter f, DateTime now) {
  return items.where((i) {
    if (f.groupIds.isNotEmpty && !f.groupIds.contains(i.groupId)) return false;
    if (f.from != null && i.start.isBefore(f.from!)) return false;
    if (f.to != null && !i.start.isBefore(f.to!)) return false;
    final roleOk = switch (f.role) {
      AgendaRoleFilter.all => true,
      AgendaRoleFilter.responsible => i.kind == AgendaKind.responsible || i.kind == AgendaKind.backup,
      AgendaRoleFilter.attending => i.kind == AgendaKind.attending,
      AgendaRoleFilter.tasks => i.kind == AgendaKind.task,
      AgendaRoleFilter.handovers => i.kind == AgendaKind.handover,
    };
    if (!roleOk) return false;
    return switch (f.status) {
      AgendaStatusFilter.any => true,
      AgendaStatusFilter.needsAction => i.needsAction,
      AgendaStatusFilter.confirmed =>
        i.status == ResponsibilityStatus.confirmed.value || i.status == ResponsibilityStatus.reassigned.value || i.status == 'going',
      AgendaStatusFilter.overdue => i.isOverdue(now),
    };
  }).toList();
}

/// Group agenda items by local calendar day.
Map<DateTime, List<AgendaItem>> groupByDay(List<AgendaItem> items) {
  final map = <DateTime, List<AgendaItem>>{};
  for (final i in items) {
    final l = i.start.toLocal();
    map.putIfAbsent(DateTime(l.year, l.month, l.day), () => []).add(i);
  }
  return map;
}

/// Overlapping commitments in the personal agenda (non-blocking warning; the backend
/// already prevents overlapping *responsibilities*, but attendance can still overlap).
List<(AgendaItem, AgendaItem)> agendaOverlaps(List<AgendaItem> items) => findOverlappingPairs(items.where((i) => i.isEvent).toList(), (i) => i.span);
