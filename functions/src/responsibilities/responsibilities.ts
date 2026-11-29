import { HttpsError } from "firebase-functions/v2/https";
import { logger } from "firebase-functions/v2";
import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { getMembership, id, isAdminRole, oneOf, requireMember, str } from "../core/guards";
import { groupAdminIds, logActivity, notify } from "../notifications/notify";
import { readConflicts, throwConflict, touchSchedulingLock } from "../scheduling/conflicts";
import { freshRescue, initialStatus, People, resolvePeople, writeResponsibilities } from "../events/model";
import { decideRescueActions, isLastMinute, RescueState } from "./rescueRules";

type Role = "primary" | "backup";

function occRef(occurrenceId: string) {
  return db().collection(COL.occurrences).doc(occurrenceId);
}

function peopleOf(o: FirebaseFirestore.DocumentData): People {
  return { primaryId: o.primaryId ?? null, primaryName: o.primaryName ?? null, backupId: o.backupId ?? null, backupName: o.backupName ?? null };
}

function baseOf(o: FirebaseFirestore.DocumentData) {
  return { eventId: o.eventId, groupId: o.groupId, groupName: o.groupName, title: o.title, location: o.location ?? "" };
}

/** Admin / organiser assigns (or clears) the primary or backup for one occurrence. */
export async function assignResponsibility(uid: string, data: Record<string, unknown>) {
  const occurrenceId = id(data.occurrenceId, "occurrenceId");
  const role = oneOf(data.role, "role", ["primary", "backup"] as const);
  const userId = data.userId ? id(data.userId, "userId") : null;
  const pre = await occRef(occurrenceId).get();
  if (!pre.exists) throw new HttpsError("not-found", "Event not found.");
  const actor = await requireMember(pre.get("groupId"), uid);
  const isOrganiser = pre.get("createdBy") === uid;
  // Members may volunteer themselves for an open primary slot via claimResponsibility instead.
  if (!isAdminRole(actor.role) && !isOrganiser) throw new HttpsError("permission-denied", "Only the organiser or an administrator can assign responsibilities.");
  const now = Date.now();
  const res = await db().runTransaction(async (tx) => {
    const snap = await tx.get(occRef(occurrenceId));
    const o = snap.data()!;
    if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "Only upcoming events can be reassigned.");
    const current = peopleOf(o);
    const nextPrimary = role === "primary" ? userId : current.primaryId === userId ? null : current.primaryId;
    const nextBackup = role === "backup" ? userId : current.backupId === userId ? null : current.backupId;
    const people = await resolvePeople(tx, o.groupId, nextPrimary, nextBackup);
    if (userId) {
      const conflicts = await readConflicts(tx, userId, [{ start: o.startAt.toDate(), end: o.endAt.toDate(), occurrenceId }], new Set([occurrenceId]));
      if (conflicts.length) throwConflict(conflicts, role === "primary" ? people.primaryName ?? "This member" : people.backupName ?? "This member");
      touchSchedulingLock(tx, userId);
    }
    const upd: Record<string, unknown> = { ...people, updatedAt: FieldValue.serverTimestamp() };
    let status = o.responsibilityStatus as string;
    const primaryChanged = role === "primary" && current.primaryId !== people.primaryId;
    let lastMinute = false;
    if (primaryChanged) {
      // Replacing someone while the rescue workflow is active => "reassigned" (rescue resolved).
      const inRescue = ["at_risk", "replacement_needed"].includes(o.responsibilityStatus);
      if (!people.primaryId) status = "replacement_needed";
      else if (inRescue) status = "reassigned";
      else status = initialStatus(people.primaryId, uid);
      upd.responsibilityStatus = status;
      upd.rescue = status === "reassigned" ? { ...freshRescue(), requestSent: true, reminderSent: true } : freshRescue();
      upd.confirmedAt = status === "confirmed" || status === "reassigned" ? FieldValue.serverTimestamp() : null;
      upd.confirmedOnTime = status === "confirmed" ? true : status === "reassigned" ? false : null;
      upd.reassignedFrom = current.primaryId;
      lastMinute = !!current.primaryId && isLastMinute(o.startAt.toMillis(), now);
      if (lastMinute) upd.lastMinuteReplacements = FieldValue.increment(1);
    }
    tx.update(occRef(occurrenceId), upd);
    writeResponsibilities(tx, occurrenceId, people, baseOf(o), o.startAt.toDate(), o.endAt.toDate(), status);
    return { o, people, previous: role === "primary" ? current.primaryId : current.backupId, lastMinute };
  });
  if (userId && userId !== uid) {
    await notify({
      userIds: [userId],
      type: "responsibility_assigned",
      title: role === "primary" ? "You're responsible for an event" : "You're a backup",
      body: `${actor.displayName} assigned you as ${role === "primary" ? "lead" : "backup"} for "${res.o.title}" (${res.o.groupName}).`,
      route: `/occurrence/${occurrenceId}`,
      groupId: res.o.groupId,
    });
  }
  if (res.previous && res.previous !== userId && res.previous !== uid) {
    await notify({
      userIds: [res.previous],
      type: "responsibility_reassigned",
      title: "Responsibility reassigned",
      body: `You are no longer the ${role === "primary" ? "lead" : "backup"} for "${res.o.title}".`,
      route: `/occurrence/${occurrenceId}`,
      groupId: res.o.groupId,
    });
  }
  await logActivity({
    groupId: res.o.groupId,
    actorId: uid,
    actorName: actor.displayName,
    type: "responsibility_assigned",
    message: userId
      ? `${actor.displayName} assigned ${role === "primary" ? res.people.primaryName : res.people.backupName} as ${role} for ${res.o.title}`
      : `${actor.displayName} cleared the ${role} for ${res.o.title}`,
    occurrenceId,
    eventId: res.o.eventId,
    meta: { role, from: res.previous, to: userId, lastMinute: res.lastMinute },
  });
  return { ok: true };
}

