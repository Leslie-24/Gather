import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { groupMemberIds, notify } from "../notifications/notify";

/* ------------------------------- Tasks ------------------------------- */

export async function recountTasks(occurrenceId: string) {
  const base = db().collection(COL.tasks).where("occurrenceId", "==", occurrenceId);
  const [all, done] = await Promise.all([base.count().get(), base.where("completed", "==", true).count().get()]);
  const ref = db().collection(COL.occurrences).doc(occurrenceId);
  const occ = await ref.get();
  if (occ.exists) await ref.update({ taskCount: all.data().count, completedTaskCount: done.data().count });
}

export async function onTaskWritten(before: FirebaseFirestore.DocumentData | undefined, after: FirebaseFirestore.DocumentData | undefined, taskId: string) {
  const occurrenceId = (after ?? before)?.occurrenceId as string | undefined;
  if (occurrenceId) {
    const countChanged = !before || !after || before.completed !== after.completed;
    if (countChanged) await recountTasks(occurrenceId);
  }
  if (after && after.assigneeId && after.assigneeId !== before?.assigneeId && after.assigneeId !== after.updatedBy && !after.completed) {
    await notify({
      userIds: [after.assigneeId],
      type: "task_assigned",
      title: "New task for you",
      body: `${after.title}${after.eventTitle ? ` · ${after.eventTitle}` : ""}`,
      route: `/occurrence/${after.occurrenceId}`,
      groupId: after.groupId,
      dedupeKey: `task_assigned_${taskId}_${after.assigneeId}`,
    });
  }
}

/** Scheduled every 15 minutes: due-soon and overdue task alerts, each sent once. */
export async function runTaskDeadlineMonitor(now = Date.now()) {
  const snap = await db()
    .collection(COL.tasks)
    .where("completed", "==", false)
    .where("dueAt", "<=", Timestamp.fromMillis(now + 2 * 3600000))
    .where("dueAt", ">=", Timestamp.fromMillis(now - 3 * 86400000))
    .limit(500)
    .get();
  let sent = 0;
  for (const d of snap.docs) {
    const t = d.data();
    if (!t.assigneeId) continue;
    const due = t.dueAt.toMillis();
    if (due > now && !t.dueSoonNotified) {
      await d.ref.update({ dueSoonNotified: true });
      sent += await notify({ userIds: [t.assigneeId], type: "task_due_soon", title: "Task due soon", body: `"${t.title}" is due within 2 hours.`, route: `/occurrence/${t.occurrenceId}`, groupId: t.groupId, dedupeKey: `task_due_${d.id}_${due}` });
    } else if (due <= now && !t.overdueNotified) {
      await d.ref.update({ overdueNotified: true, dueSoonNotified: true });
      sent += await notify({ userIds: [t.assigneeId], type: "task_overdue", title: "Task overdue", body: `"${t.title}" is past its deadline.`, route: `/occurrence/${t.occurrenceId}`, groupId: t.groupId, dedupeKey: `task_overdue_${d.id}_${due}` });
    }
  }
  return sent;
}

/* ----------------------------- Attendance ----------------------------- */

export async function onAttendanceWritten(before: FirebaseFirestore.DocumentData | undefined, after: FirebaseFirestore.DocumentData | undefined, ref: FirebaseFirestore.DocumentReference) {
  const occurrenceId = (after ?? before)?.occurrenceId as string | undefined;
  if (!occurrenceId) return;
  const occRef = db().collection(COL.occurrences).doc(occurrenceId);
  const occ = await occRef.get();
  if (!occ.exists) return;
  const o = occ.data()!;
  // Enrich client-written RSVPs with server-trusted denormalised fields.
  if (after) {
    const want = {
      eventId: o.eventId,
      groupName: o.groupName,
      title: o.title,
      location: o.location ?? "",
      startAt: o.startAt,
      endAt: o.endAt,
    };
    const stale =
      after.eventId !== want.eventId ||
      after.title !== want.title ||
      after.location !== want.location ||
      after.groupName !== want.groupName ||
      !after.startAt ||
      after.startAt.toMillis() !== want.startAt.toMillis() ||
      after.endAt.toMillis?.() !== want.endAt.toMillis();
    if (stale) await ref.set(want, { merge: true });
  }
  if (before?.rsvp !== after?.rsvp) {
    const base = db().collection(COL.attendance).where("occurrenceId", "==", occurrenceId);
    const [g, m, d] = await Promise.all([
      base.where("rsvp", "==", "going").count().get(),
      base.where("rsvp", "==", "maybe").count().get(),
      base.where("rsvp", "==", "declined").count().get(),
    ]);
    await occRef.update({ goingCount: g.data().count, maybeCount: m.data().count, declinedCount: d.data().count });
  }
}

