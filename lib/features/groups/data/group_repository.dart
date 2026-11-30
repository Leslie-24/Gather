import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_exception.dart';
import '../../../core/services/firebase_providers.dart';
import '../../../core/utils/firestore_x.dart';
import '../../../core/utils/inline_image.dart';
import '../../../core/utils/streams.dart';
import '../../authentication/data/auth_repository.dart';
import '../domain/group_models.dart';

class GroupRepository {
  GroupRepository(this._db, this._fn);

  final FirebaseFirestore _db;
  final Callables _fn;

  CollectionReference<Json> get _memberships => _db.collection('memberships');

  Stream<List<Membership>> watchMyMemberships(String uid) => _memberships
      .where('userId', isEqualTo: uid)
      .snapshots()
      .map((q) => q.docs.map(Membership.fromDoc).toList()..sort((a, b) => a.groupName.toLowerCase().compareTo(b.groupName.toLowerCase())));

  Stream<Group?> watchGroup(String groupId) => _db.collection('groups').doc(groupId).snapshots().map((d) => d.exists ? Group.fromDoc(d) : null);

  Stream<List<Group>> watchGroups(List<String> ids) => combineLatestLists(ids.map((id) => watchGroup(id).map((g) => g == null ? <Group>[] : [g])).toList());

  Stream<List<Membership>> watchMembers(String groupId) =>
      _memberships.where('groupId', isEqualTo: groupId).orderBy('displayName').snapshots().map((q) => q.docs.map(Membership.fromDoc).toList());

  Stream<List<Invitation>> watchMyInvites(String email) => _db
      .collection('invitations')
      .where('kind', isEqualTo: 'email')
      .where('email', isEqualTo: email.toLowerCase())
      .where('status', isEqualTo: 'active')
      .snapshots()
      .map((q) => q.docs.map(Invitation.fromDoc).where((i) => !i.isExpired).toList());

  Stream<List<Invitation>> watchGroupInvites(String groupId) => _db
      .collection('invitations')
      .where('groupId', isEqualTo: groupId)
      .where('status', isEqualTo: 'active')
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((q) => q.docs.map(Invitation.fromDoc).toList());

