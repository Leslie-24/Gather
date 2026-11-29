import { HttpsError } from "firebase-functions/v2/https";
import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { id, isAdminRole, requireMember, str } from "../core/guards";
import { groupMemberIds, logActivity, notify } from "../notifications/notify";
import { computeReliability, OccurrenceStat } from "./reliability";

/** Mark an occurrence completed and file its accountability report. */
export async function completeOccurrence(uid: string, data: Record<string, unknown>) {
  const occurrenceId = id(data.occurrenceId, "occurrenceId");
  const summary = str(data.summary, "Summary", { min: 3, max: 3000 });
  const problems = str(data.problems, "Problems encountered", { optional: true, max: 2000 });
  const attendedUserIds = Array.isArray(data.attendedUserIds) ? (data.attendedUserIds as unknown[]).filter((u): u is string => typeof u === "string").slice(0, 500) : [];
  const occRef = db().collection(COL.occurrences).doc(occurrenceId);
  const pre = await occRef.get();
  if (!pre.exists) throw new HttpsError("not-found", "Event not found.");
  const o = pre.data()!;
  const member = await requireMember(o.groupId, uid);
  if (o.primaryId !== uid && o.backupId !== uid && !isAdminRole(member.role) && o.createdBy !== uid) {
    throw new HttpsError("permission-denied", "Only the responsible members, organiser or an administrator can file the report.");
  }
  if (!["upcoming", "missed"].includes(o.status)) throw new HttpsError("failed-precondition", `This event is already ${o.status}.`);
  if (o.startAt.toMillis() > Date.now()) throw new HttpsError("failed-precondition", "An event can only be completed after it starts.");

  const tasks = await db().collection(COL.tasks).where("occurrenceId", "==", occurrenceId).get();
  const completedTasks = tasks.docs.filter((t) => t.get("completed")).map((t) => ({ id: t.id, title: t.get("title") as string, assigneeName: (t.get("assigneeName") as string) ?? null }));
  const unfinishedTasks = tasks.docs.filter((t) => !t.get("completed")).map((t) => ({ id: t.id, title: t.get("title") as string, assigneeName: (t.get("assigneeName") as string) ?? null }));

  // Only actual group members count as attendees.
  const memberSnap = await db().collection(COL.memberships).where("groupId", "==", o.groupId).get();
  const members = new Map(memberSnap.docs.map((d) => [d.get("userId") as string, d.get("displayName") as string]));
  const attended = new Set(attendedUserIds.filter((u) => members.has(u)));
  const attendanceSnap = await db().collection(COL.attendance).where("occurrenceId", "==", occurrenceId).get();

  const writer = db().bulkWriter();
  const seen = new Set<string>();
  for (const a of attendanceSnap.docs) {
    seen.add(a.get("userId"));
    writer.update(a.ref, { attended: attended.has(a.get("userId")), updatedAt: FieldValue.serverTimestamp() });
  }
  for (const u of attended) {
    if (seen.has(u)) continue;
    writer.set(db().collection(COL.attendance).doc(`${occurrenceId}_${u}`), {
      occurrenceId,
      eventId: o.eventId,
      groupId: o.groupId,
      groupName: o.groupName,
      title: o.title,
      location: o.location ?? "",
      startAt: o.startAt,
      endAt: o.endAt,
      userId: u,
      displayName: members.get(u),
      rsvp: "going",
      attended: true,
      walkIn: true,
      updatedAt: FieldValue.serverTimestamp(),
    });
  }
  writer.set(db().collection(COL.reports).doc(occurrenceId), {
    occurrenceId,
    eventId: o.eventId,
    groupId: o.groupId,
    groupName: o.groupName,
    title: o.title,
    startAt: o.startAt,
    summary,
    problems,
    completedTasks: completedTasks.slice(0, 200),
    unfinishedTasks: unfinishedTasks.slice(0, 200),
    attendedCount: attended.size,
    goingCount: o.goingCount ?? 0,
    late: o.status === "missed",
    submittedBy: uid,
    submittedByName: member.displayName,
    submittedAt: FieldValue.serverTimestamp(),
  });
  writer.update(occRef, {
    status: "completed",
    completedAt: FieldValue.serverTimestamp(),
    completedBy: uid,
    attendedCount: attended.size,
    reportSubmitted: true,
    updatedAt: FieldValue.serverTimestamp(),
  });
  const resp = await db().collection(COL.responsibilities).where("occurrenceId", "==", occurrenceId).get();
  resp.docs.forEach((r) => writer.update(r.ref, { active: false }));
  await writer.close();

  await logActivity({
    groupId: o.groupId,
    actorId: uid,
    actorName: member.displayName,
    type: "event_completed",
    message: `${member.displayName} filed the report for ${o.title}`,
    occurrenceId,
    eventId: o.eventId,
  });
  await notify({
    userIds: await groupMemberIds(o.groupId),
    exclude: [uid],
    type: "event_completed",
    title: "Event completed",
    body: `${o.title}: ${completedTasks.length}/${tasks.size} tasks done, ${attended.size} attended. Share your feedback.`,
    route: `/occurrence/${occurrenceId}/report`,
    groupId: o.groupId,
    dedupeKey: `completed_${occurrenceId}`,
  });
  return { ok: true, completedTasks: completedTasks.length, unfinishedTasks: unfinishedTasks.length, attended: attended.size };
}

export async function loadReliability(groupId: string, windowDays: number, now = Date.now()) {
  const since = now - Math.max(windowDays, 56) * 86400000;
  const occ = await db()
    .collection(COL.occurrences)
    .where("groupId", "==", groupId)
    .where("startAt", ">=", Timestamp.fromMillis(since))
    .where("startAt", "<=", Timestamp.fromMillis(now))
    .get();
  const all: OccurrenceStat[] = occ.docs.map((d) => {
    const o = d.data();
    return {
      startAt: o.startAt.toMillis(),
      status: o.status,
      hadPrimary: !!o.primaryId || !!o.reassignedFrom,
      confirmedOnTime: o.confirmedOnTime ?? null,
      confirmedAt: o.confirmedAt ? o.confirmedAt.toMillis() : null,
      goingCount: o.goingCount ?? 0,
      attendedCount: o.attendedCount ?? 0,
      lastMinuteReplacements: o.lastMinuteReplacements ?? 0,
    };
  });
  const windowStart = now - windowDays * 86400000;
  const tasksCol = db().collection(COL.tasks).where("groupId", "==", groupId).where("completed", "==", false);
  const [outstanding, overdue] = await Promise.all([
    tasksCol.count().get(),
    tasksCol.where("dueAt", "<", Timestamp.fromMillis(now)).count().get(),
  ]);
  const result = computeReliability(
    all.filter((o) => o.startAt >= windowStart),
    { outstanding: outstanding.data().count, overdue: overdue.data().count },
    windowDays,
    now,
  );
  // Trend always uses the last 8 weeks regardless of window.
  result.trend = computeReliability(all, { outstanding: 0, overdue: 0 }, 56, now).trend;
  return result;
}

export async function getGroupReliability(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  await requireMember(groupId, uid);
  const days = [7, 30, 90, 365].includes(Number(data.days)) ? Number(data.days) : 30;
  return loadReliability(groupId, days);
}

/** Daily: refresh the 30-day reliability badge shown on group cards. */
export async function refreshReliabilityScores() {
  const groups = await db().collection(COL.groups).select().get();
  for (const g of groups.docs) {
    const r = await loadReliability(g.id, 30);
    await g.ref.update({ reliabilityScore: r.reliabilityScore, reliabilityUpdatedAt: FieldValue.serverTimestamp() });
  }
  return groups.size;
}