export async function confirmResponsibility(uid: string, data: Record<string, unknown>) {
  const occurrenceId = id(data.occurrenceId, "occurrenceId");
  const res = await db().runTransaction(async (tx) => {
    const snap = await tx.get(occRef(occurrenceId));
    if (!snap.exists) throw new HttpsError("not-found", "Event not found.");
    const o = snap.data()!;
    if (o.primaryId !== uid) throw new HttpsError("permission-denied", "Only the responsible member can confirm.");
    if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "This event is no longer upcoming.");
    if (o.responsibilityStatus === "confirmed") return { o, already: true };
    const onTime = Date.now() <= o.confirmationDeadline.toMillis();
    tx.update(occRef(occurrenceId), {
      responsibilityStatus: "confirmed",
      confirmedAt: FieldValue.serverTimestamp(),
      confirmedOnTime: onTime,
      updatedAt: FieldValue.serverTimestamp(),
    });
    tx.set(db().collection(COL.responsibilities).doc(`${occurrenceId}_primary`), { status: "confirmed" }, { merge: true });
    return { o, already: false };
  });
  if (!res.already) {
    await logActivity({
      groupId: res.o.groupId,
      actorId: uid,
      actorName: res.o.primaryName ?? "Member",
      type: "responsibility_confirmed",
      message: `${res.o.primaryName} confirmed ${res.o.title}`,
      occurrenceId,
      eventId: res.o.eventId,
    });
  }
  return { ok: true };
}

/** The responsible person says they cannot do it; the rescue workflow kicks in immediately. */
export async function declineResponsibility(uid: string, data: Record<string, unknown>) {
  const occurrenceId = id(data.occurrenceId, "occurrenceId");
  const reason = str(data.reason, "Reason", { optional: true, max: 300 });
  const res = await db().runTransaction(async (tx) => {
    const snap = await tx.get(occRef(occurrenceId));
    if (!snap.exists) throw new HttpsError("not-found", "Event not found.");
    const o = snap.data()!;
    if (o.primaryId !== uid) throw new HttpsError("permission-denied", "Only the responsible member can decline.");
    if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "This event is no longer upcoming.");
    const status = o.backupId ? "at_risk" : "replacement_needed";
    tx.update(occRef(occurrenceId), {
      responsibilityStatus: status,
      declineReason: reason,
      confirmedAt: null,
      "rescue.escalated": false,
      "rescue.replacementNeededNotified": false,
      updatedAt: FieldValue.serverTimestamp(),
    });
    tx.set(db().collection(COL.responsibilities).doc(`${occurrenceId}_primary`), { status }, { merge: true });
    return { o, status };
  });
  await logActivity({
    groupId: res.o.groupId,
    actorId: uid,
    actorName: res.o.primaryName ?? "Member",
    type: "responsibility_declined",
    message: `${res.o.primaryName} can no longer lead ${res.o.title}${reason ? `: ${reason}` : ""}`,
    occurrenceId,
    eventId: res.o.eventId,
  });
  // Escalation notifications are sent by the rescue monitor for consistency/deduplication,
  // but run it now for this occurrence so people hear about it immediately.
  await processOccurrenceRescue(occurrenceId, Date.now());
  return { ok: true, status: res.status };
}

