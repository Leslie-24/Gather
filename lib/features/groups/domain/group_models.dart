import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/utils/firestore_x.dart';

enum GroupType {
  family('family', 'Family', Icons.cottage_outlined),
  choir('choir', 'Church choir', Icons.music_note_outlined),
  cooperative('cooperative', 'Cooperative', Icons.handshake_outlined),
  classCommittee('class_committee', 'Class committee', Icons.school_outlined),
  other('other', 'Other', Icons.groups_2_outlined);

  const GroupType(this.value, this.label, this.icon);
  final String value;
  final String label;
  final IconData icon;

  static GroupType parse(String? v) => GroupType.values.firstWhere((t) => t.value == v, orElse: () => GroupType.other);
}

enum MemberRole {
  owner('owner', 'Owner'),
  admin('admin', 'Administrator'),
  member('member', 'Member');

  const MemberRole(this.value, this.label);
  final String value;
  final String label;

  bool get isAdmin => this == owner || this == admin;

  static MemberRole parse(String? v) => MemberRole.values.firstWhere((r) => r.value == v, orElse: () => MemberRole.member);
}

class GroupSettings {
  const GroupSettings({this.confirmationLeadHours = 24, this.membersCanCreateEvents = true});
  final int confirmationLeadHours;
  final bool membersCanCreateEvents;

  static GroupSettings fromMap(Json m) =>
      GroupSettings(confirmationLeadHours: n(m['confirmationLeadHours'], 24), membersCanCreateEvents: b(m['membersCanCreateEvents'], true));

  Json toMap() => {'confirmationLeadHours': confirmationLeadHours, 'membersCanCreateEvents': membersCanCreateEvents};
}

class Group {
  const Group({
    required this.id,
    required this.name,
    required this.type,
    required this.description,
    required this.ownerId,
    required this.memberCount,
    this.photoUrl,
    this.reliabilityScore,
    this.settings = const GroupSettings(),
    this.createdAt,
  });

  final String id;
  final String name;
  final GroupType type;
  final String description;
  final String ownerId;
  final int memberCount;
  final String? photoUrl;
  final double? reliabilityScore;
  final GroupSettings settings;
  final DateTime? createdAt;

  static Group fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Group(
      id: d.id,
      name: s(m['name'], 'Group'),
      type: GroupType.parse(sn(m['type'])),
      description: s(m['description']),
      ownerId: s(m['ownerId']),
      memberCount: n(m['memberCount'], 1),
      photoUrl: sn(m['photoUrl']),
      reliabilityScore: dn(m['reliabilityScore']),
      settings: GroupSettings.fromMap(mapOf(m['settings'])),
      createdAt: tsOrNull(m['createdAt']),
    );
  }
}

class Membership {
  const Membership({
    required this.groupId,
    required this.userId,
    required this.role,
    required this.displayName,
    required this.groupName,
    required this.groupType,
    this.photoUrl,
    this.email,
    this.joinedAt,
  });

  final String groupId;
  final String userId;
  final MemberRole role;
  final String displayName;
  final String groupName;
  final GroupType groupType;
  final String? photoUrl;
  final String? email;
  final DateTime? joinedAt;

  static Membership fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Membership(
      groupId: s(m['groupId']),
      userId: s(m['userId']),
      role: MemberRole.parse(sn(m['role'])),
      displayName: s(m['displayName'], 'Member'),
      groupName: s(m['groupName'], 'Group'),
      groupType: GroupType.parse(sn(m['groupType'])),
      photoUrl: sn(m['photoUrl']),
      email: sn(m['email']),
      joinedAt: tsOrNull(m['joinedAt']),
    );
  }
}

class Invitation {
  const Invitation({
    required this.id,
    required this.kind,
    required this.groupId,
    required this.groupName,
    required this.groupType,
    required this.invitedByName,
    required this.status,
    required this.expiresAt,
    this.code,
    this.email,
    this.note,
    this.useCount = 0,
    this.maxUses = 1,
    this.createdAt,
  });

  final String id;
  final String kind;
  final String groupId;
  final String groupName;
  final GroupType groupType;
  final String invitedByName;
  final String status;
  final DateTime expiresAt;
  final String? code;
  final String? email;
  final String? note;
  final int useCount;
  final int maxUses;
  final DateTime? createdAt;

  bool get isExpired => expiresAt.isBefore(DateTime.now());

  static Invitation fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return Invitation(
      id: d.id,
      kind: s(m['kind'], 'code'),
      groupId: s(m['groupId']),
      groupName: s(m['groupName'], 'Group'),
      groupType: GroupType.parse(sn(m['groupType'])),
      invitedByName: s(m['invitedByName'], 'Someone'),
      status: s(m['status'], 'active'),
      expiresAt: ts(m['expiresAt']),
      code: sn(m['code']),
      email: sn(m['email']),
      note: sn(m['note']),
      useCount: n(m['useCount']),
      maxUses: n(m['maxUses'], 1),
      createdAt: tsOrNull(m['createdAt']),
    );
  }
}

class ActivityLog {
  const ActivityLog({
    required this.id,
    required this.groupId,
    required this.type,
    required this.message,
    required this.actorName,
    this.actorId,
    this.occurrenceId,
    this.createdAt,
  });

  final String id;
  final String groupId;
  final String type;
  final String message;
  final String actorName;
  final String? actorId;
  final String? occurrenceId;
  final DateTime? createdAt;

  static ActivityLog fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return ActivityLog(
      id: d.id,
      groupId: s(m['groupId']),
      type: s(m['type']),
      message: s(m['message']),
      actorName: s(m['actorName'], 'Someone'),
      actorId: sn(m['actorId']),
      occurrenceId: sn(m['occurrenceId']),
      createdAt: tsOrNull(m['createdAt']),
    );
  }
}
