import { HttpsError } from "firebase-functions/v2/https";
import { Transaction } from "firebase-admin/firestore";
import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { date, optId, str } from "../core/guards";
import { Freq, OccurrenceSlot, Recurrence, safeZone } from "../scheduling/time";

export const HORIZON_DAYS = 180;
export const CREATE_LIMIT = 100;
export const UPDATE_LIMIT = 75;
export const MAX_DURATION_MS = 7 * 86400000;

export type ResponsibilityStatus = "awaiting_confirmation" | "confirmed" | "at_risk" | "replacement_needed" | "reassigned";

export interface EventInput {
  groupId: string;
  title: string;
  description: string;
  location: string;
  start: Date;
  end: Date;
  timezone: string;
  recurrence: Recurrence;
  primaryId: string | null;
  backupId: string | null;
  reminderMinutes: number[];
}

export interface People {
  primaryId: string | null;
  primaryName: string | null;
  backupId: string | null;
  backupName: string | null;
}

export function parseRecurrence(v: unknown): Recurrence {
  if (!v || typeof v !== "object") return { freq: "none" };
  const r = v as Record<string, unknown>;
  const freq = (["none", "daily", "weekly", "monthly"] as Freq[]).includes(r.freq as Freq) ? (r.freq as Freq) : "none";
  if (freq === "none") return { freq };
  const interval = Math.min(12, Math.max(1, Math.floor(Number(r.interval ?? 1)) || 1));
  const byWeekday = Array.isArray(r.byWeekday) ? (r.byWeekday as unknown[]).map(Number).filter((n) => n >= 1 && n <= 7).slice(0, 7) : [];
  const until = date(r.until, "Repeat until", true);
  const count = r.count ? Math.min(365, Math.max(1, Math.floor(Number(r.count)))) : null;
  return { freq, interval, byWeekday, until, count };
}

export function parseEventInput(data: Record<string, unknown>, partial = false): Partial<EventInput> {
  const out: Partial<EventInput> = {};
  if (!partial || data.groupId !== undefined) out.groupId = optId(data.groupId, "groupId") ?? undefined;
  if (!partial || data.title !== undefined) out.title = str(data.title, "Title", { min: 2, max: 120 });
  if (!partial || data.description !== undefined) out.description = str(data.description, "Description", { optional: true, max: 2000 });
  if (!partial || data.location !== undefined) out.location = str(data.location, "Location", { optional: true, max: 200 });
  if (!partial || data.startAt !== undefined) out.start = date(data.startAt, "Start time")!;
  if (!partial || data.endAt !== undefined) out.end = date(data.endAt, "End time")!;
  if (!partial || data.timezone !== undefined) out.timezone = safeZone(typeof data.timezone === "string" ? data.timezone : "UTC");
  if (!partial || data.recurrence !== undefined) out.recurrence = parseRecurrence(data.recurrence);
  if (!partial || data.primaryId !== undefined) out.primaryId = optId(data.primaryId, "primaryId");
  if (!partial || data.backupId !== undefined) out.backupId = optId(data.backupId, "backupId");
  if (!partial || data.reminderMinutes !== undefined) {
    const arr = Array.isArray(data.reminderMinutes) ? (data.reminderMinutes as unknown[]) : [60];
    out.reminderMinutes = Array.from(new Set(arr.map(Number).filter((n) => n >= 0 && n <= 10080))).slice(0, 4);
  }
  return out;
}

export function validateTimes(start: Date, end: Date, recurrence: Recurrence) {
  if (end.getTime() <= start.getTime()) throw new HttpsError("invalid-argument", "The event must end after it starts.");
  if (end.getTime() - start.getTime() > MAX_DURATION_MS) throw new HttpsError("invalid-argument", "Events can last at most 7 days.");
  if (start.getTime() > Date.now() + 2 * 365 * 86400000) throw new HttpsError("invalid-argument", "Events can be scheduled up to 2 years ahead.");
  if (recurrence.until && recurrence.until.getTime() < start.getTime()) throw new HttpsError("invalid-argument", "'Repeat until' must be after the first occurrence.");
}

export function initialStatus(primaryId: string | null, actorId: string): ResponsibilityStatus {
  if (!primaryId) return "replacement_needed";
  return primaryId === actorId ? "confirmed" : "awaiting_confirmation";
}

