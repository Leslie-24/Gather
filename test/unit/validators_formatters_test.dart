import 'package:flutter_test/flutter_test.dart';
import 'package:gather/core/utils/formatters.dart';
import 'package:gather/core/utils/validators.dart';

void main() {
  group('Validators', () {
    test('email', () {
      expect(Validators.email(''), isNotNull);
      expect(Validators.email('nope'), isNotNull);
      expect(Validators.email('a@b.co'), isNull);
    });
    test('password strength', () {
      expect(Validators.password('short1'), isNotNull);
      expect(Validators.password('allletters'), isNotNull);
      expect(Validators.password('12345678'), isNotNull);
      expect(Validators.password('calmgarden42'), isNull);
    });
    test('required with bounds', () {
      final v = Validators.required('Name', min: 2, max: 5);
      expect(v(' '), 'Name is required');
      expect(v('a'), 'Name is too short');
      expect(v('abcdef'), contains('too long'));
      expect(v('abc'), isNull);
    });
    test('invite code', () {
      expect(Validators.inviteCode(''), isNotNull);
      expect(Validators.inviteCode('ABC'), isNotNull);
      expect(Validators.inviteCode('ABCD-2345'), isNull);
    });
    test('confirm', () {
      expect(Validators.confirm(() => 'x')('y'), isNotNull);
      expect(Validators.confirm(() => 'x')('x'), isNull);
    });
  });

  group('Formatters', () {
    final now = DateTime(2026, 12, 1, 12);
    test('relative day', () {
      expect(Fmt.relativeDay(DateTime(2026, 12, 1, 20), now: now), 'Today');
      expect(Fmt.relativeDay(DateTime(2026, 12, 2, 8), now: now), 'Tomorrow');
      expect(Fmt.relativeDay(DateTime(2026, 11, 30, 8), now: now), 'Yesterday');
    });
    test('ago / until', () {
      expect(Fmt.ago(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
      expect(Fmt.until(now.add(const Duration(hours: 3)), now: now), 'in 3h');
      expect(Fmt.until(now.subtract(const Duration(hours: 1)), now: now), 'overdue');
    });
    test('duration, percent, greeting, initials', () {
      expect(Fmt.duration(const Duration(minutes: 90)), '1.5h');
      expect(Fmt.duration(const Duration(minutes: 45)), '45 min');
      expect(Fmt.percent(null), '—');
      expect(Fmt.percent(95.4), '95.4%');
      expect(Fmt.greeting(DateTime(2026, 1, 1, 8)), 'Good morning');
      expect(initials('Elena Rostova'), 'ER');
      expect(initials('marcus'), 'M');
    });
    test('time range across midnight shows both days', () {
      final r = Fmt.timeRange(DateTime(2026, 12, 31, 22), DateTime(2027, 1, 1, 2));
      expect(r, contains('Dec 31'));
      expect(r, contains('Jan 1'));
    });
  });
}
