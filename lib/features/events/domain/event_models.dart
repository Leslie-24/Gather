import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_x.dart';
import '../../../core/utils/scheduling.dart';

enum EventStatus {
  upcoming('Upcoming'),
  completed('Completed'),
  cancelled('Cancelled'),
  missed('Missed');

  const EventStatus(this.label);
  final String label;

  static EventStatus parse(String? v) => EventStatus.values.firstWhere((e) => e.name == v, orElse: () => EventStatus.upcoming);
}

enum ResponsibilityStatus {
  awaitingConfirmation('awaiting_confirmation', 'Awaiting Confirmation'),
  confirmed('confirmed', 'Confirmed'),
  atRisk('at_risk', 'At Risk'),
  replacementNeeded('replacement_needed', 'Replacement Needed'),
  reassigned('reassigned', 'Reassigned');

  const ResponsibilityStatus(this.value, this.label);
  final String value;
  final String label;

  bool get needsAttention => this == atRisk || this == replacementNeeded;

  static ResponsibilityStatus parse(String? v) =>
      ResponsibilityStatus.values.firstWhere((e) => e.value == v, orElse: () => ResponsibilityStatus.awaitingConfirmation);
}

/// A series definition (`events/{id}`).
class EventSeries {
  const EventSeries({
    required this.id,
    required this.groupId,
    required this.title,
    required this.start,
    required this.end,
    required this.timezone,
    required this.recurrence,
    required this.createdBy,
    this.status = 'active',
  });

  final String id;
  final String groupId;
  final String title;
  final DateTime start;
  final DateTime end;
  final String timezone;
  final RepeatRule recurrence;
  final String createdBy;
  final String status;

  static EventSeries fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    final r = mapOf(m['recurrence']);
    r['until'] = tsOrNull(r['until']);
    return EventSeries(
      id: d.id,
      groupId: s(m['groupId']),
      title: s(m['title']),
      start: ts(m['startAt']),
      end: ts(m['endAt']),
      timezone: s(m['timezone'], 'UTC'),
      recurrence: RepeatRule.fromMap(r),
      createdBy: s(m['createdBy']),
      status: s(m['status'], 'active'),
    );
  }
}

/// A concrete, schedulable event instance (`eventOccurrences/{id}`).
class Occurrence {
  const Occurrence({
    required this.id,
    required this.eventId,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.description,
    required this.location,
    required this.start,
    required this.end,
    required this.timezone,
    required this.status,
    required this.responsibilityStatus,
    required this.isRecurring,
    required this.isException,
    required this.createdBy,
    this.primaryId,
    this.primaryName,
    this.backupId,
    this.backupName,
    this.confirmationDeadline,
    this.confirmedAt,
    this.taskCount = 0,
    this.completedTaskCount = 0,
    this.goingCount = 0,
    this.maybeCount = 0,
    this.declinedCount = 0,
    this.attendedCount = 0,
    this.reminderMinutes = const [],
    this.pendingHandoverId,
    this.reportSubmitted = false,
    this.cancelReason,
    this.declineReason,
  });

  final String id;
  final String eventId;
  final String groupId;
  final String groupName;
  final String title;
  final String description;
  final String location;
  final DateTime start;
  final DateTime end;
  final String timezone;
  final EventStatus status;
  final ResponsibilityStatus responsibilityStatus;
  final bool isRecurring;
  final bool isException;
  final String createdBy;
  final String? primaryId;
  final String? primaryName;
  final String? backupId;
  final String? backupName;
  final DateTime? confirmationDeadline;
  final DateTime? confirmedAt;
  final int taskCount;
  final int completedTaskCount;
  final int goingCount;
  final int maybeCount;
  final int declinedCount;
  final int attendedCount;
  final List<int> reminderMinutes;
  final String? pendingHandoverId;
  final bool reportSubmitted;
  final String? cancelReason;
  final String? declineReason;

  TimeSpan get span => TimeSpan(start, end);
  bool get isUpcoming => status == EventStatus.upcoming;
  bool get hasStarted => !start.isAfter(DateTime.now());
  double get taskProgress => taskCount == 0 ? 0 : completedTaskCount / taskCount;

  bool isResponsible(String uid) => primaryId == uid;
  bool isBackup(String uid) => backupId == uid;

  static Occurrence fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Occurrence(
      id: d.id,
      eventId: s(m['eventId']),
      groupId: s(m['groupId']),
      groupName: s(m['groupName'], 'Group'),
      title: s(m['title'], 'Event'),
      description: s(m['description']),
      location: s(m['location']),
      start: ts(m['startAt']),
      end: ts(m['endAt']),
      timezone: s(m['timezone'], 'UTC'),
      status: EventStatus.parse(sn(m['status'])),
      responsibilityStatus: ResponsibilityStatus.parse(sn(m['responsibilityStatus'])),
      isRecurring: b(m['isRecurring']),
      isException: b(m['isException']),
      createdBy: s(m['createdBy']),
      primaryId: sn(m['primaryId']),
      primaryName: sn(m['primaryName']),
      backupId: sn(m['backupId']),
      backupName: sn(m['backupName']),
      confirmationDeadline: tsOrNull(m['confirmationDeadline']),
      confirmedAt: tsOrNull(m['confirmedAt']),
      taskCount: n(m['taskCount']),
      completedTaskCount: n(m['completedTaskCount']),
      goingCount: n(m['goingCount']),
      maybeCount: n(m['maybeCount']),
      declinedCount: n(m['declinedCount']),
      attendedCount: n(m['attendedCount']),
      reminderMinutes: ((m['reminderMinutes'] as List?) ?? const []).whereType<num>().map((e) => e.toInt()).toList(),
      pendingHandoverId: sn(m['pendingHandoverId']),
      reportSubmitted: b(m['reportSubmitted']),
      cancelReason: sn(m['cancelReason']),
      declineReason: sn(m['declineReason']),
    );
  }
}