/** Backup (or any member when a replacement is needed) takes over an at-risk responsibility. */
export async function claimResponsibility(uid: string, data: Record<string, unknown>) {
  const occurrenceId = id(data.occurrenceId, "occurrenceId");
  const pre = await occRef(occurrenceId).get();
  if (!pre.exists) throw new HttpsError("not-found", "Event not found.");
  const member = await requireMember(pre.get("groupId"), uid);
  const now = Date.now();
  const res = await db().runTransaction(async (tx) => {
    const snap = await tx.get(occRef(occurrenceId));
    const o = snap.data()!;
    if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "This event is no longer upcoming.");
    const rs = o.responsibilityStatus as string;
    const isBackup = o.backupId === uid;
    const open = rs === "replacement_needed" || (rs === "at_risk" && (isBackup || isAdminRole(member.role)));
    if (!open) throw new HttpsError("failed-precondition", rs === "at_risk" ? "Only the designated backup can claim this right now." : "This responsibility is not open for claiming.");
    if (o.primaryId === uid) throw new HttpsError("failed-precondition", "You are already responsible.");
    const conflicts = await readConflicts(tx, uid, [{ start: o.startAt.toDate(), end: o.endAt.toDate(), occurrenceId }], new Set([occurrenceId]));
    if (conflicts.length) throwConflict(conflicts, "You");
    touchSchedulingLock(tx, uid);
    const people: People = {
      primaryId: uid,
      primaryName: member.displayName,
      backupId: isBackup ? null : o.backupId ?? null,
      backupName: isBackup ? null : o.backupName ?? null,
    };
    const lastMinute = isLastMinute(o.startAt.toMillis(), now);
    tx.update(occRef(occurrenceId), {
      ...people,
      responsibilityStatus: "reassigned",
      reassignedFrom: o.primaryId ?? null,
      confirmedAt: FieldValue.serverTimestamp(),
      confirmedOnTime: false,
      rescue: { ...freshRescue(), requestSent: true, reminderSent: true },
      lastMinuteReplacements: FieldValue.increment(lastMinute ? 1 : 0),
      updatedAt: FieldValue.serverTimestamp(),
    });
    writeResponsibilities(tx, occurrenceId, people, baseOf(o), o.startAt.toDate(), o.endAt.toDate(), "reassigned");
    return { o, lastMinute };
  });
  await logActivity({
    groupId: res.o.groupId,
    actorId: uid,
    actorName: member.displayName,
    type: "responsibility_claimed",
    message: `${member.displayName} stepped in to lead ${res.o.title}`,
    occurrenceId,
    eventId: res.o.eventId,
    meta: { from: res.o.primaryId ?? null, to: uid, lastMinute: res.lastMinute },
  });
  await notify({
    userIds: [res.o.primaryId, ...(await groupAdminIds(res.o.groupId))],
    exclude: [uid],
    type: "responsibility_reassigned",
    title: "Responsibility rescued",
    body: `${member.displayName} is now leading "${res.o.title}".`,
    route: `/occurrence/${occurrenceId}`,
    groupId: res.o.groupId,
    dedupeKey: `claimed_${occurrenceId}_${uid}`,
  });
  return { ok: true };
}

/* ----------------------------- Handovers ----------------------------- */

