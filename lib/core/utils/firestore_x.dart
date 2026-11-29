import 'package:cloud_firestore/cloud_firestore.dart';

typedef Json = Map<String, dynamic>;

DateTime? tsOrNull(Object? v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v;
  if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
  return null;
}

DateTime ts(Object? v, [DateTime? fallback]) => tsOrNull(v) ?? fallback ?? DateTime.fromMillisecondsSinceEpoch(0);

String s(Object? v, [String fallback = '']) => v is String ? v : fallback;
String? sn(Object? v) => v is String && v.isNotEmpty ? v : null;
int n(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
double? dn(Object? v) => v is num ? v.toDouble() : null;
bool b(Object? v, [bool fallback = false]) => v is bool ? v : fallback;
List<String> strList(Object? v) => v is List ? v.whereType<String>().toList() : const [];
Json mapOf(Object? v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// Firestore `whereIn` accepts at most 30 values.
Iterable<List<T>> chunks<T>(List<T> list, [int size = 30]) sync* {
  for (var i = 0; i < list.length; i += size) {
    yield list.sublist(i, i + size > list.length ? list.length : i + size);
  }
}
