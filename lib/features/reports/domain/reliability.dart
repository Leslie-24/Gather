import '../../../core/utils/firestore_x.dart';

class WeeklyTrend {
  const WeeklyTrend({required this.weekStart, required this.completed, required this.missed, required this.cancelled});
  final DateTime weekStart;
  final int completed, missed, cancelled;
}

/// Mirrors functions/src/reports/reliability.ts ReliabilityResult.
class ReliabilityStats {
  const ReliabilityStats({
    required this.windowDays,
    required this.totalEvents,
    required this.completed,
    required this.cancelled,
    required this.missed,
    required this.awaitingReport,
    required this.outstandingTasks,
    required this.overdueTasks,
    required this.lastMinuteReplacements,
    required this.trend,
    this.completionRate,
    this.confirmationRate,
    this.attendanceRate,
    this.reliabilityScore,
  });

  final int windowDays;
  final int totalEvents, completed, cancelled, missed, awaitingReport;
  final int outstandingTasks, overdueTasks, lastMinuteReplacements;
  final double? completionRate, confirmationRate, attendanceRate, reliabilityScore;
  final List<WeeklyTrend> trend;

  bool get isEmpty => totalEvents == 0 && outstandingTasks == 0;

  static ReliabilityStats fromMap(Json m) => ReliabilityStats(
    windowDays: n(m['windowDays'], 30),
    totalEvents: n(m['totalEvents']),
    completed: n(m['completed']),
    cancelled: n(m['cancelled']),
    missed: n(m['missed']),
    awaitingReport: n(m['upcoming']),
    outstandingTasks: n(m['outstandingTasks']),
    overdueTasks: n(m['overdueTasks']),
    lastMinuteReplacements: n(m['lastMinuteReplacements']),
    completionRate: dn(m['completionRate']),
    confirmationRate: dn(m['confirmationRate']),
    attendanceRate: dn(m['attendanceRate']),
    reliabilityScore: dn(m['reliabilityScore']),
    trend: ((m['trend'] as List?) ?? const [])
        .whereType<Map>()
        .map(
          (t) => WeeklyTrend(
            weekStart: DateTime.fromMillisecondsSinceEpoch(n(t['weekStart'])),
            completed: n(t['completed']),
            missed: n(t['missed']),
            cancelled: n(t['cancelled']),
          ),
        )
        .toList(),
  );
}