/** Propagate occurrence changes to denormalised RSVP rows (agenda stays in sync). */
export async function onOccurrenceUpdated(occurrenceId: string, before: FirebaseFirestore.DocumentData, after: FirebaseFirestore.DocumentData) {
  const changed =
    before.title !== after.title ||
    before.location !== after.location ||
    before.startAt?.toMillis() !== after.startAt?.toMillis() ||
    before.endAt?.toMillis() !== after.endAt?.toMillis() ||
    before.groupName !== after.groupName;
  if (!changed) return;
  const att = await db().collection(COL.attendance).where("occurrenceId", "==", occurrenceId).get();
  const writer = db().bulkWriter();
  att.docs.forEach((d) => writer.set(d.ref, { title: after.title, location: after.location ?? "", startAt: after.startAt, endAt: after.endAt, groupName: after.groupName }, { merge: true }));
  const tasks = await db().collection(COL.tasks).where("occurrenceId", "==", occurrenceId).get();
  tasks.docs.forEach((d) => writer.set(d.ref, { eventTitle: after.title, eventStartAt: after.startAt }, { merge: true }));
  await writer.close();
}

/* ---------------------------- Announcements ---------------------------- */

export async function onAnnouncementCreated(id: string, a: FirebaseFirestore.DocumentData) {
  const targets: string[] = a.audience === "selected" && Array.isArray(a.targetUserIds) && a.targetUserIds.length ? a.targetUserIds : await groupMemberIds(a.groupId);
  await db().collection(COL.announcements).doc(id).update({ targetCount: targets.filter((t) => t !== a.authorId).length });
  await notify({
    userIds: targets,
    exclude: [a.authorId],
    type: "announcement",
    title: `${a.groupName}: ${a.title}`,
    body: a.requireAck ? `${String(a.body).slice(0, 120)} — acknowledgment requested` : String(a.body).slice(0, 140),
    route: `/announcement/${id}`,
    groupId: a.groupId,
    dedupeKey: `announcement_${id}`,
  });
}

export async function recountReceipts(announcementId: string) {
  const base = db().collection(COL.receipts).where("announcementId", "==", announcementId);
  const [seen, ack] = await Promise.all([base.where("seen", "==", true).count().get(), base.where("acknowledged", "==", true).count().get()]);
  const ref = db().collection(COL.announcements).doc(announcementId);
  if ((await ref.get()).exists) await ref.update({ seenCount: seen.data().count, ackCount: ack.data().count });
}

/** Hourly: remind targets who have not acknowledged after 24h (once per announcement). */
export async function runAckReminders(now = Date.now()) {
  const snap = await db()
    .collection(COL.announcements)
    .where("requireAck", "==", true)
    .where("ackReminderSent", "==", false)
    .where("createdAt", "<=", Timestamp.fromMillis(now - 24 * 3600000))
    .limit(100)
    .get();
  for (const d of snap.docs) {
    const a = d.data();
    await d.ref.update({ ackReminderSent: true });
    const targets: string[] = a.audience === "selected" && a.targetUserIds?.length ? a.targetUserIds : await groupMemberIds(a.groupId);
    const receipts = await db().collection(COL.receipts).where("announcementId", "==", d.id).where("acknowledged", "==", true).get();
    const acked = new Set(receipts.docs.map((r) => r.get("userId") as string));
    await notify({
      userIds: targets.filter((t) => !acked.has(t)),
      exclude: [a.authorId],
      type: "ack_reminder",
      title: "Acknowledgment needed",
      body: `Please acknowledge "${a.title}" from ${a.groupName}.`,
      route: `/announcement/${d.id}`,
      groupId: a.groupId,
      dedupeKey: `ackrem_${d.id}`,
    });
  }
  return snap.size;
}

/* ------------------------- Denormalisation sync ------------------------- */

export async function onGroupUpdated(groupId: string, before: FirebaseFirestore.DocumentData, after: FirebaseFirestore.DocumentData) {
  if (before.name === after.name && before.type === after.type) return;
  const writer = db().bulkWriter();
  const mem = await db().collection(COL.memberships).where("groupId", "==", groupId).get();
  mem.docs.forEach((d) => writer.update(d.ref, { groupName: after.name, groupType: after.type }));
  if (before.name !== after.name) {
    const occ = await db().collection(COL.occurrences).where("groupId", "==", groupId).where("status", "==", "upcoming").get();
    occ.docs.forEach((d) => writer.update(d.ref, { groupName: after.name }));
    const resp = await db().collection(COL.responsibilities).where("groupId", "==", groupId).where("active", "==", true).get();
    resp.docs.forEach((d) => writer.update(d.ref, { groupName: after.name }));
    const ev = await db().collection(COL.events).where("groupId", "==", groupId).get();
    ev.docs.forEach((d) => writer.update(d.ref, { groupName: after.name }));
  }
  await writer.close();
}

export async function onUserUpdated(userId: string, before: FirebaseFirestore.DocumentData | undefined, after: FirebaseFirestore.DocumentData) {
  if (before && before.displayName === after.displayName && before.photoUrl === after.photoUrl && before.email === after.email) return;
  const mem = await db().collection(COL.memberships).where("userId", "==", userId).get();
  const writer = db().bulkWriter();
  mem.docs.forEach((d) => writer.update(d.ref, { displayName: after.displayName ?? "Member", photoUrl: after.photoUrl ?? null, email: after.email ?? null }));
  await writer.close();
}

export { FieldValue };