export function confirmationDeadline(start: Date, leadHours: number, now = Date.now()): Date {
  const ideal = start.getTime() - leadHours * 3600000;
  // If the ideal deadline already passed, give the person a short window, never after the start.
  const latest = start.getTime() - 30 * 60000;
  const t = ideal > now ? ideal : Math.min(now + 2 * 3600000, latest);
  return new Date(Math.min(Math.max(t, now), start.getTime()));
}

export function freshRescue() {
  return { requestSent: false, reminderSent: false, escalated: false, replacementNeededNotified: false };
}

export interface OccurrenceBase {
  eventId: string;
  groupId: string;
  groupName: string;
  title: string;
  description: string;
  location: string;
  timezone: string;
  isRecurring: boolean;
  reminderMinutes: number[];
  createdBy: string;
}

export function occurrenceDoc(
  base: OccurrenceBase,
  slot: OccurrenceSlot,
  people: People,
  status: ResponsibilityStatus,
  leadHours: number,
  actorId: string,
): Record<string, unknown> {
  return {
    ...base,
    startAt: Timestamp.fromDate(slot.start),
    endAt: Timestamp.fromDate(slot.end),
    originalStartAt: Timestamp.fromDate(slot.originalStart),
    isException: false,
    status: "upcoming",
    ...people,
    responsibilityStatus: status,
    confirmationDeadline: Timestamp.fromDate(confirmationDeadline(slot.start, leadHours)),
    confirmedAt: status === "confirmed" && people.primaryId === actorId ? FieldValue.serverTimestamp() : null,
    confirmedOnTime: status === "confirmed" && people.primaryId === actorId ? true : null,
    rescue: freshRescue(),
    remindersSent: [],
    taskCount: 0,
    completedTaskCount: 0,
    goingCount: 0,
    maybeCount: 0,
    declinedCount: 0,
    attendedCount: 0,
    lastMinuteReplacements: 0,
    reportSubmitted: false,
    updatedAt: FieldValue.serverTimestamp(),
    createdAt: FieldValue.serverTimestamp(),
  };
}

export function responsibilityDoc(
  occurrenceId: string,
  role: "primary" | "backup",
  userId: string,
  base: { eventId: string; groupId: string; groupName: string; title: string; location: string },
  start: Date,
  end: Date,
  status: string,
): Record<string, unknown> {
  return {
    userId,
    occurrenceId,
    eventId: base.eventId,
    groupId: base.groupId,
    groupName: base.groupName,
    title: base.title,
    location: base.location,
    role,
    startAt: Timestamp.fromDate(start),
    endAt: Timestamp.fromDate(end),
    status,
    active: true,
    updatedAt: FieldValue.serverTimestamp(),
  };
}

export function respRef(occurrenceId: string, role: "primary" | "backup") {
  return db().collection(COL.responsibilities).doc(`${occurrenceId}_${role}`);
}

/** Writes (or deactivates) both responsibility index documents for an occurrence. */
export function writeResponsibilities(
  tx: Transaction,
  occurrenceId: string,
  people: People,
  base: { eventId: string; groupId: string; groupName: string; title: string; location: string },
  start: Date,
  end: Date,
  status: string,
) {
  if (people.primaryId) tx.set(respRef(occurrenceId, "primary"), responsibilityDoc(occurrenceId, "primary", people.primaryId, base, start, end, status));
  else tx.delete(respRef(occurrenceId, "primary"));
  if (people.backupId) tx.set(respRef(occurrenceId, "backup"), responsibilityDoc(occurrenceId, "backup", people.backupId, base, start, end, "standby"));
  else tx.delete(respRef(occurrenceId, "backup"));
}

export async function resolvePeople(tx: Transaction, groupId: string, primaryId: string | null, backupId: string | null): Promise<People> {
  if (primaryId && backupId && primaryId === backupId) throw new HttpsError("invalid-argument", "The backup must be a different member than the primary.");
  const refs = [primaryId, backupId].map((u) => (u ? db().collection(COL.memberships).doc(`${groupId}_${u}`) : null));
  const snaps = await Promise.all(refs.map((r) => (r ? tx.get(r) : Promise.resolve(null))));
  if (primaryId && !snaps[0]?.exists) throw new HttpsError("failed-precondition", "The responsible person must be a member of the group.");
  if (backupId && !snaps[1]?.exists) throw new HttpsError("failed-precondition", "The backup must be a member of the group.");
  return {
    primaryId,
    primaryName: primaryId ? (snaps[0]!.get("displayName") as string) : null,
    backupId,
    backupName: backupId ? (snaps[1]!.get("displayName") as string) : null,
  };
}
