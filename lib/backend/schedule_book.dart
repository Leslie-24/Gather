import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import 'core.dart';
import 'time.dart';

/// Concurrency-safe conflict detection without a server.
///
/// Each user has one lock document `userSchedulingLocks/{uid}` whose `items`
/// map holds every active responsibility of that user:
///   key = "{occurrenceId}_{primary|backup}"
///   value = {s, e (epoch ms), occ, role, title, groupName, groupId}
///
/// Every transaction that gives someone a responsibility READS that person's
/// lock document, checks the new interval against its items, and WRITES the
/// document back. Two simultaneous assignments for the same person therefore
/// touch the same document: Firestore lets one commit and retries the other,
/// and the retry sees the first assignment and reports the conflict.
class ScheduleBook {
  ScheduleBook(this.c, this.tx);
  final Ctx c;
  final Transaction tx;

  final Map<String, Map<String, Json>> _items = {};
  final Set<String> _dirty = {};

  DocumentReference<Json> _ref(String uid) => c.doc(Col.locks, uid);

  /// READ phase: must be called (for every user involved: old and new holders)
  /// before the transaction performs any write.
  Future<void> load(Iterable<String?> uids) async {
    for (final u in uids) {
      if (u == null || u.isEmpty || _items.containsKey(u)) continue;
      final snap = await tx.get(_ref(u));
      final raw = jsonOf(snap.data()?['items']);
      _items[u] = {for (final e in raw.entries) e.key: jsonOf(e.value)};
    }
  }

  bool isLoaded(String uid) => _items.containsKey(uid);

  /// Responsibilities of [uid] that overlap any candidate (ignoring the given occurrences).
  List<Json> conflicts(String uid, List<({String occ, int s, int e})> candidates, {Set<String> ignoreOcc = const {}}) {
    final items = _items[uid];
    if (items == null) throw StateError('Lock for $uid not loaded');
    final out = <Json>[];
    for (final it in items.values) {
      final occ = it['occ'] as String? ?? '';
      if (ignoreOcc.contains(occ)) continue;
      final s = (it['s'] as num).toInt();
      final e = (it['e'] as num).toInt();
      if (e <= c.nowMs) continue;
      for (final cand in candidates) {
        if (cand.occ == occ) continue;
        if (overlapsMs(cand.s, cand.e, s, e)) {
          out.add({
            'userId': uid,
            'occurrenceId': occ,
            'title': '',
            'groupName': '',
            'groupId': it['groupId'] ?? '',
            'role': it['role'] ?? 'primary',
            'startAt': s,
            'endAt': e,
            'candidateStart': cand.s,
          });
          break;
        }
      }
    }
    out.sort((a, b) => (a['startAt'] as int).compareTo(b['startAt'] as int));
    return out;
  }

  /// Throws a schedule-conflict error when [uid] is busy.
  void check(String uid, String name, List<({String occ, int s, int e})> candidates, {Set<String> ignoreOcc = const {}}) {
    final found = conflicts(uid, candidates, ignoreOcc: ignoreOcc);
    if (found.isNotEmpty) throw conflictError(found, name);
  }

  /// Sets (or clears, when [uid] is null) who holds [role] on [occId].
  /// Previous holders must have been loaded so their entry can be removed.
  void hold(
    String occId,
    String role,
    String? uid, {
    required int s,
    required int e,
    required String title,
    required String groupName,
    required String groupId,
  }) {
    final key = '${occId}_$role';
    for (final entry in _items.entries) {
      if (entry.value.remove(key) != null) _dirty.add(entry.key);
    }
    if (uid == null) return;
    final items = _items[uid];
    if (items == null) throw StateError('Lock for $uid not loaded');
    // Times only: titles and group names stay in the group's own documents, which
    // only its members can read. The conflict message is completed afterwards
    // (GatherBackend.call) for events the caller is allowed to see.
    items[key] = {'s': s, 'e': e, 'occ': occId, 'role': role, 'groupId': groupId};
    _dirty.add(uid);
  }

  /// Removes both roles of [occId] from every loaded lock.
  void release(String occId) {
    for (final entry in _items.entries) {
      final before = entry.value.length;
      entry.value.removeWhere((k, v) => v['occ'] == occId);
      if (entry.value.length != before) _dirty.add(entry.key);
    }
  }

  /// WRITE phase. Ended items are pruned. Every loaded lock is written (even if
  /// unchanged) so concurrent transactions on the same person serialize.
  void write() {
    final cutoff = c.nowMs - 86400000;
    for (final entry in _items.entries) {
      entry.value.removeWhere((k, v) => ((v['e'] as num?)?.toInt() ?? 0) < cutoff);
      tx.set(_ref(entry.key), {'items': entry.value, 'updatedAt': FieldValue.serverTimestamp()});
    }
  }
}

String formatConflictMessage(List<Json> conflicts, String name) {
  final c = conflicts.first;
  final f = DateFormat('EEE, MMM d h:mm a');
  final s = DateTime.fromMillisecondsSinceEpoch(c['startAt'] as int);
  final e = DateTime.fromMillisecondsSinceEpoch(c['endAt'] as int);
  final more = conflicts.length > 1 ? ' (+${conflicts.length - 1} more)' : '';
  final verb = name == 'You' ? 'are' : 'is';
  final title = c['title'] as String? ?? '';
  final what = title.isEmpty ? 'another commitment' : '"$title" in ${c['groupName']}';
  return '$name $verb already responsible for $what (${f.format(s)} – ${DateFormat('h:mm a').format(e)})$more.';
}

BackendError conflictError(List<Json> conflicts, String name) =>
    BackendError('schedule-conflict', formatConflictMessage(conflicts, name), conflicts: conflicts.take(10).toList(), subject: name);
