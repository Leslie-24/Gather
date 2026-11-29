import { DateTime } from "luxon";
import { Interval, overlaps, safeZone } from "../scheduling/time";

export type Answer = "yes" | "maybe" | "no";

export interface WeeklyAvailability {
  timezone: string;
  /** ISO weekday "1".."7" -> list of "HH:mm" windows */
  windows: Record<string, Array<{ start: string; end: string }>>;
}

export interface MemberInput {
  userId: string;
  name: string;
  answers?: Record<string, Answer>;
  weekly?: WeeklyAvailability | null;
  busy: Interval[];
}

export type MemberSlotState = "yes" | "maybe" | "no" | "conflict" | "likely" | "unlikely" | "unknown";

export interface SlotResult {
  index: number;
  start: number;
  end: number;
  available: number;
  maybe: number;
  unavailable: number;
  conflicts: number;
  likely: number;
  noResponse: number;
  score: number;
  members: Record<string, MemberSlotState>;
}

export interface Suggestion {
  start: number;
  end: number;
  available: number;
  total: number;
  availableUserIds: string[];
}

function minutes(hhmm: string): number {
  const [h, m] = hhmm.split(":").map(Number);
  return h * 60 + (m || 0);
}

/** true = inside a declared window, false = outside all windows, null = member declared nothing. */
export function withinWeekly(weekly: WeeklyAvailability | null | undefined, iv: Interval): boolean | null {
  if (!weekly || !weekly.windows || Object.values(weekly.windows).every((w) => !w || w.length === 0)) return null;
  const zone = safeZone(weekly.timezone);
  const s = DateTime.fromJSDate(iv.start, { zone });
  const e = DateTime.fromJSDate(iv.end, { zone });
  if (!s.hasSame(e, "day") && !(e.hour === 0 && e.minute === 0 && e.diff(s, "hours").hours <= 24)) return false;
  const day = weekly.windows[String(s.weekday)] ?? [];
  const sm = s.hour * 60 + s.minute;
  const em = s.hasSame(e, "day") ? e.hour * 60 + e.minute : 24 * 60;
  return day.some((w) => minutes(w.start) <= sm && em <= minutes(w.end));
}

export function memberState(m: MemberInput, iv: Interval, slotIndex: number | null): MemberSlotState {
  if (m.busy.some((b) => overlaps(b, iv))) return "conflict";
  const a = slotIndex === null ? undefined : m.answers?.[String(slotIndex)];
  if (a) return a;
  const w = withinWeekly(m.weekly, iv);
  if (w === true) return "likely";
  if (w === false) return "unlikely";
  return "unknown";
}

export function evaluateSlots(slots: Interval[], members: MemberInput[]): SlotResult[] {
  return slots.map((slot, index) => {
    const r: SlotResult = {
      index,
      start: slot.start.getTime(),
      end: slot.end.getTime(),
      available: 0,
      maybe: 0,
      unavailable: 0,
      conflicts: 0,
      likely: 0,
      noResponse: 0,
      score: 0,
      members: {},
    };
    for (const m of members) {
      const st = memberState(m, slot, index);
      r.members[m.userId] = st;
      switch (st) {
        case "yes":
          r.available++;
          break;
        case "maybe":
          r.maybe++;
          break;
        case "no":
          r.unavailable++;
          break;
        case "conflict":
          r.conflicts++;
          r.unavailable++;
          break;
        case "likely":
          r.likely++;
          r.noResponse++;
          break;
        default:
          r.noResponse++;
      }
    }
    r.score = Math.round((r.available + 0.5 * r.maybe + 0.3 * r.likely) * 100) / 100;
    return r;
  });
}

export function rankSlots(results: SlotResult[]): SlotResult[] {
  return [...results].sort((a, b) => b.score - a.score || a.conflicts - b.conflicts || a.start - b.start);
}

/**
 * Sweep the date range in `stepMinutes` increments and find the windows of the
 * requested duration where most members are free (no existing commitment and
 * not outside their declared weekly availability). Returns non-overlapping best windows.
 */
export function suggestTimes(
  rangeStart: Date,
  rangeEnd: Date,
  durationMinutes: number,
  timezone: string,
  members: MemberInput[],
  opts: { stepMinutes?: number; dayStartHour?: number; dayEndHour?: number; max?: number } = {},
): Suggestion[] {
  const { stepMinutes = 30, dayStartHour = 8, dayEndHour = 21, max = 5 } = opts;
  const zone = safeZone(timezone);
  const dur = durationMinutes * 60000;
  const candidates: Suggestion[] = [];
  let t = DateTime.fromJSDate(rangeStart, { zone });
  // align to step
  const rem = t.minute % stepMinutes;
  if (rem !== 0 || t.second !== 0) t = t.plus({ minutes: stepMinutes - rem }).set({ second: 0, millisecond: 0 });
  const endMs = rangeEnd.getTime();
  let guard = 0;
  while (t.toMillis() + dur <= endMs && guard++ < 5000) {
    const endLocal = t.plus({ milliseconds: dur });
    const startMin = t.hour * 60 + t.minute;
    const endMin = endLocal.hasSame(t, "day") ? endLocal.hour * 60 + endLocal.minute : 24 * 60 + endLocal.hour * 60 + endLocal.minute;
    if (startMin >= dayStartHour * 60 && endMin <= dayEndHour * 60) {
      const iv = { start: t.toJSDate(), end: endLocal.toJSDate() };
      const free = members.filter((m) => !m.busy.some((b) => overlaps(b, iv)) && withinWeekly(m.weekly, iv) !== false);
      if (free.length > 0) {
        candidates.push({ start: iv.start.getTime(), end: iv.end.getTime(), available: free.length, total: members.length, availableUserIds: free.map((m) => m.userId) });
      }
    }
    t = t.plus({ minutes: stepMinutes });
  }
  candidates.sort((a, b) => b.available - a.available || a.start - b.start);
  const picked: Suggestion[] = [];
  for (const c of candidates) {
    if (picked.some((p) => c.start < p.end && p.start < c.end)) continue;
    picked.push(c);
    if (picked.length >= max) break;
  }
  return picked;
}