export async function requestHandover(uid: string, data: Record<string, unknown>) {
  const occurrenceId = id(data.occurrenceId, "occurrenceId");
  const role = oneOf(data.role, "role", ["primary", "backup"] as const, "primary");
  const toUserId = id(data.toUserId, "toUserId");
  const reason = str(data.reason, "Reason", { optional: true, max: 300 });
  if (toUserId === uid) throw new HttpsError("invalid-argument", "Choose another member.");
  const snap = await occRef(occurrenceId).get();
  if (!snap.exists) throw new HttpsError("not-found", "Event not found.");
  const o = snap.data()!;
  if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "This event is no longer upcoming.");
  const holder = role === "primary" ? o.primaryId : o.backupId;
  if (holder !== uid) throw new HttpsError("permission-denied", "You can only hand over a responsibility you hold.");
  const from = await requireMember(o.groupId, uid);
  const to = await getMembership(o.groupId, toUserId);
  if (!to) throw new HttpsError("failed-precondition", "The replacement must be a member of the group.");
  const otherRoleHolder = role === "primary" ? o.backupId : o.primaryId;
  const pending = await db()
    .collection(COL.handovers)
    .where("occurrenceId", "==", occurrenceId)
    .where("role", "==", role)
    .where("status", "==", "pending")
    .limit(1)
    .get();
  if (!pending.empty) throw new HttpsError("already-exists", "A handover request is already pending for this responsibility.");

  // Early, non-binding conflict check so the requester gets immediate feedback.
  // The binding check happens again in the acceptance transaction.
  await db().runTransaction(async (tx) => {
    const conflicts = await readConflicts(tx, toUserId, [{ start: o.startAt.toDate(), end: o.endAt.toDate(), occurrenceId }], new Set([occurrenceId]));
    if (conflicts.length) throwConflict(conflicts, to.displayName);
  });

  const ref = db().collection(COL.handovers).doc();
  await ref.set({
    occurrenceId,
    eventId: o.eventId,
    groupId: o.groupId,
    groupName: o.groupName,
    eventTitle: o.title,
    startAt: o.startAt,
    endAt: o.endAt,
    role,
    fromUserId: uid,
    fromName: from.displayName,
    fromPhotoUrl: from.photoUrl ?? null,
    toUserId,
    toName: to.displayName,
    reason,
    status: "pending",
    swapsWithOtherRole: otherRoleHolder === toUserId,
    createdAt: FieldValue.serverTimestamp(),
    respondedAt: null,
    responseNote: "",
  });
  await occRef(occurrenceId).update({ pendingHandoverId: ref.id, updatedAt: FieldValue.serverTimestamp() });
  await notify({
    userIds: [toUserId],
    type: "handover_request",
    title: "Transfer request",
    body: `${from.displayName} asked you to take over as ${role === "primary" ? "lead" : "backup"} for "${o.title}" (${o.groupName}).`,
    route: `/handover/${ref.id}`,
    groupId: o.groupId,
    dedupeKey: `handover_${ref.id}`,
  });
  await logActivity({
    groupId: o.groupId,
    actorId: uid,
    actorName: from.displayName,
    type: "handover_requested",
    message: `${from.displayName} requested a handover of ${o.title} to ${to.displayName}`,
    occurrenceId,
    eventId: o.eventId,
  });
  return { handoverId: ref.id };
}

