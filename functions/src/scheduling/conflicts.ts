import { HttpsError } from "firebase-functions/v2/https";
import { Transaction } from "firebase-admin/firestore";
import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { Interval, overlaps } from "./time";

export interface ConflictInfo {
  userId: string;
  occurrenceId: string;
  title: string;
  groupName: string;
  groupId: string;
  role: string;
  startAt: number;
  endAt: number;
  /** Start of the candidate interval that clashed. */
  candidateStart: number;
}

export interface CandidateInterval extends Interval {
  occurrenceId: string;
}

/**
 * READ phase of the concurrency-safe conflict check. Must run inside a transaction
 * before any writes. It reads the user's scheduling lock document and their active
 * responsibilities; the caller MUST then call `touchSchedulingLock` in the write phase.
 *
 * Because every assignment transaction for a user reads *and* writes the same lock
 * document, two simultaneous assignments for the same person cannot both commit:
 * Firestore aborts/retries one of them, and the retry sees the other's new
 * responsibility, so the overlap is detected.
 */
export async function readConflicts(
  tx: Transaction,
  userId: string,
  candidates: CandidateInterval[],
  ignoreOccurrenceIds: Set<string> = new Set(),
): Promise<ConflictInfo[]> {
  if (candidates.length === 0) return [];
  await tx.get(db().collection(COL.locks).doc(userId));
  const minStart = new Date(Math.min(...candidates.map((c) => c.start.getTime())));
  const maxEnd = Math.max(...candidates.map((c) => c.end.getTime()));
  const snap = await tx.get(
    db()
      .collection(COL.responsibilities)
      .where("userId", "==", userId)
      .where("active", "==", true)
      .where("endAt", ">", Timestamp.fromDate(minStart)),
  );
  const conflicts: ConflictInfo[] = [];
  for (const doc of snap.docs) {
    const r = doc.data();
    if (ignoreOccurrenceIds.has(r.occurrenceId)) continue;
    const existing: Interval = { start: r.startAt.toDate(), end: r.endAt.toDate() };
    if (existing.start.getTime() >= maxEnd) continue;
    for (const c of candidates) {
      if (c.occurrenceId === r.occurrenceId) continue;
      if (overlaps(c, existing)) {
        conflicts.push({
          userId,
          occurrenceId: r.occurrenceId,
          title: r.title,
          groupName: r.groupName,
          groupId: r.groupId,
          role: r.role,
          startAt: existing.start.getTime(),
          endAt: existing.end.getTime(),
          candidateStart: c.start.getTime(),
        });
        break;
      }
    }
  }
  return conflicts;
}

/** WRITE phase: bump the per-user lock so concurrent transactions serialize. */
export function touchSchedulingLock(tx: Transaction, userId: string): void {
  tx.set(
    db().collection(COL.locks).doc(userId),
    { version: FieldValue.increment(1), updatedAt: FieldValue.serverTimestamp() },
    { merge: true },
  );
}

/** Also prevent the same person from holding two overlapping roles inside one request. */
export function selfOverlaps(candidates: CandidateInterval[]): boolean {
  const sorted = [...candidates].sort((a, b) => a.start.getTime() - b.start.getTime());
  for (let i = 1; i < sorted.length; i++) {
    if (sorted[i].start.getTime() < sorted[i - 1].end.getTime()) return true;
  }
  return false;
}

export function formatConflictMessage(conflicts: ConflictInfo[], name: string, tz = "UTC"): string {
  const c = conflicts[0];
  const fmt = (ms: number) =>
    new Date(ms).toLocaleString("en-US", {
      timeZone: tz,
      weekday: "short",
      month: "short",
      day: "numeric",
      hour: "numeric",
      minute: "2-digit",
    });
  const more = conflicts.length > 1 ? ` (+${conflicts.length - 1} more)` : "";
  return `${name} is already responsible for "${c.title}" in ${c.groupName} (${fmt(c.startAt)} – ${fmt(c.endAt)})${more}.`;
}

export function throwConflict(conflicts: ConflictInfo[], name: string, tz?: string): never {
  throw new HttpsError("failed-precondition", formatConflictMessage(conflicts, name, tz), {
    code: "schedule-conflict",
    conflicts: conflicts.slice(0, 10),
  });
}