/// Personal responsibility index entry (`responsibilities/{occId}_{role}`).
class Responsibility {
  const Responsibility({
    required this.id,
    required this.userId,
    required this.occurrenceId,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.location,
    required this.role,
    required this.start,
    required this.end,
    required this.status,
    required this.active,
  });

  final String id;
  final String userId;
  final String occurrenceId;
  final String groupId;
  final String groupName;
  final String title;
  final String location;
  final String role; // primary | backup
  final DateTime start;
  final DateTime end;
  final String status;
  final bool active;

  bool get isPrimary => role == 'primary';
  TimeSpan get span => TimeSpan(start, end);

  static Responsibility fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Responsibility(
      id: d.id,
      userId: s(m['userId']),
      occurrenceId: s(m['occurrenceId']),
      groupId: s(m['groupId']),
      groupName: s(m['groupName'], 'Group'),
      title: s(m['title'], 'Event'),
      location: s(m['location']),
      role: s(m['role'], 'primary'),
      start: ts(m['startAt']),
      end: ts(m['endAt']),
      status: s(m['status']),
      active: b(m['active'], true),
    );
  }
}

enum Rsvp { going, maybe, declined }

class Attendance {
  const Attendance({
    required this.id,
    required this.occurrenceId,
    required this.groupId,
    required this.userId,
    required this.displayName,
    required this.rsvp,
    this.attended,
    this.title = '',
    this.groupName = '',
    this.location = '',
    this.start,
    this.end,
  });

  final String id;
  final String occurrenceId;
  final String groupId;
  final String userId;
  final String displayName;
  final Rsvp rsvp;
  final bool? attended;
  final String title;
  final String groupName;
  final String location;
  final DateTime? start;
  final DateTime? end;

  static Attendance fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Attendance(
      id: d.id,
      occurrenceId: s(m['occurrenceId']),
      groupId: s(m['groupId']),
      userId: s(m['userId']),
      displayName: s(m['displayName'], 'Member'),
      rsvp: Rsvp.values.firstWhere((r) => r.name == m['rsvp'], orElse: () => Rsvp.maybe),
      attended: m['attended'] is bool ? m['attended'] as bool : null,
      title: s(m['title']),
      groupName: s(m['groupName']),
      location: s(m['location']),
      start: tsOrNull(m['startAt']),
      end: tsOrNull(m['endAt']),
    );
  }
}

class EventReport {
  const EventReport({
    required this.occurrenceId,
    required this.groupId,
    required this.title,
    required this.summary,
    required this.problems,
    required this.completedTasks,
    required this.unfinishedTasks,
    required this.attendedCount,
    required this.submittedBy,
    required this.submittedByName,
    this.submittedAt,
    this.late = false,
    this.start,
  });

  final String occurrenceId;
  final String groupId;
  final String title;
  final String summary;
  final String problems;
  final List<({String title, String? assignee})> completedTasks;
  final List<({String title, String? assignee})> unfinishedTasks;
  final int attendedCount;
  final String submittedBy;
  final String submittedByName;
  final DateTime? submittedAt;
  final bool late;
  final DateTime? start;

  static List<({String title, String? assignee})> _tasks(Object? v) =>
      v is List ? v.whereType<Map>().map((t) => (title: s(t['title']), assignee: sn(t['assigneeName']))).toList() : const [];

  static EventReport fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return EventReport(
      occurrenceId: d.id,
      groupId: s(m['groupId']),
      title: s(m['title']),
      summary: s(m['summary']),
      problems: s(m['problems']),
      completedTasks: _tasks(m['completedTasks']),
      unfinishedTasks: _tasks(m['unfinishedTasks']),
      attendedCount: n(m['attendedCount']),
      submittedBy: s(m['submittedBy']),
      submittedByName: s(m['submittedByName'], 'Member'),
      submittedAt: tsOrNull(m['submittedAt']),
      late: b(m['late']),
      start: tsOrNull(m['startAt']),
    );
  }
}

class EventFeedback {
  const EventFeedback({required this.userId, required this.displayName, required this.rating, required this.comment, this.createdAt});
  final String userId;
  final String displayName;
  final int rating;
  final String comment;
  final DateTime? createdAt;

  static EventFeedback fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return EventFeedback(
      userId: s(m['userId']),
      displayName: s(m['displayName'], 'Member'),
      rating: n(m['rating'], 0),
      comment: s(m['comment']),
      createdAt: tsOrNull(m['createdAt']),
    );
  }
}