export async function respondHandover(uid: string, data: Record<string, unknown>) {
  const handoverId = id(data.handoverId, "handoverId");
  const accept = data.accept === true;
  const note = str(data.note, "Note", { optional: true, max: 300 });
  const hRef = db().collection(COL.handovers).doc(handoverId);
  const now = Date.now();
  const res = await db().runTransaction(async (tx) => {
    const hs = await tx.get(hRef);
    if (!hs.exists) throw new HttpsError("not-found", "Handover request not found.");
    const h = hs.data()!;
    if (h.toUserId !== uid) throw new HttpsError("permission-denied", "This request was sent to someone else.");
    if (h.status !== "pending") throw new HttpsError("failed-precondition", `This request was already ${h.status}.`);
    const os = await tx.get(occRef(h.occurrenceId));
    if (!os.exists) throw new HttpsError("not-found", "Event no longer exists.");
    const o = os.data()!;
    if (!accept) {
      tx.update(hRef, { status: "rejected", respondedAt: FieldValue.serverTimestamp(), responseNote: note });
      tx.update(occRef(h.occurrenceId), { pendingHandoverId: null });
      return { h, o, accepted: false, lastMinute: false };
    }
    if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "This event is no longer upcoming.");
    const role = h.role as Role;
    const holder = role === "primary" ? o.primaryId : o.backupId;
    if (holder !== h.fromUserId) {
      tx.update(hRef, { status: "expired", respondedAt: FieldValue.serverTimestamp() });
      return { h, o, accepted: false, expired: true, lastMinute: false };
    }
    const mem = await tx.get(db().collection(COL.memberships).doc(`${o.groupId}_${uid}`));
    if (!mem.exists) throw new HttpsError("permission-denied", "You are no longer a member of this group.");
    // Binding conflict re-check, serialized by the scheduling lock.
    const conflicts = await readConflicts(tx, uid, [{ start: o.startAt.toDate(), end: o.endAt.toDate(), occurrenceId: h.occurrenceId }], new Set([h.occurrenceId]));
    if (conflicts.length) throwConflict(conflicts, "You");
    touchSchedulingLock(tx, uid);
    const name = mem.get("displayName") as string;
    const people = peopleOf(o);
    if (role === "primary") {
      people.primaryId = uid;
      people.primaryName = name;
      if (people.backupId === uid) {
        people.backupId = null;
        people.backupName = null;
      }
    } else {
      people.backupId = uid;
      people.backupName = name;
    }
    const lastMinute = isLastMinute(o.startAt.toMillis(), now);
    const upd: Record<string, unknown> = { ...people, pendingHandoverId: null, updatedAt: FieldValue.serverTimestamp() };
    let status = o.responsibilityStatus as string;
    if (role === "primary") {
      // Explicit acceptance counts as confirmation by the new owner.
      status = "confirmed";
      upd.responsibilityStatus = status;
      upd.confirmedAt = FieldValue.serverTimestamp();
      upd.confirmedOnTime = now <= o.confirmationDeadline.toMillis();
      upd.rescue = { ...freshRescue(), requestSent: true, reminderSent: true };
      if (lastMinute) upd.lastMinuteReplacements = FieldValue.increment(1);
    }
    tx.update(occRef(h.occurrenceId), upd);
    writeResponsibilities(tx, h.occurrenceId, people, baseOf(o), o.startAt.toDate(), o.endAt.toDate(), status);
    tx.update(hRef, { status: "accepted", respondedAt: FieldValue.serverTimestamp(), responseNote: note });
    return { h, o, accepted: true, lastMinute };
  });
  const h = res.h;
  await notify({
    userIds: [h.fromUserId],
    type: res.accepted ? "handover_accepted" : "handover_rejected",
    title: res.accepted ? "Handover accepted" : "Handover declined",
    body: res.accepted
      ? `${h.toName} accepted responsibility for "${h.eventTitle}".`
      : `${h.toName} declined to take over "${h.eventTitle}"${note ? `: ${note}` : "."} You are still responsible.`,
    route: `/occurrence/${h.occurrenceId}`,
    groupId: h.groupId,
    dedupeKey: `handover_resp_${handoverId}`,
  });
  if (res.accepted) {
    await notify({
      userIds: await groupAdminIds(h.groupId),
      exclude: [uid, h.fromUserId],
      type: "handover_accepted",
      title: "Responsibility handed over",
      body: `${h.toName} replaced ${h.fromName} for "${h.eventTitle}".`,
      route: `/occurrence/${h.occurrenceId}`,
      groupId: h.groupId,
      dedupeKey: `handover_admin_${handoverId}`,
    });
  }
  await logActivity({
    groupId: h.groupId,
    actorId: uid,
    actorName: h.toName,
    type: res.accepted ? "handover_accepted" : "handover_rejected",
    message: res.accepted ? `${h.toName} took over ${h.eventTitle} from ${h.fromName}` : `${h.toName} declined the handover of ${h.eventTitle}`,
    occurrenceId: h.occurrenceId,
    eventId: h.eventId,
    meta: { role: h.role, from: h.fromUserId, to: h.toUserId, lastMinute: res.lastMinute, handoverId },
  });
  return { ok: true, accepted: res.accepted };
}

