import { CallableRequest, HttpsError, onCall } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { onDocumentCreated, onDocumentUpdated, onDocumentWritten } from "firebase-functions/v2/firestore";
import { logger, setGlobalOptions } from "firebase-functions/v2";
import { getAuth } from "firebase-admin/auth";
import { COL, db } from "./core/admin";
import { requireAuth } from "./core/guards";
import * as groups from "./groups/groups";
import * as events from "./events/events";
import * as resp from "./responsibilities/responsibilities";
import * as reports from "./reports/reports";
import * as availability from "./availability/availability";
import * as triggers from "./triggers/triggers";

setGlobalOptions({ region: process.env.FUNCTIONS_REGION || "us-central1", maxInstances: 20 });

/** App Check enforcement is opt-in so sideloaded test APKs keep working (see FIREBASE_SETUP.md). */
const enforceAppCheck = process.env.ENFORCE_APP_CHECK === "true";

type Handler = (uid: string, data: Record<string, unknown>, req: CallableRequest<unknown>) => Promise<unknown>;

function callable(name: string, handler: Handler) {
  return onCall({ enforceAppCheck, cors: false }, async (req) => {
    const uid = requireAuth(req);
    const data = req.data && typeof req.data === "object" ? (req.data as Record<string, unknown>) : {};
    try {
      return await handler(uid, data, req);
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      // Firestore transaction contention after retries => ask the client to retry.
      const code = (e as { code?: number }).code;
      if (code === 10) throw new HttpsError("aborted", "Someone else changed this at the same time. Please try again.");
      logger.error(`${name} failed`, { uid, error: String(e), stack: (e as Error).stack });
      throw new HttpsError("internal", "Something went wrong. Please try again.");
    }
  });
}

/* ------------------------------ Groups ------------------------------ */
export const createGroup = callable("createGroup", groups.createGroup);
export const createInviteCode = callable("createInviteCode", groups.createInviteCode);
export const inviteByEmail = callable("inviteByEmail", groups.inviteByEmail);
export const joinGroupWithCode = callable("joinGroupWithCode", groups.joinGroupWithCode);
export const respondToInvite = callable("respondToInvite", (uid, data, req) =>
  groups.respondToInvite(uid, req.auth?.token.email, req.auth?.token.email_verified === true, data),
);
export const revokeInvite = callable("revokeInvite", groups.revokeInvite);
export const leaveGroup = callable("leaveGroup", groups.leaveGroup);
export const removeMember = callable("removeMember", groups.removeMember);
export const setMemberRole = callable("setMemberRole", groups.setMemberRole);
export const transferOwnership = callable("transferOwnership", groups.transferOwnership);
export const deleteGroup = callable("deleteGroup", groups.deleteGroup);

/* ------------------------------ Events ------------------------------ */
export const createEvent = callable("createEvent", events.createEvent);
export const updateEvent = callable("updateEvent", events.updateEvent);
export const cancelEvent = callable("cancelEvent", events.cancelEvent);
export const deleteEvent = callable("deleteEvent", events.deleteEvent);

/* -------------------------- Responsibilities -------------------------- */
export const assignResponsibility = callable("assignResponsibility", resp.assignResponsibility);
export const confirmResponsibility = callable("confirmResponsibility", resp.confirmResponsibility);
export const declineResponsibility = callable("declineResponsibility", resp.declineResponsibility);
export const claimResponsibility = callable("claimResponsibility", resp.claimResponsibility);
export const requestHandover = callable("requestHandover", resp.requestHandover);
export const respondHandover = callable("respondHandover", resp.respondHandover);
export const cancelHandover = callable("cancelHandover", resp.cancelHandover);

/* --------------------------- Reports & analytics --------------------------- */
export const completeOccurrence = callable("completeOccurrence", reports.completeOccurrence);
export const getGroupReliability = callable("getGroupReliability", reports.getGroupReliability);

/* ------------------------------ Availability ------------------------------ */
export const createAvailabilityProposal = callable("createAvailabilityProposal", availability.createProposal);
export const finalizeAvailabilityProposal = callable("finalizeAvailabilityProposal", availability.finalizeProposal);
export const refreshAvailability = callable("refreshAvailability", async (uid, data) => {
  const proposalId = typeof data.proposalId === "string" ? data.proposalId : "";
  const p = await db().collection(COL.proposals).doc(proposalId).get();
  if (!p.exists) throw new HttpsError("not-found", "Proposal not found.");
  const m = await db().collection(COL.memberships).doc(`${p.get("groupId")}_${uid}`).get();
  if (!m.exists) throw new HttpsError("permission-denied", "You are not a member of this group.");
  await availability.recomputeProposal(proposalId);
  return { ok: true };
});

