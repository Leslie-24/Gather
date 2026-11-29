import 'package:intl/intl.dart';

abstract final class Fmt {
  static final _time = DateFormat.jm();
  static final _day = DateFormat('EEE, MMM d');
  static final _dayLong = DateFormat('EEEE, MMMM d');
  static final _month = DateFormat('MMMM yyyy');
  static final _monthShort = DateFormat('MMM');
  static final _weekday = DateFormat('EEEE');
  static final _hm24 = DateFormat('HH:mm');

  static String time(DateTime d) => _time.format(d.toLocal());
  static String time24(DateTime d) => _hm24.format(d.toLocal());
  static String day(DateTime d) => _day.format(d.toLocal());
  static String dayLong(DateTime d) => _dayLong.format(d.toLocal());
  static String month(DateTime d) => _month.format(d.toLocal());
  static String monthShort(DateTime d) => _monthShort.format(d.toLocal()).toUpperCase();
  static String weekday(DateTime d) => _weekday.format(d.toLocal());

  static String timeRange(DateTime s, DateTime e) {
    final sameDay = isSameDay(s, e);
    return sameDay ? '${time24(s)} – ${time24(e)}' : '${day(s)} ${time24(s)} – ${day(e)} ${time24(e)}';
  }

  static String dateTime(DateTime d) => '${day(d)} · ${time(d)}';

  /// "Today", "Tomorrow", "Yesterday" or the date.
  static String relativeDay(DateTime d, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final diff = dateOnly(d.toLocal()).difference(dateOnly(n)).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff == -1) return 'Yesterday';
    return day(d);
  }

  static String ago(DateTime d, {DateTime? now}) {
    final diff = (now ?? DateTime.now()).difference(d);
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return day(d);
  }

  static String until(DateTime d, {DateTime? now}) {
    final diff = d.difference(now ?? DateTime.now());
    if (diff.isNegative) return 'overdue';
    if (diff.inMinutes < 60) return 'in ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'in ${diff.inHours}h';
    return 'in ${diff.inDays}d';
  }

  static String duration(Duration d) {
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    final h = d.inMinutes / 60;
    return h == h.roundToDouble() ? '${h.toInt()}h' : '${h.toStringAsFixed(1)}h';
  }

  static String percent(num? v) => v == null ? '—' : '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)}%';

  static String greeting(DateTime now) {
    final h = now.hour;
    if (h < 12) return 'Good morning';
    if (h < 18) return 'Good afternoon';
    return 'Good evening';
  }
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

bool isSameDay(DateTime a, DateTime b) {
  final x = a.toLocal(), y = b.toLocal();
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

DateTime startOfWeek(DateTime d) {
  final day = dateOnly(d);
  return day.subtract(Duration(days: day.weekday % 7)); // weeks start on Sunday (per design)
}

String initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
  return (parts.first[0] + parts.last[0]).toUpperCase();
}
