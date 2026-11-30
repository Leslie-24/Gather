import 'package:cloud_firestore/cloud_firestore.dart';

import 'core.dart';
import 'notify.dart';
import 'schedule_book.dart';

const groupTypes = ['family', 'choir', 'cooperative', 'class_committee', 'other'];

/// Collections whose documents carry a groupId and die with the group.
/// Memberships are deleted last because the security rules use them.
const groupScoped = [
  Col.invitations,
  Col.responsibilities,
  Col.handovers,
  Col.attendance,
  Col.tasks,
  Col.reports,
  Col.feedback,
  Col.proposalResponses,
  Col.proposals,
  Col.receipts,
  Col.announcements,
  Col.occurrences,
  Col.events,
  Col.activity,
];

class GroupsService {
  GroupsService(this.c);
  final Ctx c;

  Future<({String displayName, String? photoUrl, String? email})> _profile() async {
    final u = await c.doc(Col.users, c.uid).get();
    final d = u.data() ?? const {};
    final name = d['displayName'] as String?;
    return (displayName: (name == null || name.isEmpty) ? 'Member' : name, photoUrl: d['photoUrl'] as String?, email: (d['email'] as String?) ?? c.email);
  }

  Future<Json> createGroup(Json data) async {
    final name = vStr(data['name'], 'Group name', min: 2, max: 80);
    final type = vOneOf(data['type'], 'Group type', groupTypes, 'other');
    final description = vStr(data['description'], 'Description', optional: true, max: 500);
    final p = await _profile();
    final groupRef = c.col(Col.groups).doc();
    final batch = c.db.batch();
    batch.set(groupRef, {
      'name': name,
      'type': type,
      'description': description,
      'photoUrl': null,
      'ownerId': c.uid,
      'memberCount': 1,
      'reliabilityScore': null,
      'settings': {'confirmationLeadHours': 24, 'membersCanCreateEvents': true},
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    batch.set(c.doc(Col.memberships, membershipId(groupRef.id, c.uid)), {
      'groupId': groupRef.id,
      'userId': c.uid,
      'role': 'owner',
      'displayName': p.displayName,
      'photoUrl': p.photoUrl,
      'email': p.email,
      'groupName': name,
      'groupType': type,
      'inviteId': null,
      'joinedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    await logActivity(c, groupId: groupRef.id, actorName: p.displayName, type: 'group_created', message: '${p.displayName} created $name');
    return {'groupId': groupRef.id};
  }

  Future<Json> createInviteCode(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final m = await requireAdmin(c, groupId);
    final days = ((data['expiresInDays'] as num?)?.toInt() ?? 7).clamp(1, 30);
    final maxUses = ((data['maxUses'] as num?)?.toInt() ?? 50).clamp(1, 500);
    var code = generateInviteCode();
    for (var i = 0; i < 5; i++) {
      if (!(await c.doc(Col.invitations, code).get()).exists) break;
      code = generateInviteCode();
    }
    final expires = c.now.add(Duration(days: days));
    // The code IS the document id, so joining needs a single document read.
    await c.doc(Col.invitations, code).set({
      'kind': 'code',
      'code': code,
      'groupId': groupId,
      'groupName': m['groupName'],
      'groupType': m['groupType'],
      'createdBy': c.uid,
      'invitedByName': m['displayName'],
      'email': null,
      'status': 'active',
      'maxUses': maxUses,
      'useCount': 0,
      'expiresAt': Timestamp.fromDate(expires),
      'createdAt': FieldValue.serverTimestamp(),
    });
    return {'invitationId': code, 'code': code, 'link': 'gather://open/join?code=$code', 'expiresAt': expires.millisecondsSinceEpoch};
  }

  Future<Json> inviteByEmail(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final email = vStr(data['email'], 'Email', max: 254).toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) throw const BackendError('invalid-argument', 'Enter a valid email address.');
    final note = vStr(data['note'], 'Note', optional: true, max: 200);
    final m = await requireAdmin(c, groupId);
    final existing = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).where('email', isEqualTo: email).limit(1).get();
    if (existing.docs.isNotEmpty) throw const BackendError('already-exists', 'That person is already a member.');
    final pending = await c
        .col(Col.invitations)
        .where('groupId', isEqualTo: groupId)
        .where('email', isEqualTo: email)
        .where('status', isEqualTo: 'active')
        .limit(1)
        .get();
    if (pending.docs.isNotEmpty) return {'invitationId': pending.docs.first.id, 'alreadyInvited': true};
    final ref = c.col(Col.invitations).doc();
    await ref.set({
      'kind': 'email',
      'code': null,
      'groupId': groupId,
      'groupName': m['groupName'],
      'groupType': m['groupType'],
      'createdBy': c.uid,
      'invitedByName': m['displayName'],
      'email': email,
      'note': note,
      'status': 'active',
      'maxUses': 1,
      'useCount': 0,
      'expiresAt': Timestamp.fromDate(c.now.add(const Duration(days: 30))),
      'createdAt': FieldValue.serverTimestamp(),
    });
    final users = await c.col(Col.users).where('email', isEqualTo: email).limit(1).get();
    if (users.docs.isNotEmpty) {
      await notify(
        c,
        userIds: [users.docs.first.id],
        type: 'group_invite',
        title: 'Invitation to ${m['groupName']}',
        body: '${m['displayName']} invited you to join ${m['groupName']}.',
        route: '/groups?tab=invites',
        groupId: groupId,
        dedupeKey: 'invite_${ref.id}',
      );
    }
    return {'invitationId': ref.id, 'alreadyInvited': false};
  }

  Json _memberDoc(String groupId, String groupName, String groupType, String inviteId, ({String displayName, String? photoUrl, String? email}) p) => {
    'groupId': groupId,
    'userId': c.uid,
    'role': 'member',
    'displayName': p.displayName,
    'photoUrl': p.photoUrl,
    'email': p.email,
    'groupName': groupName,
    'groupType': groupType,
    'inviteId': inviteId,
    'joinedAt': FieldValue.serverTimestamp(),
  };

  Future<Json> joinGroupWithCode(Json data) async {
    final code = vStr(data['code'], 'Invitation code', min: 4, max: 16).toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final invRef = c.doc(Col.invitations, code);
    final p = await _profile();
    final res = await c.db.runTransaction((tx) async {
      final inv = await tx.get(invRef);
      if (!inv.exists || inv.data()!['kind'] != 'code') throw const BackendError('not-found', 'That invitation code is not valid.');
      final d = inv.data()!;
      if (d['status'] != 'active') throw const BackendError('failed-precondition', 'This invitation is no longer active.');
      if (tsMs(d['expiresAt']) < c.nowMs) throw const BackendError('deadline-exceeded', 'This invitation has expired.');
      if ((d['useCount'] as num) >= (d['maxUses'] as num)) throw const BackendError('resource-exhausted', 'This invitation has reached its limit.');
      final groupId = d['groupId'] as String;
      final memRef = c.doc(Col.memberships, membershipId(groupId, c.uid));
      final mem = await tx.get(memRef);
      if (mem.exists) return (groupId: groupId, alreadyMember: true, groupName: d['groupName'] as String? ?? '');
      tx.set(memRef, _memberDoc(groupId, d['groupName'] as String? ?? 'Group', d['groupType'] as String? ?? 'other', code, p));
      tx.update(invRef, {'useCount': FieldValue.increment(1)});
      tx.update(c.doc(Col.groups, groupId), {'memberCount': FieldValue.increment(1), 'updatedAt': FieldValue.serverTimestamp()});
      return (groupId: groupId, alreadyMember: false, groupName: d['groupName'] as String? ?? '');
    });
    if (!res.alreadyMember) {
      await logActivity(c, groupId: res.groupId, actorName: p.displayName, type: 'member_joined', message: '${p.displayName} joined the group');
      await notify(
        c,
        userIds: await groupAdminIds(c, res.groupId),
        exclude: [c.uid],
        type: 'group_joined',
        title: 'New member',
        body: '${p.displayName} joined ${res.groupName}.',
        route: '/groups/${res.groupId}?tab=members',
        groupId: res.groupId,
      );
    }
    return {'groupId': res.groupId, 'alreadyMember': res.alreadyMember};
  }

  Future<Json> respondToInvite(Json data) async {
    final invitationId = vId(data['invitationId'], 'invitationId');
    final accept = data['accept'] == true;
    final invRef = c.doc(Col.invitations, invitationId);
    final p = await _profile();
    final res = await c.db.runTransaction((tx) async {
      final inv = await tx.get(invRef);
      if (!inv.exists) throw const BackendError('not-found', 'Invitation not found.');
      final d = inv.data()!;
      final email = c.email?.toLowerCase();
      if (d['kind'] != 'email' || email == null || d['email'] != email) {
        throw const BackendError('permission-denied', 'This invitation was sent to a different email.');
      }
      if (accept && !c.emailVerified) throw const BackendError('failed-precondition', 'Verify your email address before accepting invitations.');
      if (d['status'] != 'active') throw const BackendError('failed-precondition', 'This invitation is no longer active.');
      final groupId = d['groupId'] as String;
      if (!accept) {
        tx.update(invRef, {'status': 'declined', 'respondedAt': FieldValue.serverTimestamp()});
        return (groupId: groupId, joined: false);
      }
      final memRef = c.doc(Col.memberships, membershipId(groupId, c.uid));
      final mem = await tx.get(memRef);
      tx.update(invRef, {'status': 'accepted', 'useCount': 1, 'respondedAt': FieldValue.serverTimestamp()});
      if (mem.exists) return (groupId: groupId, joined: false);
      tx.set(memRef, _memberDoc(groupId, d['groupName'] as String? ?? 'Group', d['groupType'] as String? ?? 'other', invitationId, p));
      tx.update(c.doc(Col.groups, groupId), {'memberCount': FieldValue.increment(1), 'updatedAt': FieldValue.serverTimestamp()});
      return (groupId: groupId, joined: true);
    });
    if (res.joined) {
      await logActivity(c, groupId: res.groupId, actorName: p.displayName, type: 'member_joined', message: '${p.displayName} accepted an invitation');
    }
    return {'groupId': res.groupId, 'joined': res.joined};
  }

  Future<Json> revokeInvite(Json data) async {
    final invitationId = vId(data['invitationId'], 'invitationId');
    final ref = c.doc(Col.invitations, invitationId);
    final inv = await ref.get();
    if (!inv.exists) throw const BackendError('not-found', 'Invitation not found.');
    await requireAdmin(c, inv.data()!['groupId'] as String);
    await ref.update({'status': 'revoked'});
    return {'ok': true};
  }

  /// Future responsibilities of a departing member are released and flagged
  /// so the rescue workflow finds a replacement. Runs BEFORE the membership is
  /// removed (the rules need it to authorise these writes).
  Future<void> _releaseFutureResponsibilities(String groupId, String userId, String name) async {
    final q = await c
        .col(Col.responsibilities)
        .where('groupId', isEqualTo: groupId)
        .where('userId', isEqualTo: userId)
        .where('active', isEqualTo: true)
        .where('endAt', isGreaterThan: Timestamp.fromDate(c.now))
        .get();
    for (final r in q.docs) {
      final occRef = c.doc(Col.occurrences, r.data()['occurrenceId'] as String);
      final role = r.data()['role'] as String;
      await c.db.runTransaction((tx) async {
        final occ = await tx.get(occRef);
        final book = ScheduleBook(c, tx);
        await book.load([userId]);
        if (occ.exists) {
          final upd = <String, dynamic>{'updatedAt': FieldValue.serverTimestamp()};
          if (role == 'primary' && occ.data()!['primaryId'] == userId) {
            upd['primaryId'] = null;
            upd['primaryName'] = null;
            upd['responsibilityStatus'] = 'replacement_needed';
            upd['rescue.replacementNeededNotified'] = false;
          } else if (role == 'backup' && occ.data()!['backupId'] == userId) {
            upd['backupId'] = null;
            upd['backupName'] = null;
          }
          tx.update(occRef, upd);
        }
        tx.update(r.reference, {'active': false});
        book.hold(occRef.id, role, null, s: 0, e: 0, title: '', groupName: '', groupId: groupId);
        book.write();
      });
    }
    if (q.docs.isNotEmpty) {
      final n = q.docs.length;
      await notify(
        c,
        userIds: await groupAdminIds(c, groupId),
        exclude: [userId],
        type: 'replacement_needed',
        title: 'Responsibilities need new owners',
        body: '$name left the group and held $n upcoming responsibilit${n == 1 ? 'y' : 'ies'}.',
        route: '/groups/$groupId',
        groupId: groupId,
      );
    }
  }

  Future<void> _removeMembership(String groupId, String userId) async {
    final batch = c.db.batch();
    batch.update(c.doc(Col.groups, groupId), {'memberCount': FieldValue.increment(-1), 'updatedAt': FieldValue.serverTimestamp()});
    batch.delete(c.doc(Col.memberships, membershipId(groupId, userId)));
    await batch.commit();
  }

  Future<Json> leaveGroup(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final m = await requireMember(c, groupId);
    if (m['role'] == 'owner') {
      final others = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).limit(2).get();
      if (others.docs.length > 1) throw const BackendError('failed-precondition', 'Transfer ownership to another member before leaving.');
      await deleteGroupCascade(groupId);
      return {'deleted': true};
    }
    final name = m['displayName'] as String? ?? 'Member';
    await _releaseFutureResponsibilities(groupId, c.uid, name);
    await logActivity(c, groupId: groupId, actorName: name, type: 'member_left', message: '$name left the group');
    await _removeMembership(groupId, c.uid);
    return {'deleted': false};
  }

  Future<Json> removeMember(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final userId = vId(data['userId'], 'userId');
    if (userId == c.uid) throw const BackendError('invalid-argument', "Use 'Leave group' to remove yourself.");
    final actor = await requireAdmin(c, groupId);
    final target = await getMembership(c, groupId, userId);
    if (target == null) throw const BackendError('not-found', 'That person is not a member.');
    if (target['role'] == 'owner') throw const BackendError('permission-denied', 'The group owner cannot be removed.');
    if (target['role'] == 'admin' && actor['role'] != 'owner') throw const BackendError('permission-denied', 'Only the owner can remove administrators.');
    await _releaseFutureResponsibilities(groupId, userId, target['displayName'] as String? ?? 'A member');
    await _removeMembership(groupId, userId);
    final an = actor['displayName'] as String? ?? 'Admin';
    await logActivity(c, groupId: groupId, actorName: an, type: 'member_removed', message: '$an removed ${target['displayName']}');
    return {'ok': true};
  }

  Future<Json> setMemberRole(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final userId = vId(data['userId'], 'userId');
    final role = vOneOf(data['role'], 'role', ['admin', 'member']);
    final actor = await requireAdmin(c, groupId);
    final target = await getMembership(c, groupId, userId);
    if (target == null) throw const BackendError('not-found', 'That person is not a member.');
    if (target['role'] == 'owner') throw const BackendError('permission-denied', "Use ownership transfer to change the owner's role.");
    if (target['role'] == 'admin' && role == 'member' && actor['role'] != 'owner') {
      throw const BackendError('permission-denied', 'Only the owner can demote administrators.');
    }
    await c.doc(Col.memberships, membershipId(groupId, userId)).update({'role': role});
    final an = actor['displayName'] as String? ?? 'Admin';
    await logActivity(
      c,
      groupId: groupId,
      actorName: an,
      type: 'role_changed',
      message: '$an made ${target['displayName']} ${role == 'admin' ? 'an administrator' : 'a member'}',
    );
    return {'ok': true};
  }

  Future<Json> transferOwnership(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final userId = vId(data['userId'], 'userId');
    final actor = await requireMember(c, groupId);
    if (actor['role'] != 'owner') throw const BackendError('permission-denied', 'Only the owner can transfer ownership.');
    final target = await getMembership(c, groupId, userId);
    if (target == null || userId == c.uid) throw const BackendError('not-found', 'Choose another member.');
    final batch = c.db.batch();
    batch.update(c.doc(Col.memberships, membershipId(groupId, userId)), {'role': 'owner'});
    batch.update(c.doc(Col.memberships, membershipId(groupId, c.uid)), {'role': 'admin'});
    batch.update(c.doc(Col.groups, groupId), {'ownerId': userId, 'updatedAt': FieldValue.serverTimestamp()});
    await batch.commit();
    await logActivity(
      c,
      groupId: groupId,
      actorName: actor['displayName'] as String? ?? 'Owner',
      type: 'owner_changed',
      message: '${target['displayName']} is now the group owner',
    );
    return {'ok': true};
  }

  Future<Json> deleteGroup(Json data) async {
    final groupId = vId(data['groupId'], 'groupId');
    final m = await requireMember(c, groupId);
    if (m['role'] != 'owner') throw const BackendError('permission-denied', 'Only the owner can delete the group.');
    await deleteGroupCascade(groupId);
    return {'ok': true};
  }

  /// Owner-only cascade. Order matters: data first, then the group, then the
  /// other memberships and finally the owner's own membership (which the rules
  /// use to authorise every earlier delete).
  Future<void> deleteGroupCascade(String groupId) async {
    final holders = <String, Set<String>>{};
    final occ = await c.col(Col.occurrences).where('groupId', isEqualTo: groupId).get();
    for (final d in occ.docs) {
      for (final u in [d.data()['primaryId'], d.data()['backupId']]) {
        if (u is String) (holders[u] ??= {}).add(d.id);
      }
    }
    for (final col in groupScoped) {
      while (true) {
        final q = await c.col(col).where('groupId', isEqualTo: groupId).limit(400).get();
        if (q.docs.isEmpty) break;
        await commitInChunks(c.db, [for (final d in q.docs) (b) => b.delete(d.reference)]);
        if (q.docs.length < 400) break;
      }
    }
    // Lock entries of the group's occurrences.
    for (final entry in holders.entries) {
      try {
        await c.db.runTransaction((tx) async {
          final ref = c.doc(Col.locks, entry.key);
          final snap = await tx.get(ref);
          final items = jsonOf(snap.data()?['items']);
          items.removeWhere((k, v) => entry.value.contains(jsonOf(v)['occ']));
          tx.set(ref, {'items': items, 'updatedAt': FieldValue.serverTimestamp()});
        });
      } catch (_) {}
    }
    await c.doc(Col.groups, groupId).delete();
    final members = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).get();
    final others = members.docs.where((d) => d.data()['userId'] != c.uid).toList();
    if (others.isNotEmpty) await commitInChunks(c.db, [for (final d in others) (b) => b.delete(d.reference)]);
    await c.doc(Col.memberships, membershipId(groupId, c.uid)).delete();
  }
}