/* ------------------------------ Account ------------------------------ */
export const deleteAccount = callable("deleteAccount", async (uid) => {
  const mem = await db().collection(COL.memberships).where("userId", "==", uid).get();
  for (const m of mem.docs) {
    if (m.get("role") === "owner") {
      const others = await db().collection(COL.memberships).where("groupId", "==", m.get("groupId")).limit(2).get();
      if (others.size > 1) throw new HttpsError("failed-precondition", `Transfer ownership of ${m.get("groupName")} before deleting your account.`);
    }
  }
  for (const m of mem.docs) await groups.leaveGroup(uid, { groupId: m.get("groupId") });
  await db().recursiveDelete(db().collection(COL.users).doc(uid));
  await db().collection(COL.memberAvailability).doc(uid).delete();
  await getAuth().deleteUser(uid);
  return { ok: true };
});

/* ------------------------------ Triggers ------------------------------ */
export const onTaskWritten = onDocumentWritten(`${COL.tasks}/{taskId}`, async (e) => {
  await triggers.onTaskWritten(e.data?.before.data(), e.data?.after.data(), e.params.taskId);
});
export const onAttendanceWritten = onDocumentWritten(`${COL.attendance}/{id}`, async (e) => {
  if (!e.data) return;
  await triggers.onAttendanceWritten(e.data.before.data(), e.data.after.data(), e.data.after.ref);
});
export const onOccurrenceUpdated = onDocumentUpdated(`${COL.occurrences}/{id}`, async (e) => {
  if (!e.data) return;
  await triggers.onOccurrenceUpdated(e.params.id, e.data.before.data(), e.data.after.data());
});
export const onAnnouncementCreated = onDocumentCreated(`${COL.announcements}/{id}`, async (e) => {
  if (!e.data) return;
  await triggers.onAnnouncementCreated(e.params.id, e.data.data());
});
export const onReceiptWritten = onDocumentWritten(`${COL.receipts}/{id}`, async (e) => {
  const a = (e.data?.after.data() ?? e.data?.before.data())?.announcementId;
  if (a) await triggers.recountReceipts(a);
});
export const onAvailabilityResponseWritten = onDocumentWritten(`${COL.proposalResponses}/{id}`, async (e) => {
  const p = (e.data?.after.data() ?? e.data?.before.data())?.proposalId;
  if (p) await availability.recomputeProposal(p);
});
export const onMemberAvailabilityWritten = onDocumentWritten(`${COL.memberAvailability}/{uid}`, async (e) => {
  const mem = await db().collection(COL.memberships).where("userId", "==", e.params.uid).get();
  for (const m of mem.docs) {
    const open = await db().collection(COL.proposals).where("groupId", "==", m.get("groupId")).where("status", "==", "open").limit(10).get();
    for (const p of open.docs) await availability.recomputeProposal(p.id);
  }
});
export const onGroupUpdated = onDocumentUpdated(`${COL.groups}/{id}`, async (e) => {
  if (!e.data) return;
  await triggers.onGroupUpdated(e.params.id, e.data.before.data(), e.data.after.data());
});
export const onUserWritten = onDocumentWritten(`${COL.users}/{uid}`, async (e) => {
  const after = e.data?.after.data();
  if (!after) return;
  await triggers.onUserUpdated(e.params.uid, e.data?.before.data(), after);
});

/* --------------------------- Scheduled jobs --------------------------- */
export const rescueMonitor = onSchedule({ schedule: "every 15 minutes", timeoutSeconds: 300 }, async () => {
  const r = await resp.runRescueMonitor();
  logger.info("rescueMonitor", r);
});
export const taskDeadlineMonitor = onSchedule({ schedule: "every 15 minutes", timeoutSeconds: 300 }, async () => {
  logger.info("taskDeadlineMonitor", { sent: await triggers.runTaskDeadlineMonitor() });
});
export const missedEventMonitor = onSchedule({ schedule: "every 60 minutes", timeoutSeconds: 300 }, async () => {
  logger.info("missedEventMonitor", { marked: await resp.runMissedEventMonitor() });
});
export const ackReminderMonitor = onSchedule({ schedule: "every 60 minutes", timeoutSeconds: 300 }, async () => {
  logger.info("ackReminderMonitor", { processed: await triggers.runAckReminders() });
});
export const extendRecurringSeries = onSchedule({ schedule: "every day 03:00", timeoutSeconds: 540 }, async () => {
  logger.info("extendRecurringSeries", { created: await events.extendRecurringSeries() });
});
export const refreshReliabilityScores = onSchedule({ schedule: "every day 04:00", timeoutSeconds: 540 }, async () => {
  logger.info("refreshReliabilityScores", { groups: await reports.refreshReliabilityScores() });
});
