/// Client-side scheduling helpers. The backend is the source of truth for
/// conflict prevention; these helpers power previews and non-blocking warnings.
library;

class TimeSpan {
  const TimeSpan(this.start, this.end);
  final DateTime start;
  final DateTime end;

  Duration get duration => end.difference(start);

  /// Half-open overlap; back-to-back spans do not overlap.
  bool overlaps(TimeSpan other) => start.isBefore(other.end) && other.start.isBefore(end);

  /// True when the span touches the given local calendar day.
  bool touchesDay(DateTime day) {
    final d0 = DateTime(day.year, day.month, day.day);
    final d1 = d0.add(const Duration(days: 1));
    return overlaps(TimeSpan(d0, d1));
  }
}

enum RepeatFreq { none, daily, weekly, monthly }

class RepeatRule {
  const RepeatRule({this.freq = RepeatFreq.none, this.interval = 1, this.byWeekday = const [], this.until, this.count});

  final RepeatFreq freq;
  final int interval;

  /// ISO weekdays (1 = Monday … 7 = Sunday).
  final List<int> byWeekday;
  final DateTime? until;
  final int? count;

  bool get repeats => freq != RepeatFreq.none;

  Map<String, dynamic> toJson() => {'freq': freq.name, 'interval': interval, 'byWeekday': byWeekday, 'until': until?.millisecondsSinceEpoch, 'count': count};

  static RepeatRule fromMap(Map<String, dynamic>? m) {
    if (m == null) return const RepeatRule();
    final until = m['until'];
    return RepeatRule(
      freq: RepeatFreq.values.firstWhere((f) => f.name == m['freq'], orElse: () => RepeatFreq.none),
      interval: (m['interval'] as num?)?.toInt() ?? 1,
      byWeekday: ((m['byWeekday'] as List?) ?? const []).map((e) => (e as num).toInt()).toList(),
      until: until is DateTime ? until : null,
      count: (m['count'] as num?)?.toInt(),
    );
  }

  String describe() {
    if (!repeats) return 'Does not repeat';
    const names = ['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final base = switch (freq) {
      RepeatFreq.daily => interval == 1 ? 'Daily' : 'Every $interval days',
      RepeatFreq.weekly =>
        byWeekday.isEmpty
            ? (interval == 1 ? 'Weekly' : 'Every $interval weeks')
            : '${interval == 1 ? 'Weekly' : 'Every $interval weeks'} on ${byWeekday.map((d) => names[d]).join(', ')}',
      RepeatFreq.monthly => interval == 1 ? 'Monthly' : 'Every $interval months',
      RepeatFreq.none => '',
    };
    final end = count != null
        ? ', $count times'
        : until != null
        ? ', until ${until!.month}/${until!.day}/${until!.year}'
        : '';
    return '$base$end';
  }
}

/// Local preview of a recurrence (wall-clock in device timezone, matching
/// the server's expansion for the user's own timezone).
List<TimeSpan> previewOccurrences(DateTime start, DateTime end, RepeatRule rule, {int limit = 12}) {
  final dur = end.difference(start);
  if (!rule.repeats) return [TimeSpan(start, end)];
  final out = <TimeSpan>[];
  var produced = 0;
  bool push(DateTime s) {
    if (rule.until != null && s.isAfter(rule.until!)) return false;
    if (rule.count != null && produced >= rule.count!) return false;
    produced++;
    out.add(TimeSpan(s, s.add(dur)));
    return out.length < limit;
  }

  final iv = rule.interval < 1 ? 1 : rule.interval;
  switch (rule.freq) {
    case RepeatFreq.daily:
      for (var k = 0; k < 2000; k++) {
        if (!push(DateTime(start.year, start.month, start.day + k * iv, start.hour, start.minute))) break;
      }
    case RepeatFreq.monthly:
      for (var k = 0; k < 2000; k++) {
        final m = start.month + k * iv;
        final lastDay = DateTime(start.year, m + 1, 0).day;
        final day = start.day > lastDay ? lastDay : start.day;
        if (!push(DateTime(start.year, m, day, start.hour, start.minute))) break;
      }
    case RepeatFreq.weekly:
      final days = (rule.byWeekday.isEmpty ? [start.weekday] : ([...rule.byWeekday]..sort()));
      final monday = DateTime(start.year, start.month, start.day - (start.weekday - 1));
      outer:
      for (var w = 0; w < 2000; w++) {
        for (final d in days) {
          final s = DateTime(monday.year, monday.month, monday.day + w * 7 * iv + (d - 1), start.hour, start.minute);
          if (s.isBefore(start)) continue;
          if (!push(s)) break outer;
        }
      }
    case RepeatFreq.none:
      break;
  }
  return out;
}

/// Pairs of agenda items that overlap in time (used for non-blocking warnings).
List<(T, T)> findOverlappingPairs<T>(List<T> items, TimeSpan Function(T) spanOf) {
  final sorted = [...items]..sort((a, b) => spanOf(a).start.compareTo(spanOf(b).start));
  final pairs = <(T, T)>[];
  for (var i = 0; i < sorted.length; i++) {
    for (var j = i + 1; j < sorted.length; j++) {
      if (!spanOf(sorted[j]).start.isBefore(spanOf(sorted[i]).end)) break;
      pairs.add((sorted[i], sorted[j]));
    }
  }
  return pairs;
}
