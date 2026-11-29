/**
 * Pure decision logic for the Automatic Responsibility Rescue monitor.
 * Kept free of Firestore so it can be unit-tested exhaustively.
 */

export interface RescueState {
  status: "upcoming" | "completed" | "cancelled" | "missed";
  responsibilityStatus: "awaiting_confirmation" | "confirmed" | "at_risk" | "replacement_needed" | "reassigned";
  startAt: number;
  confirmationDeadline: number;
  primaryId: string | null;
  backupId: string | null;
  rescue: { requestSent: boolean; reminderSent: boolean; escalated: boolean; replacementNeededNotified: boolean; requestSentAt?: number | null };
  reminderMinutes: number[];
  remindersSent: number[];
}

export type RescueAction =
  | { kind: "send_confirmation_request" }
  | { kind: "send_confirmation_reminder" }
  | { kind: "mark_at_risk" }
  | { kind: "escalate" }
  | { kind: "mark_replacement_needed" }
  | { kind: "notify_replacement_needed" }
  | { kind: "event_reminder"; minutes: number };

/** How long before a deadline the single reminder goes out. */
export const REMINDER_BEFORE_DEADLINE_MS = 6 * 3600000;
/** Confirmation requests are sent once the event is within this window. */
export const REQUEST_WINDOW_MS = 7 * 86400000;
/** At-risk responsibilities with no claim this close to the start need a replacement. */
export const REPLACEMENT_NEEDED_WINDOW_MS = 6 * 3600000;
/** Never send the reminder right on the heels of the request. */
export const MIN_GAP_AFTER_REQUEST_MS = 3600000;

export function decideRescueActions(s: RescueState, now: number): RescueAction[] {
  const actions: RescueAction[] = [];
  if (s.status !== "upcoming" || s.startAt <= now) return actions;
  const untilStart = s.startAt - now;
  let rs = s.responsibilityStatus;

  if (rs === "awaiting_confirmation" && s.primaryId) {
    if (now >= s.confirmationDeadline) {
      actions.push({ kind: "mark_at_risk" });
      rs = "at_risk";
    } else if (!s.rescue.requestSent && untilStart <= REQUEST_WINDOW_MS) {
      actions.push({ kind: "send_confirmation_request" });
    } else if (
      s.rescue.requestSent &&
      !s.rescue.reminderSent &&
      now >= s.confirmationDeadline - REMINDER_BEFORE_DEADLINE_MS &&
      now - (s.rescue.requestSentAt ?? 0) >= MIN_GAP_AFTER_REQUEST_MS
    ) {
      actions.push({ kind: "send_confirmation_reminder" });
    }
  }

  if (rs === "at_risk") {
    if (!s.rescue.escalated) actions.push({ kind: "escalate" });
    if (untilStart <= REPLACEMENT_NEEDED_WINDOW_MS || !s.backupId) {
      actions.push({ kind: "mark_replacement_needed" });
      rs = "replacement_needed";
    }
  }

  if (rs === "replacement_needed" && !s.rescue.replacementNeededNotified) {
    actions.push({ kind: "notify_replacement_needed" });
  }

  for (const m of s.reminderMinutes) {
    if (!s.remindersSent.includes(m) && untilStart <= m * 60000) {
      actions.push({ kind: "event_reminder", minutes: m });
    }
  }
  return actions;
}

export function isLastMinute(startAt: number, now: number): boolean {
  return startAt - now < 24 * 3600000;
}
