import { getMessaging } from "firebase-admin/messaging";
import { logger } from "firebase-functions/v2";
import { COL, db, FieldValue } from "../core/admin";

export type NotificationCategory = "events" | "responsibilities" | "tasks" | "announcements" | "availability" | "reports" | "groups";

export type NotificationType =
  | "event_reminder"
  | "event_invitation"
  | "event_updated"
  | "event_cancelled"
  | "responsibility_assigned"
  | "confirmation_request"
  | "confirmation_reminder"
  | "handover_request"
  | "handover_accepted"
  | "handover_rejected"
  | "rescue_alert"
  | "replacement_needed"
  | "responsibility_reassigned"
  | "task_assigned"
  | "task_due_soon"
  | "task_overdue"
  | "availability_proposal"
  | "availability_result"
  | "announcement"
  | "ack_reminder"
  | "event_completed"
  | "event_missed"
  | "group_invite"
  | "group_joined";

export const CATEGORY_OF: Record<NotificationType, NotificationCategory> = {
  event_reminder: "events",
  event_invitation: "events",
  event_updated: "events",
  event_cancelled: "events",
  responsibility_assigned: "responsibilities",
  confirmation_request: "responsibilities",
  confirmation_reminder: "responsibilities",
  handover_request: "responsibilities",
  handover_accepted: "responsibilities",
  handover_rejected: "responsibilities",
  rescue_alert: "responsibilities",
  replacement_needed: "responsibilities",
  responsibility_reassigned: "responsibilities",
  task_assigned: "tasks",
  task_due_soon: "tasks",
  task_overdue: "tasks",
  availability_proposal: "availability",
  availability_result: "availability",
  announcement: "announcements",
  ack_reminder: "announcements",
  event_completed: "reports",
  event_missed: "reports",
  group_invite: "groups",
  group_joined: "groups",
};

export interface NotifyInput {
  userIds: Iterable<string | null | undefined>;
  type: NotificationType;
  title: string;
  body: string;
  /** In-app deep link handled by GoRouter, e.g. /occurrence/abc */
  route: string;
  groupId?: string | null;
  /** When set, a user receives this notification at most once. */
  dedupeKey?: string;
  /** Users who should not be notified (usually the actor). */
  exclude?: string[];
}

function safeKey(k: string): string {
  return k.replace(/[^A-Za-z0-9_-]/g, "_").slice(0, 400);
}

/**
 * Stores an in-app notification for every recipient and sends an FCM push
 * when the recipient's preference for the category is enabled.
 */
export async function notify(input: NotifyInput): Promise<number> {
  const exclude = new Set(input.exclude ?? []);
  const ids = Array.from(new Set(Array.from(input.userIds).filter((u): u is string => !!u && !exclude.has(u))));
  if (ids.length === 0) return 0;
  const category = CATEGORY_OF[input.type];
  let delivered = 0;

  await Promise.all(
    ids.map(async (uid) => {
      const userRef = db().collection(COL.users).doc(uid);
      const notifCol = userRef.collection("notifications");
      const ref = input.dedupeKey ? notifCol.doc(safeKey(`${input.dedupeKey}`)) : notifCol.doc();
      try {
        await ref.create({
          type: input.type,
          category,
          title: input.title,
          body: input.body,
          route: input.route,
          groupId: input.groupId ?? null,
          read: false,
          createdAt: FieldValue.serverTimestamp(),
        });
      } catch (e: unknown) {
        // ALREADY_EXISTS => duplicate; skip push.
        if ((e as { code?: number }).code === 6) return;
        throw e;
      }
      delivered++;
      const user = await userRef.get();
      const prefs = (user.get("notificationPrefs") ?? {}) as Record<string, boolean>;
      if (prefs[category] === false || prefs.push === false) return;
      const devices = await userRef.collection("devices").get();
      const tokens = devices.docs.map((d) => d.get("token") as string).filter(Boolean);
      if (tokens.length === 0) return;
      try {
        const res = await getMessaging().sendEachForMulticast({
          tokens,
          notification: { title: input.title, body: input.body },
          data: { route: input.route, type: input.type, notificationId: ref.id },
          android: {
            priority: "high",
            notification: { channelId: channelFor(category), clickAction: "FLUTTER_NOTIFICATION_CLICK" },
          },
        });
        const stale: Promise<unknown>[] = [];
        res.responses.forEach((r, i) => {
          const code = r.error?.code ?? "";
          if (code.includes("registration-token-not-registered") || code.includes("invalid-argument") || code.includes("invalid-registration-token")) {
            stale.push(devices.docs[i].ref.delete());
          }
        });
        await Promise.all(stale);
      } catch (err) {
        logger.warn("FCM send failed", { uid, err: String(err) });
      }
    }),
  );
  return delivered;
}

export function channelFor(category: NotificationCategory): string {
  switch (category) {
    case "responsibilities":
      return "gather_responsibilities";
    case "events":
      return "gather_events";
    case "announcements":
      return "gather_announcements";
    default:
      return "gather_general";
  }
}

export async function groupAdminIds(groupId: string): Promise<string[]> {
  const snap = await db().collection(COL.memberships).where("groupId", "==", groupId).where("role", "in", ["owner", "admin"]).get();
  return snap.docs.map((d) => d.get("userId") as string);
}

export async function groupMemberIds(groupId: string): Promise<string[]> {
  const snap = await db().collection(COL.memberships).where("groupId", "==", groupId).select("userId").get();
  return snap.docs.map((d) => d.get("userId") as string);
}

export async function logActivity(entry: {
  groupId: string;
  actorId: string | null;
  actorName: string;
  type: string;
  message: string;
  occurrenceId?: string | null;
  eventId?: string | null;
  meta?: Record<string, unknown>;
}): Promise<void> {
  await db().collection(COL.activity).add({ ...entry, occurrenceId: entry.occurrenceId ?? null, eventId: entry.eventId ?? null, meta: entry.meta ?? {}, createdAt: FieldValue.serverTimestamp() });
}