  Stream<List<ActivityLog>> watchActivity(List<String> groupIds, {int perGroup = 10}) => combineLatestLists(
    groupIds
        .map(
          (g) => _db
              .collection('activityLogs')
              .where('groupId', isEqualTo: g)
              .orderBy('createdAt', descending: true)
              .limit(perGroup)
              .snapshots()
              .map((q) => q.docs.map(ActivityLog.fromDoc).toList()),
        )
        .toList(),
  ).map((l) => l..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0))));

  Future<String> createGroup({required String name, required GroupType type, String description = ''}) async {
    final r = await _fn.call('createGroup', {'name': name, 'type': type.value, 'description': description});
    return r['groupId'] as String;
  }

  Future<void> updateGroup(String groupId, {required String name, required GroupType type, required String description, GroupSettings? settings}) async {
    final ref = _db.collection('groups').doc(groupId);
    try {
      final before = (await ref.get()).data() ?? const {};
      await ref.update({
        'name': name.trim(),
        'type': type.value,
        'description': description.trim(),
        if (settings != null) 'settings': settings.toMap(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      final nameChanged = before['name'] != name.trim();
      if (nameChanged || before['type'] != type.value) {
        await _fn.backend.hooks.afterGroupUpdated(groupId, name: name.trim(), type: type.value, nameChanged: nameChanged);
      }
    } catch (e) {
      throw AppException.from(e);
    }
  }

  /// Stores a downscaled cover JPEG inline (Cloud Storage needs the paid plan).
  Future<void> uploadCover(String groupId, Uint8List bytes) async {
    final uri = bytesToDataUri(bytes);
    try {
      await _db.collection('groups').doc(groupId).update({'photoUrl': uri, 'updatedAt': FieldValue.serverTimestamp()});
    } catch (e) {
      throw AppException.from(e);
    }
  }

  Future<({String code, String link})> createInviteCode(String groupId, {int days = 7, int maxUses = 50}) async {
    final r = await _fn.call('createInviteCode', {'groupId': groupId, 'expiresInDays': days, 'maxUses': maxUses});
    return (code: r['code'] as String, link: r['link'] as String);
  }

  Future<bool> inviteByEmail(String groupId, String email, {String note = ''}) async {
    final r = await _fn.call('inviteByEmail', {'groupId': groupId, 'email': email.trim(), 'note': note});
    return r['alreadyInvited'] == true;
  }

  Future<({String groupId, bool alreadyMember})> joinWithCode(String code) async {
    final r = await _fn.call('joinGroupWithCode', {'code': code});
    return (groupId: r['groupId'] as String, alreadyMember: r['alreadyMember'] == true);
  }

  Future<String> respondToInvite(String invitationId, bool accept) async {
    final r = await _fn.call('respondToInvite', {'invitationId': invitationId, 'accept': accept});
    return r['groupId'] as String;
  }

  Future<void> revokeInvite(String invitationId) => _fn.call('revokeInvite', {'invitationId': invitationId});
  Future<void> leaveGroup(String groupId) => _fn.call('leaveGroup', {'groupId': groupId});
  Future<void> removeMember(String groupId, String userId) => _fn.call('removeMember', {'groupId': groupId, 'userId': userId});
  Future<void> setRole(String groupId, String userId, MemberRole role) => _fn.call('setMemberRole', {'groupId': groupId, 'userId': userId, 'role': role.value});
  Future<void> transferOwnership(String groupId, String userId) => _fn.call('transferOwnership', {'groupId': groupId, 'userId': userId});
  Future<void> deleteGroup(String groupId) => _fn.call('deleteGroup', {'groupId': groupId});
}

final groupRepositoryProvider = Provider<GroupRepository>((ref) => GroupRepository(ref.watch(firestoreProvider), ref.watch(callablesProvider)));

final myMembershipsProvider = StreamProvider<List<Membership>>((ref) {
  final uid = ref.watch(currentUidProvider);
  if (uid == null) return Stream.value(const []);
  return ref.watch(groupRepositoryProvider).watchMyMemberships(uid);
});

/// Group ids of the signed-in user (stable order).
final myGroupIdsProvider = Provider<List<String>>((ref) {
  final ms = ref.watch(myMembershipsProvider).asData?.value ?? const [];
  return ms.map((m) => m.groupId).toList()..sort();
});

final myGroupsProvider = StreamProvider<List<Group>>((ref) {
  final ids = ref.watch(myGroupIdsProvider);
  return ref.watch(groupRepositoryProvider).watchGroups(ids);
});

final groupProvider = StreamProvider.family<Group?, String>((ref, id) => ref.watch(groupRepositoryProvider).watchGroup(id));

final groupMembersProvider = StreamProvider.family<List<Membership>, String>((ref, id) => ref.watch(groupRepositoryProvider).watchMembers(id));

final myMembershipProvider = Provider.family<Membership?, String>((ref, groupId) {
  final ms = ref.watch(myMembershipsProvider).asData?.value ?? const [];
  for (final m in ms) {
    if (m.groupId == groupId) return m;
  }
  return null;
});

final myInvitesProvider = StreamProvider<List<Invitation>>((ref) {
  final email = ref.watch(authStateProvider).asData?.value?.email;
  if (email == null) return Stream.value(const []);
  return ref.watch(groupRepositoryProvider).watchMyInvites(email);
});

final groupInvitesProvider = StreamProvider.family<List<Invitation>, String>((ref, id) => ref.watch(groupRepositoryProvider).watchGroupInvites(id));

final activityProvider = StreamProvider<List<ActivityLog>>((ref) {
  final ids = ref.watch(myGroupIdsProvider);
  return ref.watch(groupRepositoryProvider).watchActivity(ids, perGroup: 5);
});

final groupActivityProvider = StreamProvider.family<List<ActivityLog>, String>(
  (ref, id) => ref.watch(groupRepositoryProvider).watchActivity([id], perGroup: 30),
);