export async function cancelHandover(uid: string, data: Record<string, unknown>) {
  const handoverId = id(data.handoverId, "handoverId");
  const ref = db().collection(COL.handovers).doc(handoverId);
  await db().runTransaction(async (tx) => {
    const h = await tx.get(ref);
    if (!h.exists) throw new HttpsError("not-found", "Handover request not found.");
    if (h.get("fromUserId") !== uid) throw new HttpsError("permission-denied", "Only the requester can cancel.");
    if (h.get("status") !== "pending") throw new HttpsError("failed-precondition", "This request is no longer pending.");
    tx.update(ref, { status: "cancelled", respondedAt: FieldValue.serverTimestamp() });
    tx.update(occRef(h.get("occurrenceId")), { pendingHandoverId: null });
  });
  return { ok: true };
}

/* ------------------------ Automatic rescue monitor ------------------------ */

function toRescueState(o: FirebaseFirestore.DocumentData): RescueState {
  return {
    status: o.status,
    responsibilityStatus: o.responsibilityStatus,
    startAt: o.startAt.toMillis(),
    confirmationDeadline: o.confirmationDeadline?.toMillis() ?? o.startAt.toMillis(),
    primaryId: o.primaryId ?? null,
    backupId: o.backupId ?? null,
    rescue: { ...freshRescue(), ...(o.rescue ?? {}) },
    reminderMinutes: o.reminderMinutes ?? [],
    remindersSent: o.remindersSent ?? [],
  };
}

const fmtTime = (ms: number, tz: string) =>
  new Date(ms).toLocaleString("en-US", { timeZone: tz || "UTC", weekday: "short", hour: "numeric", minute: "2-digit" });

/**
 * Applies rescue actions for one occurrence. State flags are claimed in a transaction
 * BEFORE notifications go out, so overlapping monitor runs never double-notify.
 */
