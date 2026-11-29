import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/utils/firestore_x.dart';

class TimeWindow {
  const TimeWindow(this.start, this.end);

  /// "HH:mm"
  final String start;
  final String end;

  int get startMinutes => _m(start);
  int get endMinutes => _m(end);

  static int _m(String hhmm) {
    final p = hhmm.split(':');
    return int.parse(p[0]) * 60 + (p.length > 1 ? int.parse(p[1]) : 0);
  }

  static String fmt(int minutes) => '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  Json toMap() => {'start': start, 'end': end};
}

/// Recurring weekly availability (`memberAvailability/{uid}`).
class WeeklyAvailability {
  const WeeklyAvailability({required this.timezone, required this.windows});

  final String timezone;

  /// ISO weekday 1..7 → windows.
  final Map<int, List<TimeWindow>> windows;

  bool get isEmpty => windows.values.every((w) => w.isEmpty);

  static WeeklyAvailability empty(String tz) => WeeklyAvailability(timezone: tz, windows: {for (var d = 1; d <= 7; d++) d: <TimeWindow>[]});

  static WeeklyAvailability fromDoc(DocumentSnapshot<Json> d, String fallbackTz) {
    if (!d.exists) return empty(fallbackTz);
    final m = d.data() ?? {};
    final w = mapOf(m['windows']);
    return WeeklyAvailability(
      timezone: s(m['timezone'], fallbackTz),
      windows: {
        for (var day = 1; day <= 7; day++) day: ((w['$day'] as List?) ?? const []).whereType<Map>().map((x) => TimeWindow(s(x['start']), s(x['end']))).toList(),
      },
    );
  }

  Json toMap() => {
    'timezone': timezone,
    'windows': {for (final e in windows.entries) '${e.key}': e.value.map((w) => w.toMap()).toList()},
  };
}

enum SlotAnswer { yes, maybe, no }

class SlotResult {
  const SlotResult({
    required this.index,
    required this.start,
    required this.end,
    required this.available,
    required this.maybe,
    required this.unavailable,
    required this.conflicts,
    required this.likely,
    required this.noResponse,
    required this.score,
    required this.members,
  });

  final int index;
  final DateTime start;
  final DateTime end;
  final int available, maybe, unavailable, conflicts, likely, noResponse;
  final double score;

  /// userId → yes|maybe|no|conflict|likely|unlikely|unknown
  final Map<String, String> members;

  static SlotResult fromMap(Json m) => SlotResult(
    index: n(m['index']),
    start: ts(m['start']),
    end: ts(m['end']),
    available: n(m['available']),
    maybe: n(m['maybe']),
    unavailable: n(m['unavailable']),
    conflicts: n(m['conflicts']),
    likely: n(m['likely']),
    noResponse: n(m['noResponse']),
    score: dn(m['score']) ?? 0,
    members: mapOf(m['members']).map((k, v) => MapEntry(k, s(v))),
  );
}

class TimeSuggestion {
  const TimeSuggestion({required this.start, required this.end, required this.available, required this.total, required this.userIds});
  final DateTime start;
  final DateTime end;
  final int available;
  final int total;
  final List<String> userIds;

  static TimeSuggestion fromMap(Json m) =>
      TimeSuggestion(start: ts(m['start']), end: ts(m['end']), available: n(m['available']), total: n(m['total']), userIds: strList(m['availableUserIds']));
}

class AvailabilityResults {
  const AvailabilityResults({
    required this.totalMembers,
    required this.responded,
    required this.slots,
    required this.suggestions,
    required this.memberNames,
    this.bestSlotIndex,
  });
  final int totalMembers;
  final int responded;
  final List<SlotResult> slots;
  final List<TimeSuggestion> suggestions;
  final Map<String, String> memberNames;
  final int? bestSlotIndex;

  static AvailabilityResults? fromMap(Object? v) {
    if (v is! Map) return null;
    final m = Map<String, dynamic>.from(v);
    return AvailabilityResults(
      totalMembers: n(m['totalMembers']),
      responded: n(m['responded']),
      slots: ((m['slots'] as List?) ?? const []).whereType<Map>().map((e) => SlotResult.fromMap(Map<String, dynamic>.from(e))).toList(),
      suggestions: ((m['suggestions'] as List?) ?? const []).whereType<Map>().map((e) => TimeSuggestion.fromMap(Map<String, dynamic>.from(e))).toList(),
      memberNames: mapOf(m['memberNames']).map((k, v) => MapEntry(k, s(v))),
      bestSlotIndex: m['bestSlotIndex'] is num ? (m['bestSlotIndex'] as num).toInt() : null,
    );
  }
}

class AvailabilityProposal {
  const AvailabilityProposal({
    required this.id,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.description,
    required this.durationMinutes,
    required this.timezone,
    required this.rangeStart,
    required this.rangeEnd,
    required this.slots,
    required this.status,
    required this.createdBy,
    required this.createdByName,
    required this.responseCount,
    this.deadline,
    this.results,
    this.finalStart,
    this.occurrenceId,
    this.createdAt,
  });

  final String id;
  final String groupId;
  final String groupName;
  final String title;
  final String description;
  final int durationMinutes;
  final String timezone;
  final DateTime rangeStart;
  final DateTime rangeEnd;
  final List<({DateTime start, DateTime end})> slots;
  final String status;
  final String createdBy;
  final String createdByName;
  final int responseCount;
  final DateTime? deadline;
  final AvailabilityResults? results;
  final DateTime? finalStart;
  final String? occurrenceId;
  final DateTime? createdAt;

  bool get isOpen => status == 'open';

  static AvailabilityProposal fromDoc(DocumentSnapshot<Json> d) {
    final m = d.data() ?? {};
    return AvailabilityProposal(
      id: d.id,
      groupId: s(m['groupId']),
      groupName: s(m['groupName']),
      title: s(m['title']),
      description: s(m['description']),
      durationMinutes: n(m['durationMinutes'], 60),
      timezone: s(m['timezone'], 'UTC'),
      rangeStart: ts(m['rangeStart']),
      rangeEnd: ts(m['rangeEnd']),
      slots: ((m['slots'] as List?) ?? const []).whereType<Map>().map((x) => (start: ts(x['start']), end: ts(x['end']))).toList(),
      status: s(m['status'], 'open'),
      createdBy: s(m['createdBy']),
      createdByName: s(m['createdByName'], 'Member'),
      responseCount: n(m['responseCount']),
      deadline: tsOrNull(m['deadline']),
      results: AvailabilityResults.fromMap(m['results']),
      finalStart: tsOrNull(mapOf(m['finalSlot'])['start']),
      occurrenceId: sn(m['occurrenceId']),
      createdAt: tsOrNull(m['createdAt']),
    );
  }
}
