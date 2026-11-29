import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_x.dart';

enum HandoverStatus { pending, accepted, rejected, cancelled, expired }

class Handover {
  const Handover({
    required this.id,
    required this.occurrenceId,
    required this.groupId,
    required this.groupName,
    required this.eventTitle,
    required this.start,
    required this.end,
    required this.role,
    required this.fromUserId,
    required this.fromName,
    required this.toUserId,
    required this.toName,
    required this.reason,
    required this.status,
    this.fromPhotoUrl,
    this.responseNote = '',
    this.createdAt,
    this.respondedAt,
  });

  final String id;
  final String occurrenceId;
  final String groupId;
  final String groupName;
  final String eventTitle;
  final DateTime start;
  final DateTime end;
  final String role;
  final String fromUserId;
  final String fromName;
  final String toUserId;
  final String toName;
  final String reason;
  final HandoverStatus status;
  final String? fromPhotoUrl;
  final String responseNote;
  final DateTime? createdAt;
  final DateTime? respondedAt;

  bool get isPending => status == HandoverStatus.pending;
  String get roleLabel => role == 'primary' ? 'Lead' : 'Backup';

  static Handover fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Handover(
      id: d.id,
      occurrenceId: s(m['occurrenceId']),
      groupId: s(m['groupId']),
      groupName: s(m['groupName'], 'Group'),
      eventTitle: s(m['eventTitle'], 'Event'),
      start: ts(m['startAt']),
      end: ts(m['endAt']),
      role: s(m['role'], 'primary'),
      fromUserId: s(m['fromUserId']),
      fromName: s(m['fromName'], 'Member'),
      toUserId: s(m['toUserId']),
      toName: s(m['toName'], 'Member'),
      reason: s(m['reason']),
      status: HandoverStatus.values.firstWhere((x) => x.name == m['status'], orElse: () => HandoverStatus.pending),
      fromPhotoUrl: sn(m['fromPhotoUrl']),
      responseNote: s(m['responseNote']),
      createdAt: tsOrNull(m['createdAt']),
      respondedAt: tsOrNull(m['respondedAt']),
    );
  }
}
