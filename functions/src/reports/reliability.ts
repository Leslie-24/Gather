/** Pure aggregation for the Group Reliability Dashboard. */

export interface OccurrenceStat {
  startAt: number;
  status: "upcoming" | "completed" | "cancelled" | "missed";
  hadPrimary: boolean;
  confirmedOnTime: boolean | null;
  confirmedAt: number | null;
  goingCount: number;
  attendedCount: number;
  lastMinuteReplacements: number;
}

export interface ReliabilityResult {
  windowDays: number;
  totalEvents: number;
  completed: number;
  cancelled: number;
  missed: number;
  upcoming: number;
  completionRate: number | null;
  confirmationRate: number | null;
  attendanceRate: number | null;
  outstandingTasks: number;
  overdueTasks: number;
  lastMinuteReplacements: number;
  reliabilityScore: number | null;
  trend: Array<{ weekStart: number; completed: number; missed: number; cancelled: number }>;
}

const WEEK = 7 * 86400000;

export function computeReliability(
  occurrences: OccurrenceStat[],
  tasks: { outstanding: number; overdue: number },
  windowDays: number,
  now: number,
  trendWeeks = 8,
): ReliabilityResult {
  const past = occurrences.filter((o) => o.startAt <= now);
  const completed = past.filter((o) => o.status === "completed").length;
  const cancelled = past.filter((o) => o.status === "cancelled").length;
  const missed = past.filter((o) => o.status === "missed").length;
  const upcoming = past.filter((o) => o.status === "upcoming").length; // started, report pending
  const held = completed + missed;
  const withLead = past.filter((o) => o.status !== "cancelled" && o.hadPrimary);
  const confirmed = withLead.filter((o) => o.confirmedAt !== null).length;
  const completedOnes = past.filter((o) => o.status === "completed");
  const going = completedOnes.reduce((s, o) => s + o.goingCount, 0);
  // Walk-ins can push attendance above RSVPs; the rate is capped at 100%.
  const attended = completedOnes.reduce((s, o) => s + o.attendedCount, 0);
  const ratio = (a: number, b: number) => (b === 0 ? null : Math.round((a / b) * 1000) / 10);

  const completionRate = ratio(completed, held);
  const confirmationRate = ratio(confirmed, withLead.length);
  const attendanceRate = going === 0 ? null : Math.min(100, ratio(attended, going)!);

  const parts: Array<[number | null, number]> = [
    [completionRate, 0.4],
    [confirmationRate, 0.35],
    [attendanceRate, 0.25],
  ];
  const usable = parts.filter(([v]) => v !== null) as Array<[number, number]>;
  const weight = usable.reduce((s, [, w]) => s + w, 0);
  const reliabilityScore = weight === 0 ? null : Math.round((usable.reduce((s, [v, w]) => s + v * w, 0) / weight) * 10) / 10;

  const trend: ReliabilityResult["trend"] = [];
  const firstWeek = now - trendWeeks * WEEK;
  for (let i = 0; i < trendWeeks; i++) {
    const ws = firstWeek + i * WEEK;
    const inWeek = past.filter((o) => o.startAt >= ws && o.startAt < ws + WEEK);
    trend.push({
      weekStart: ws,
      completed: inWeek.filter((o) => o.status === "completed").length,
      missed: inWeek.filter((o) => o.status === "missed").length,
      cancelled: inWeek.filter((o) => o.status === "cancelled").length,
    });
  }

  return {
    windowDays,
    totalEvents: past.length,
    completed,
    cancelled,
    missed,
    upcoming,
    completionRate,
    confirmationRate,
    attendanceRate,
    outstandingTasks: tasks.outstanding,
    overdueTasks: tasks.overdue,
    lastMinuteReplacements: past.reduce((s, o) => s + o.lastMinuteReplacements, 0),
    reliabilityScore,
    trend,
  };
}
