import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_x.dart';

enum ReceiptStatus {
  acknowledged('Acknowledged'),
  seen('Seen, not acknowledged'),
  notSeen('Not yet seen');

  const ReceiptStatus(this.label);
  final String label;
}

class Announcement {
  const Announcement({
    required this.id,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.body,
    required this.authorId,
    required this.authorName,
    required this.requireAck,
    required this.audience,
    required this.targetUserIds,
    required this.pinned,
    required this.seenCount,
    required this.ackCount,
    required this.targetCount,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String groupId;
  final String groupName;
  final String title;
  final String body;
  final String authorId;
  final String authorName;
  final bool requireAck;
  final String audience; // all | selected
  final List<String> targetUserIds;
  final bool pinned;
  final int seenCount;
  final int ackCount;
  final int targetCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool isTargeted(String uid) => audience == 'all' || targetUserIds.contains(uid) || authorId == uid;

  static Announcement fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Announcement(
      id: d.id,
      groupId: s(m['groupId']),
      groupName: s(m['groupName']),
      title: s(m['title']),
      body: s(m['body']),
      authorId: s(m['authorId']),
      authorName: s(m['authorName'], 'Admin'),
      requireAck: b(m['requireAck']),
      audience: s(m['audience'], 'all'),
      targetUserIds: strList(m['targetUserIds']),
      pinned: b(m['pinned']),
      seenCount: n(m['seenCount']),
      ackCount: n(m['ackCount']),
      targetCount: n(m['targetCount']),
      createdAt: tsOrNull(m['createdAt']),
      updatedAt: tsOrNull(m['updatedAt']),
    );
  }
}

class AnnouncementReceipt {
  const AnnouncementReceipt({
    required this.userId,
    required this.displayName,
    required this.seen,
    required this.acknowledged,
    this.seenAt,
    this.acknowledgedAt,
  });
  final String userId;
  final String displayName;
  final bool seen;
  final bool acknowledged;
  final DateTime? seenAt;
  final DateTime? acknowledgedAt;

  ReceiptStatus get status => acknowledged ? ReceiptStatus.acknowledged : (seen ? ReceiptStatus.seen : ReceiptStatus.notSeen);

  static AnnouncementReceipt fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return AnnouncementReceipt(
      userId: s(m['userId']),
      displayName: s(m['displayName'], 'Member'),
      seen: b(m['seen']),
      acknowledged: b(m['acknowledged']),
      seenAt: tsOrNull(m['seenAt']),
      acknowledgedAt: tsOrNull(m['acknowledgedAt']),
    );
  }
}

/// Merge group members with receipts into a full status list for admins.
List<({String userId, String name, ReceiptStatus status, DateTime? at})> receiptStatuses(
  Announcement a,
  List<({String userId, String name})> members,
  List<AnnouncementReceipt> receipts,
) {
  final byUser = {for (final r in receipts) r.userId: r};
  final targets = members.where((m) => m.userId != a.authorId && (a.audience == 'all' || a.targetUserIds.contains(m.userId)));
  final rows = targets.map((m) {
    final r = byUser[m.userId];
    final st = r?.status ?? ReceiptStatus.notSeen;
    return (userId: m.userId, name: m.name, status: st, at: r?.acknowledgedAt ?? r?.seenAt);
  }).toList();
  rows.sort((x, y) => x.status.index.compareTo(y.status.index) == 0 ? x.name.compareTo(y.name) : x.status.index.compareTo(y.status.index));
  return rows;
}
