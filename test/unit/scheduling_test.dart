import 'package:flutter_test/flutter_test.dart';
import 'package:gather/core/utils/scheduling.dart';

void main() {
  group('TimeSpan.overlaps', () {
    test('detects the family/choir example', () {
      final family = TimeSpan(DateTime(2026, 12, 6, 10), DateTime(2026, 12, 6, 12));
      final choir = TimeSpan(DateTime(2026, 12, 6, 11), DateTime(2026, 12, 6, 13));
      expect(family.overlaps(choir), isTrue);
      expect(choir.overlaps(family), isTrue);
    });

    test('back-to-back spans do not overlap', () {
      final a = TimeSpan(DateTime(2026, 12, 6, 10), DateTime(2026, 12, 6, 12));
      final b = TimeSpan(DateTime(2026, 12, 6, 12), DateTime(2026, 12, 6, 13));
      expect(a.overlaps(b), isFalse);
    });

    test('events crossing midnight touch both days', () {
      final vigil = TimeSpan(DateTime(2026, 12, 31, 22), DateTime(2027, 1, 1, 2));
      expect(vigil.touchesDay(DateTime(2026, 12, 31)), isTrue);
      expect(vigil.touchesDay(DateTime(2027, 1, 1)), isTrue);
      expect(vigil.touchesDay(DateTime(2027, 1, 2)), isFalse);
      expect(vigil.overlaps(TimeSpan(DateTime(2027, 1, 1, 1), DateTime(2027, 1, 1, 3))), isTrue);
    });
  });

  group('previewOccurrences', () {
    final start = DateTime(2026, 12, 1, 18); // Tuesday
    final end = DateTime(2026, 12, 1, 19);

    test('non-recurring returns one', () {
      expect(previewOccurrences(start, end, const RepeatRule()), hasLength(1));
    });

    test('weekly on Tue/Thu with count', () {
      final r = previewOccurrences(start, end, const RepeatRule(freq: RepeatFreq.weekly, byWeekday: [2, 4], count: 4));
      expect(r.map((s) => s.start.day), [1, 3, 8, 10]);
      expect(r.every((s) => s.duration == const Duration(hours: 1)), isTrue);
    });

    test('daily every 2 days until', () {
      final r = previewOccurrences(start, end, RepeatRule(freq: RepeatFreq.daily, interval: 2, until: DateTime(2026, 12, 8, 23)));
      expect(r.map((s) => s.start.day), [1, 3, 5, 7]);
    });

    test('monthly clamps day 31', () {
      final r = previewOccurrences(DateTime(2027, 1, 31, 9), DateTime(2027, 1, 31, 10), const RepeatRule(freq: RepeatFreq.monthly, count: 3));
      expect(r.map((s) => '${s.start.month}/${s.start.day}'), ['1/31', '2/28', '3/31']);
    });

    test('RepeatRule round-trips through JSON', () {
      final rule = RepeatRule(freq: RepeatFreq.weekly, interval: 2, byWeekday: const [1, 3], count: 5);
      final back = RepeatRule.fromMap(rule.toJson()..['until'] = null);
      expect(back.freq, RepeatFreq.weekly);
      expect(back.interval, 2);
      expect(back.byWeekday, [1, 3]);
      expect(back.count, 5);
      expect(rule.describe(), contains('Mon, Wed'));
    });
  });

  test('findOverlappingPairs finds all overlapping pairs', () {
    final spans = [
      TimeSpan(DateTime(2026, 1, 1, 9), DateTime(2026, 1, 1, 11)),
      TimeSpan(DateTime(2026, 1, 1, 10), DateTime(2026, 1, 1, 12)),
      TimeSpan(DateTime(2026, 1, 1, 13), DateTime(2026, 1, 1, 14)),
      TimeSpan(DateTime(2026, 1, 1, 10, 30), DateTime(2026, 1, 1, 10, 45)),
    ];
    final pairs = findOverlappingPairs(spans, (s) => s);
    expect(pairs, hasLength(3));
  });
}