export async function processOccurrenceRescue(occurrenceId: string, now: number): Promise<string[]> {
  const ref = occRef(occurrenceId);
  const claimed = await db().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return null;
    const o = snap.data()!;
    const actions = decideRescueActions(toRescueState(o), now);
    if (actions.length === 0) return null;
    const upd: Record<string, unknown> = {};
    const sent: number[] = [];
    for (const a of actions) {
      switch (a.kind) {
        case "send_confirmation_request":
          upd["rescue.requestSent"] = true;
          upd["rescue.requestSentAt"] = now;
          break;
        case "send_confirmation_reminder":
          upd["rescue.reminderSent"] = true;
          break;
        case "mark_at_risk":
          upd.responsibilityStatus = "at_risk";
          break;
        case "escalate":
          upd["rescue.escalated"] = true;
          break;
        case "mark_replacement_needed":
          upd.responsibilityStatus = "replacement_needed";
          break;
        case "notify_replacement_needed":
          upd["rescue.replacementNeededNotified"] = true;
          break;
        case "event_reminder":
          sent.push(a.minutes);
          break;
      }
    }
    if (sent.length) upd.remindersSent = FieldValue.arrayUnion(...sent);
    upd.updatedAt = FieldValue.serverTimestamp();
    tx.update(ref, upd);
    if (typeof upd.responsibilityStatus === "string" && o.primaryId) {
      tx.set(db().collection(COL.responsibilities).doc(`${occurrenceId}_primary`), { status: upd.responsibilityStatus }, { merge: true });
    }
    return { o, actions };
  });
  if (!claimed) return [];
  const { o, actions } = claimed;
  const route = `/occurrence/${occurrenceId}`;
  const when = fmtTime(o.startAt.toMillis(), o.timezone);
  for (const a of actions) {
    try {
      switch (a.kind) {
        case "send_confirmation_request":
          await notify({ userIds: [o.primaryId], type: "confirmation_request", title: "Please confirm your responsibility", body: `Can you still lead "${o.title}" (${o.groupName}) on ${when}? Tap to confirm or hand over.`, route, groupId: o.groupId, dedupeKey: `confreq_${occurrenceId}_${o.primaryId}` });
          break;
        case "send_confirmation_reminder":
          await notify({ userIds: [o.primaryId], type: "confirmation_reminder", title: "Confirmation needed soon", body: `"${o.title}" will be marked at risk if you don't confirm before the deadline.`, route, groupId: o.groupId, dedupeKey: `confrem_${occurrenceId}_${o.primaryId}` });
          break;
        case "escalate": {
          const admins = await groupAdminIds(o.groupId);
          await notify({ userIds: admins, exclude: [o.primaryId], type: "rescue_alert", title: "Responsibility at risk", body: `${o.primaryName ?? "The lead"} hasn't confirmed "${o.title}" (${when}).${o.backupName ? ` Backup: ${o.backupName}.` : " No backup assigned."}`, route, groupId: o.groupId, dedupeKey: `escalate_admin_${occurrenceId}_${o.primaryId}` });
          if (o.backupId) {
            await notify({ userIds: [o.backupId], type: "rescue_alert", title: "You may need to step in", body: `"${o.title}" is unconfirmed. Tap to claim the lead role.`, route, groupId: o.groupId, dedupeKey: `escalate_backup_${occurrenceId}_${o.backupId}` });
          }
          break;
        }
        case "notify_replacement_needed": {
          const admins = await groupAdminIds(o.groupId);
          await notify({ userIds: [...admins, o.backupId], exclude: [o.primaryId], type: "replacement_needed", title: "Replacement needed", body: `"${o.title}" (${when}) has no confirmed lead. Assign someone or claim it.`, route, groupId: o.groupId, dedupeKey: `replneeded_${occurrenceId}_${o.startAt.toMillis()}` });
          break;
        }
        case "event_reminder": {
          const going = await db().collection(COL.attendance).where("occurrenceId", "==", occurrenceId).where("rsvp", "==", "going").get();
          const ids = [o.primaryId, o.backupId, ...going.docs.map((d) => d.get("userId") as string)];
          const label = a.minutes >= 1440 ? `${Math.round(a.minutes / 1440)} day(s)` : a.minutes >= 60 ? `${Math.round(a.minutes / 60)} hour(s)` : `${a.minutes} minutes`;
          await notify({ userIds: ids, type: "event_reminder", title: `Starting in ${label}`, body: `${o.title} · ${o.location || o.groupName}`, route, groupId: o.groupId, dedupeKey: `reminder_${occurrenceId}_${a.minutes}_${o.startAt.toMillis()}` });
          break;
        }
        default:
          break;
      }
    } catch (e) {
      logger.error("rescue notification failed", { occurrenceId, action: a.kind, e: String(e) });
    }
  }
  return actions.map((a) => a.kind);
}

/** Scheduled every 15 minutes. */
export async function runRescueMonitor(now = Date.now()) {
  const snap = await db()
    .collection(COL.occurrences)
    .where("status", "==", "upcoming")
    .where("startAt", ">", Timestamp.fromMillis(now))
    .where("startAt", "<=", Timestamp.fromMillis(now + 8 * 86400000))
    .get();
  let acted = 0;
  for (const d of snap.docs) {
    const actions = decideRescueActions(toRescueState(d.data()), now);
    if (actions.length === 0) continue;
    await processOccurrenceRescue(d.id, now);
    acted++;
  }
  return { scanned: snap.size, acted };
}

/** Scheduled hourly: an upcoming occurrence that ended 12h+ ago without a report is "missed". */
export async function runMissedEventMonitor(now = Date.now()) {
  const snap = await db()
    .collection(COL.occurrences)
    .where("status", "==", "upcoming")
    .where("endAt", "<", Timestamp.fromMillis(now - 12 * 3600000))
    .limit(300)
    .get();
  for (const d of snap.docs) {
    const o = d.data();
    await d.ref.update({ status: "missed", missedAt: FieldValue.serverTimestamp() });
    const resp = await db().collection(COL.responsibilities).where("occurrenceId", "==", d.id).get();
    await Promise.all(resp.docs.map((r) => r.ref.update({ active: false })));
    await notify({
      userIds: [o.primaryId, ...(await groupAdminIds(o.groupId))],
      type: "event_missed",
      title: "Event report missing",
      body: `No completion report was filed for "${o.title}". It has been marked as missed — you can still file a late report.`,
      route: `/occurrence/${d.id}`,
      groupId: o.groupId,
      dedupeKey: `missed_${d.id}`,
    });
  }
  return snap.size;
}
