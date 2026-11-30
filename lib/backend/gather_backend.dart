import 'package:cloud_firestore/cloud_firestore.dart';

import 'availability.dart';
import 'core.dart';
import 'events.dart';
import 'groups.dart';
import 'hooks.dart';
import 'maintenance.dart';
import 'reports.dart';
import 'schedule_book.dart';
import 'responsibilities.dart';

typedef Handler = Future<Json> Function(Ctx c, Json data);

/// Entry point used by the repositories. Each named action is what used to be
/// an HTTPS callable Cloud Function; it now runs on-device against Firestore.
class GatherBackend {
  GatherBackend(this.db, this._ctx);
  final FirebaseFirestore db;
  final Ctx? Function() _ctx;

  Ctx get ctx {
    final c = _ctx();
    if (c == null) throw const BackendError('unauthenticated', 'You must be signed in.');
    return c;
  }

  static final Map<String, Handler> handlers = {
    // groups
    'createGroup': (c, d) => GroupsService(c).createGroup(d),
    'createInviteCode': (c, d) => GroupsService(c).createInviteCode(d),
    'inviteByEmail': (c, d) => GroupsService(c).inviteByEmail(d),
    'joinGroupWithCode': (c, d) => GroupsService(c).joinGroupWithCode(d),
    'respondToInvite': (c, d) => GroupsService(c).respondToInvite(d),
    'revokeInvite': (c, d) => GroupsService(c).revokeInvite(d),
    'leaveGroup': (c, d) => GroupsService(c).leaveGroup(d),
    'removeMember': (c, d) => GroupsService(c).removeMember(d),
    'setMemberRole': (c, d) => GroupsService(c).setMemberRole(d),
    'transferOwnership': (c, d) => GroupsService(c).transferOwnership(d),
    'deleteGroup': (c, d) => GroupsService(c).deleteGroup(d),
    // events
    'createEvent': (c, d) => EventsService(c).createEvent(d),
    'updateEvent': (c, d) => EventsService(c).updateEvent(d),
    'cancelEvent': (c, d) => EventsService(c).cancelEvent(d),
    'deleteEvent': (c, d) => EventsService(c).deleteEvent(d),
    // responsibilities
    'assignResponsibility': (c, d) => ResponsibilitiesService(c).assign(d),
    'confirmResponsibility': (c, d) => ResponsibilitiesService(c).confirm(d),
    'declineResponsibility': (c, d) => ResponsibilitiesService(c).decline(d),
    'claimResponsibility': (c, d) => ResponsibilitiesService(c).claim(d),
    'requestHandover': (c, d) => ResponsibilitiesService(c).requestHandover(d),
    'respondHandover': (c, d) => ResponsibilitiesService(c).respondHandover(d),
    'cancelHandover': (c, d) => ResponsibilitiesService(c).cancelHandover(d),
    // reports
    'completeOccurrence': (c, d) => ReportsService(c).completeOccurrence(d),
    'getGroupReliability': (c, d) => ReportsService(c).getGroupReliability(d),
    // availability
    'createAvailabilityProposal': (c, d) => AvailabilityService(c).createProposal(d),
    'finalizeAvailabilityProposal': (c, d) => AvailabilityService(c).finalizeProposal(d),
    'refreshAvailability': (c, d) => AvailabilityService(c).refresh(d),
    // account
    'deleteAccountData': (c, d) => deleteAccountData(c),
  };

  Future<Json> call(String name, [Json data = const {}]) async {
    final h = handlers[name];
    if (h == null) throw BackendError('not-found', 'Unknown action $name.');
    final c = ctx;
    try {
      return await h(c, data);
    } on BackendError catch (e) {
      if (e.code != 'schedule-conflict' || e.conflicts.isEmpty) rethrow;
      throw await describeConflicts(c, e);
    }
  }

  /// Lock documents hold times only. Fill in the clashing event's title and
  /// group when — and only when — the caller may read that occurrence (i.e.
  /// is a member of its group); otherwise it stays "another commitment".
  static Future<BackendError> describeConflicts(Ctx c, BackendError e) async {
    final out = <Json>[];
    for (final conflict in e.conflicts) {
      final x = Json.of(conflict);
      try {
        final o = await c.doc(Col.occurrences, x['occurrenceId'] as String).get();
        if (o.exists) {
          x['title'] = o.data()!['title'] ?? '';
          x['groupName'] = o.data()!['groupName'] ?? '';
        }
      } catch (_) {
        // Not a member of that group: keep the details private.
      }
      out.add(x);
    }
    return conflictError(out, e.subject ?? 'This member');
  }

  Hooks get hooks => Hooks(ctx);
  Maintenance get maintenance => Maintenance(ctx);
  AvailabilityService get availability => AvailabilityService(ctx);
}

/// Removes everything that belongs to the caller before the Auth account is
/// deleted. Owners of groups with other members must transfer ownership first.
Future<Json> deleteAccountData(Ctx c) async {
  final mem = await c.col(Col.memberships).where('userId', isEqualTo: c.uid).get();
  for (final m in mem.docs) {
    if (m.data()['role'] == 'owner') {
      final others = await c.col(Col.memberships).where('groupId', isEqualTo: m.data()['groupId']).limit(2).get();
      if (others.docs.length > 1) throw BackendError('failed-precondition', 'Transfer ownership of ${m.data()['groupName']} before deleting your account.');
    }
  }
  for (final m in mem.docs) {
    await GroupsService(c).leaveGroup({'groupId': m.data()['groupId']});
  }
  final user = c.doc(Col.users, c.uid);
  for (final sub in ['notifications', 'devices']) {
    while (true) {
      final q = await user.collection(sub).limit(400).get();
      if (q.docs.isEmpty) break;
      await commitInChunks(c.db, [for (final d in q.docs) (b) => b.delete(d.reference)]);
      if (q.docs.length < 400) break;
    }
  }
  await c.doc(Col.memberAvailability, c.uid).delete();
  await c.doc(Col.locks, c.uid).delete();
  await user.delete();
  return {'ok': true};
}
