/// Client-side Gather backend (Firebase Spark / free plan).
///
/// Everything that used to run in Cloud Functions now runs here, on the
/// signed-in member's device, against Firestore directly. Security rules
/// (firebase/firestore.rules) enforce who may write what; these services
/// enforce the business rules and keep denormalised data consistent.
library;

import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

typedef Json = Map<String, dynamic>;

abstract final class Col {
  static const users = 'users';
  static const groups = 'groups';
  static const memberships = 'memberships';
  static const invitations = 'invitations';
  static const events = 'events';
  static const occurrences = 'eventOccurrences';
  static const responsibilities = 'responsibilities';
  static const handovers = 'responsibilityHandovers';
  static const attendance = 'eventAttendance';
  static const tasks = 'eventTasks';
  static const reports = 'eventReports';
  static const feedback = 'eventFeedback';
  static const memberAvailability = 'memberAvailability';
  static const proposals = 'availabilityProposals';
  static const proposalResponses = 'availabilityResponses';
  static const announcements = 'announcements';
  static const receipts = 'announcementReceipts';
  static const activity = 'activityLogs';
  static const locks = 'userSchedulingLocks';
}

String membershipId(String groupId, String userId) => '${groupId}_$userId';

/// A business-rule failure. Mapped to a user-facing message by AppException.
class BackendError implements Exception {
  const BackendError(this.code, this.message, {this.conflicts = const [], this.subject});
  final String code;
  final String message;

  /// Populated for code == 'schedule-conflict'.
  final List<Json> conflicts;

  /// Who is busy ("You", "Elena", …), for re-wording conflict messages.
  final String? subject;

  @override
  String toString() => message;
}

/// Who is calling and when. `now` is injectable for tests.
class Ctx {
  Ctx({required this.db, required this.uid, this.email, this.emailVerified = false, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final FirebaseFirestore db;
  final String uid;
  final String? email;
  final bool emailVerified;
  final DateTime Function() _clock;

  DateTime get now => _clock();
  int get nowMs => now.millisecondsSinceEpoch;

  CollectionReference<Json> col(String name) => db.collection(name);
  DocumentReference<Json> doc(String col, String id) => db.collection(col).doc(id);
}

/* ------------------------------- validation ------------------------------- */

String vStr(Object? v, String field, {int min = 1, int max = 500, bool optional = false}) {
  if (v == null || v == '') {
    if (optional) return '';
    throw BackendError('invalid-argument', '$field is required.');
  }
  if (v is! String) throw BackendError('invalid-argument', '$field must be text.');
  final t = v.trim();
  if (t.length < min && !(optional && t.isEmpty)) throw BackendError('invalid-argument', '$field is too short.');
  if (t.length > max) throw BackendError('invalid-argument', '$field is too long (max $max).');
  return t;
}

final _idPattern = RegExp(r'^[A-Za-z0-9_-]+$');

String? vOptId(Object? v, String field) {
  if (v == null || v == '') return null;
  if (v is! String || v.length > 128 || !_idPattern.hasMatch(v)) throw BackendError('invalid-argument', '$field is invalid.');
  return v;
}

String vId(Object? v, String field) {
  final r = vOptId(v, field);
  if (r == null) throw BackendError('invalid-argument', '$field is required.');
  return r;
}

/// Accepts epoch millis, DateTime, Timestamp or ISO string.
DateTime? vDate(Object? v, String field, {bool optional = false}) {
  if (v == null || v == '') {
    if (optional) return null;
    throw BackendError('invalid-argument', '$field is required.');
  }
  final d = switch (v) {
    final num n => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
    final DateTime d => d,
    final Timestamp t => t.toDate(),
    final String s => DateTime.tryParse(s),
    _ => null,
  };
  if (d == null) throw BackendError('invalid-argument', '$field is not a valid date.');
  return d;
}

T vOneOf<T extends String>(Object? v, String field, List<T> allowed, [T? fallback]) {
  if (v == null && fallback != null) return fallback;
  for (final a in allowed) {
    if (a == v) return a;
  }
  throw BackendError('invalid-argument', '$field must be one of ${allowed.join(', ')}.');
}

/* ------------------------------- memberships ------------------------------- */

bool isAdminRole(Object? role) => role == 'owner' || role == 'admin';

Future<Json?> getMembership(Ctx c, String groupId, String userId) async {
  final s = await c.doc(Col.memberships, membershipId(groupId, userId)).get();
  return s.exists ? s.data() : null;
}

Future<Json> requireMember(Ctx c, String groupId, [String? userId]) async {
  final m = await getMembership(c, groupId, userId ?? c.uid);
  if (m == null) throw const BackendError('permission-denied', 'You are not a member of this group.');
  return m;
}

Future<Json> requireAdmin(Ctx c, String groupId) async {
  final m = await requireMember(c, groupId);
  if (!isAdminRole(m['role'])) throw const BackendError('permission-denied', 'Only group administrators can do this.');
  return m;
}

Future<List<String>> groupMemberIds(Ctx c, String groupId) async {
  final q = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).get();
  return q.docs.map((d) => d.data()['userId'] as String).toList();
}

Future<List<String>> groupAdminIds(Ctx c, String groupId) async {
  final q = await c.col(Col.memberships).where('groupId', isEqualTo: groupId).where('role', whereIn: ['owner', 'admin']).get();
  return q.docs.map((d) => d.data()['userId'] as String).toList();
}

/* --------------------------------- helpers --------------------------------- */

DateTime tsDate(Object? v) => switch (v) {
  final Timestamp t => t.toDate(),
  final DateTime d => d,
  final num n => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
  _ => DateTime.fromMillisecondsSinceEpoch(0),
};

int tsMs(Object? v) => tsDate(v).millisecondsSinceEpoch;

Json jsonOf(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

const _codeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no 0/O/1/I/L
final _rng = Random.secure();

String generateInviteCode([int len = 8]) => List.generate(len, (_) => _codeAlphabet[_rng.nextInt(_codeAlphabet.length)]).join();

/// Firestore document ids may not contain '/'; keep dedupe keys short and safe.
String safeKey(String k) {
  final s = k.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return s.length > 400 ? s.substring(0, 400) : s;
}

/// Writes in chunks so large cascades stay under the per-commit limits.
Future<void> commitInChunks(FirebaseFirestore db, List<void Function(WriteBatch)> ops, {int size = 400}) async {
  for (var i = 0; i < ops.length; i += size) {
    final batch = db.batch();
    for (final op in ops.sublist(i, min(i + size, ops.length))) {
      op(batch);
    }
    await batch.commit();
  }
}
