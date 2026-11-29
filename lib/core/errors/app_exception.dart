import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// A conflicting responsibility returned by the backend conflict check.
class ScheduleConflict {
  const ScheduleConflict({required this.title, required this.groupName, required this.start, required this.end, required this.occurrenceId});

  final String title;
  final String groupName;
  final DateTime start;
  final DateTime end;
  final String occurrenceId;

  static ScheduleConflict fromMap(Map<dynamic, dynamic> m) => ScheduleConflict(
    title: (m['title'] ?? '') as String,
    groupName: (m['groupName'] ?? '') as String,
    start: DateTime.fromMillisecondsSinceEpoch((m['startAt'] as num).toInt()),
    end: DateTime.fromMillisecondsSinceEpoch((m['endAt'] as num).toInt()),
    occurrenceId: (m['occurrenceId'] ?? '') as String,
  );
}

/// User-presentable error. Never contains stack traces or server internals.
class AppException implements Exception {
  const AppException(this.message, {this.code, this.conflicts = const []});

  final String message;
  final String? code;
  final List<ScheduleConflict> conflicts;

  bool get isConflict => conflicts.isNotEmpty;

  @override
  String toString() => message;

  static AppException from(Object error) {
    if (error is AppException) return error;
    if (error is FirebaseFunctionsException) {
      final details = error.details;
      final conflicts = <ScheduleConflict>[];
      if (details is Map && details['conflicts'] is List) {
        for (final c in details['conflicts'] as List) {
          if (c is Map) conflicts.add(ScheduleConflict.fromMap(c));
        }
      }
      final msg = switch (error.code) {
        'unavailable' => 'You appear to be offline. Please try again when connected.',
        'internal' => error.message ?? 'Something went wrong. Please try again.',
        'not-found' when (error.message ?? '').toUpperCase() == 'NOT_FOUND' => 'The Gather backend is not deployed yet. See FIREBASE_SETUP.md.',
        _ => error.message ?? 'Something went wrong.',
      };
      return AppException(msg, code: error.code, conflicts: conflicts);
    }
    if (error is FirebaseAuthException) {
      return AppException(_authMessage(error.code), code: error.code);
    }
    if (error is FirebaseException) {
      final msg = switch (error.code) {
        'permission-denied' => 'You do not have permission to do that.',
        'unavailable' => 'You appear to be offline. Changes will sync when you reconnect.',
        'not-found' => 'That item no longer exists.',
        _ => error.message ?? 'Something went wrong.',
      };
      return AppException(msg, code: error.code);
    }
    return const AppException('Something went wrong. Please try again.');
  }

  static String _authMessage(String code) => switch (code) {
    'invalid-email' => 'That email address is not valid.',
    'user-disabled' => 'This account has been disabled.',
    'user-not-found' || 'wrong-password' || 'invalid-credential' => 'Incorrect email or password.',
    'email-already-in-use' => 'An account already exists for that email.',
    'weak-password' => 'Choose a stronger password (at least 8 characters).',
    'too-many-requests' => 'Too many attempts. Please wait a moment and try again.',
    'network-request-failed' => 'Network error. Check your connection.',
    'requires-recent-login' => 'Please sign in again to continue.',
    _ => 'Authentication failed. Please try again.',
  };
}
