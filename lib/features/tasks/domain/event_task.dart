import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_x.dart';

class EventTask {
  const EventTask({
    required this.id,
    required this.occurrenceId,
    required this.eventId,
    required this.groupId,
    required this.title,
    required this.completed,
    required this.priority,
    required this.createdBy,
    this.notes,
    this.assigneeId,
    this.assigneeName,
    this.dueAt,
    this.completedAt,
    this.completedByName,
    this.eventTitle,
    this.eventStart,
  });

  final String id;
  final String occurrenceId;
  final String eventId;
  final String groupId;
  final String title;
  final bool completed;
  final String priority;
  final String createdBy;
  final String? notes;
  final String? assigneeId;
  final String? assigneeName;
  final DateTime? dueAt;
  final DateTime? completedAt;
  final String? completedByName;
  final String? eventTitle;
  final DateTime? eventStart;

  bool get isCritical => priority == 'critical';
  bool isOverdue([DateTime? now]) => !completed && dueAt != null && dueAt!.isBefore(now ?? DateTime.now());

  static EventTask fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return EventTask(
      id: d.id,
      occurrenceId: s(m['occurrenceId']),
      eventId: s(m['eventId']),
      groupId: s(m['groupId']),
      title: s(m['title']),
      completed: b(m['completed']),
      priority: s(m['priority'], 'normal'),
      createdBy: s(m['createdBy']),
      notes: sn(m['notes']),
      assigneeId: sn(m['assigneeId']),
      assigneeName: sn(m['assigneeName']),
      dueAt: tsOrNull(m['dueAt']),
      completedAt: tsOrNull(m['completedAt']),
      completedByName: sn(m['completedByName']),
      eventTitle: sn(m['eventTitle']),
      eventStart: tsOrNull(m['eventStartAt']),
    );
  }
}

/// Fraction 0..1 of completed tasks.
double taskProgress(List<EventTask> tasks) => tasks.isEmpty ? 0 : tasks.where((t) => t.completed).length / tasks.length;
