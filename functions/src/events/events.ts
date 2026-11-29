import { HttpsError } from "firebase-functions/v2/https";
import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { id, isAdminRole, oneOf, requireMember, str } from "../core/guards";
import { groupMemberIds, logActivity, notify } from "../notifications/notify";
import { CandidateInterval, ConflictInfo, readConflicts, throwConflict, touchSchedulingLock } from "../scheduling/conflicts";
import { expandOccurrences, occurrenceIdFor, OccurrenceSlot, Recurrence } from "../scheduling/time";
import {
  CREATE_LIMIT,
  HORIZON_DAYS,
  initialStatus,
  OccurrenceBase,
  occurrenceDoc,
  parseEventInput,
  People,
  resolvePeople,
  respRef,
  UPDATE_LIMIT,
  validateTimes,
  writeResponsibilities,
  confirmationDeadline,
  freshRescue,
  EventInput,
} from "./model";

function recurrenceToFirestore(r: Recurrence) {
  return {
    freq: r.freq,
    interval: r.interval ?? 1,
    byWeekday: r.byWeekday ?? [],
    until: r.until ? Timestamp.fromDate(r.until) : null,
    count: r.count ?? null,
  };
}

export function recurrenceFromFirestore(r: Record<string, unknown> | undefined): Recurrence {
  if (!r) return { freq: "none" };
  return {
    freq: (r.freq as Recurrence["freq"]) ?? "none",
    interval: (r.interval as number) ?? 1,
    byWeekday: (r.byWeekday as number[]) ?? [],
    until: r.until ? (r.until as FirebaseFirestore.Timestamp).toDate() : null,
    count: (r.count as number) ?? null,
  };
}

async function checkPeople(
  tx: FirebaseFirestore.Transaction,
  people: People,
  slots: OccurrenceSlot[],
  occIdOf: (s: OccurrenceSlot) => string,
  ignore: Set<string>,
): Promise<void> {
  const candidates: CandidateInterval[] = slots.map((s) => ({ start: s.start, end: s.end, occurrenceId: occIdOf(s) }));
  const checks: Array<[string, string]> = [];
  if (people.primaryId) checks.push([people.primaryId, people.primaryName ?? "This member"]);
  if (people.backupId) checks.push([people.backupId, people.backupName ?? "The backup"]);
  for (const [uid, name] of checks) {
    const conflicts: ConflictInfo[] = await readConflicts(tx, uid, candidates, ignore);
    if (conflicts.length) throwConflict(conflicts, name);
  }
}

function touchPeople(tx: FirebaseFirestore.Transaction, people: People) {
  if (people.primaryId) touchSchedulingLock(tx, people.primaryId);
  if (people.backupId) touchSchedulingLock(tx, people.backupId);
}

/** Shared by the createEvent callable and availability finalisation. */
export async function createEventCore(uid: string, input: EventInput) {
  validateTimes(input.start, input.end, input.recurrence);
  if (input.start.getTime() < Date.now() - 86400000) throw new HttpsError("invalid-argument", "Events cannot start in the past.");
  const member = await requireMember(input.groupId, uid);
  const eventRef = db().collection(COL.events).doc();
  const horizon = new Date(Math.max(input.start.getTime(), Date.now()) + HORIZON_DAYS * 86400000);
  const slots = expandOccurrences(input.start, input.end, input.timezone, input.recurrence, input.start, horizon, CREATE_LIMIT);
  if (slots.length === 0) throw new HttpsError("invalid-argument", "The repeat rule produces no occurrences.");
  const horizonEnd = slots.length >= CREATE_LIMIT ? new Date(slots[slots.length - 1].originalStart.getTime() + 1) : horizon;
  const occId = (s: OccurrenceSlot) => occurrenceIdFor(eventRef.id, s.originalStart);

  const result = await db().runTransaction(async (tx) => {
    const group = await tx.get(db().collection(COL.groups).doc(input.groupId));
    if (!group.exists) throw new HttpsError("not-found", "Group not found.");
    const settings = (group.get("settings") ?? {}) as { confirmationLeadHours?: number; membersCanCreateEvents?: boolean };
    if (settings.membersCanCreateEvents === false && !isAdminRole(member.role)) {
      throw new HttpsError("permission-denied", "Only administrators can create events in this group.");
    }
    const people = await resolvePeople(tx, input.groupId, input.primaryId, input.backupId);
    await checkPeople(tx, people, slots, occId, new Set());
    // ---- writes ----
    touchPeople(tx, people);
    const leadHours = settings.confirmationLeadHours ?? 24;
    const groupName = group.get("name") as string;
    tx.set(eventRef, {
      groupId: input.groupId,
      groupName,
      title: input.title,
      description: input.description,
      location: input.location,
      startAt: Timestamp.fromDate(input.start),
      endAt: Timestamp.fromDate(input.end),
      timezone: input.timezone,
      recurrence: recurrenceToFirestore(input.recurrence),
      ...people,
      reminderMinutes: input.reminderMinutes,
      status: "active",
      createdBy: uid,
      createdByName: member.displayName,
      horizonEnd: Timestamp.fromDate(horizonEnd),
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    const base: OccurrenceBase = {
      eventId: eventRef.id,
      groupId: input.groupId,
      groupName,
      title: input.title,
      description: input.description,
      location: input.location,
      timezone: input.timezone,
      isRecurring: input.recurrence.freq !== "none",
      reminderMinutes: input.reminderMinutes,
      createdBy: uid,
    };
    const status = initialStatus(people.primaryId, uid);
    for (const s of slots) {
      const oid = occId(s);
      tx.set(db().collection(COL.occurrences).doc(oid), occurrenceDoc(base, s, people, status, leadHours, uid));
      writeResponsibilities(tx, oid, people, base, s.start, s.end, status);
    }
    return { people, groupName };
  });

  const firstOcc = occId(slots[0]);
  await logActivity({
    groupId: input.groupId,
    actorId: uid,
    actorName: member.displayName,
    type: "event_created",
    message: `${member.displayName} scheduled ${input.title}`,
    eventId: eventRef.id,
    occurrenceId: firstOcc,
  });
  const p = result.people;
  if (p.primaryId && p.primaryId !== uid) {
    await notify({
      userIds: [p.primaryId],
      type: "responsibility_assigned",
      title: "You're responsible for an event",
      body: `${member.displayName} made you the lead for "${input.title}" (${result.groupName}). Please confirm.`,
      route: `/occurrence/${firstOcc}`,
      groupId: input.groupId,
      dedupeKey: `assigned_${firstOcc}_primary_${p.primaryId}`,
    });
  }
  if (p.backupId && p.backupId !== uid) {
    await notify({
      userIds: [p.backupId],
      type: "responsibility_assigned",
      title: "You're a backup",
      body: `You are the designated backup for "${input.title}" (${result.groupName}).`,
      route: `/occurrence/${firstOcc}`,
      groupId: input.groupId,
      dedupeKey: `assigned_${firstOcc}_backup_${p.backupId}`,
    });
  }
  await notify({
    userIds: await groupMemberIds(input.groupId),
    exclude: [uid, p.primaryId ?? "", p.backupId ?? ""],
    type: "event_invitation",
    title: `New event in ${result.groupName}`,
    body: `${input.title} — tap to RSVP.`,
    route: `/occurrence/${firstOcc}`,
    groupId: input.groupId,
    dedupeKey: `invite_${firstOcc}`,
  });
  return { eventId: eventRef.id, occurrenceId: firstOcc, occurrenceCount: slots.length };
}

export async function createEvent(uid: string, data: Record<string, unknown>) {
  const input = parseEventInput(data) as EventInput;
  if (!input.groupId) throw new HttpsError("invalid-argument", "groupId is required.");
  return createEventCore(uid, input);
}

async function requireEventEditor(groupId: string, uid: string, createdBy: string) {
  const m = await requireMember(groupId, uid);
  if (!isAdminRole(m.role) && createdBy !== uid) throw new HttpsError("permission-denied", "Only the organiser or an administrator can change this event.");
  return m;
}

/**
 * scope = "occurrence": edits a single occurrence (becomes an exception).
 * scope = "series": edits the series; all future, non-exception, upcoming occurrences are regenerated.
 */
export async function updateEvent(uid: string, data: Record<string, unknown>) {
  const scope = oneOf(data.scope, "scope", ["occurrence", "series"] as const, "occurrence");
  const changes = parseEventInput((data.changes ?? {}) as Record<string, unknown>, true);
  delete changes.groupId;
  if (scope === "occurrence") return updateOccurrence(uid, id(data.occurrenceId, "occurrenceId"), changes);
  return updateSeries(uid, id(data.eventId, "eventId"), changes);
}

async function updateOccurrence(uid: string, occurrenceId: string, changes: Partial<EventInput>) {
  const occRef = db().collection(COL.occurrences).doc(occurrenceId);
  const pre = await occRef.get();
  if (!pre.exists) throw new HttpsError("not-found", "Event not found.");
  const actor = await requireEventEditor(pre.get("groupId"), uid, pre.get("createdBy"));
  const res = await db().runTransaction(async (tx) => {
    const occ = await tx.get(occRef);
    const o = occ.data()!;
    if (o.status !== "upcoming") throw new HttpsError("failed-precondition", "Only upcoming events can be edited.");
    const start = changes.start ?? (o.startAt as FirebaseFirestore.Timestamp).toDate();
    const end = changes.end ?? (o.endAt as FirebaseFirestore.Timestamp).toDate();
    validateTimes(start, end, { freq: "none" });
    const primaryId = changes.primaryId !== undefined ? changes.primaryId : (o.primaryId as string | null);
    const backupId = changes.backupId !== undefined ? changes.backupId : (o.backupId as string | null);
    const people = await resolvePeople(tx, o.groupId, primaryId, backupId);
    const timeChanged = start.getTime() !== o.startAt.toMillis() || end.getTime() !== o.endAt.toMillis();
    const primaryChanged = people.primaryId !== o.primaryId;
    const group = await tx.get(db().collection(COL.groups).doc(o.groupId));
    const lead = (group.get("settings.confirmationLeadHours") as number) ?? 24;
    if (timeChanged || primaryChanged || people.backupId !== o.backupId) {
      await checkPeople(tx, people, [{ start, end, originalStart: start }], () => occurrenceId, new Set([occurrenceId]));
    }
    touchPeople(tx, people);
    const upd: Record<string, unknown> = {
      ...people,
      startAt: Timestamp.fromDate(start),
      endAt: Timestamp.fromDate(end),
      isException: true,
      updatedAt: FieldValue.serverTimestamp(),
    };
    if (changes.title !== undefined) upd.title = changes.title;
    if (changes.description !== undefined) upd.description = changes.description;
    if (changes.location !== undefined) upd.location = changes.location;
    if (changes.reminderMinutes !== undefined) {
      upd.reminderMinutes = changes.reminderMinutes;
      upd.remindersSent = [];
    }
    let status = o.responsibilityStatus as string;
    if (timeChanged || primaryChanged) {
      status = initialStatus(people.primaryId, uid);
      upd.responsibilityStatus = status;
      upd.confirmationDeadline = Timestamp.fromDate(confirmationDeadline(start, lead));
      upd.confirmedAt = status === "confirmed" ? FieldValue.serverTimestamp() : null;
      upd.confirmedOnTime = status === "confirmed" ? true : null;
      upd.rescue = freshRescue();
      if (timeChanged) upd.remindersSent = [];
    }
    tx.update(occRef, upd);
    const base = { eventId: o.eventId, groupId: o.groupId, groupName: o.groupName, title: (upd.title as string) ?? o.title, location: (upd.location as string) ?? o.location };
    writeResponsibilities(tx, occurrenceId, people, base, start, end, status);
    return { o, people, primaryChanged, title: base.title };
  });
  await notify({
    userIds: [res.people.primaryId, res.people.backupId, ...(await goingUserIds(occurrenceId))],
    exclude: [uid],
    type: res.primaryChanged && res.people.primaryId ? "responsibility_assigned" : "event_updated",
    title: res.primaryChanged ? "Responsibility updated" : "Event updated",
    body: `${actor.displayName} updated "${res.title}".`,
    route: `/occurrence/${occurrenceId}`,
    groupId: res.o.groupId,
  });
  return { ok: true };
}

async function goingUserIds(occurrenceId: string): Promise<string[]> {
  const snap = await db().collection(COL.attendance).where("occurrenceId", "==", occurrenceId).where("rsvp", "in", ["going", "maybe"]).get();
  return snap.docs.map((d) => d.get("userId") as string);
}

async function updateSeries(uid: string, eventId: string, changes: Partial<EventInput>) {
  const eventRef = db().collection(COL.events).doc(eventId);
  const pre = await eventRef.get();
  if (!pre.exists) throw new HttpsError("not-found", "Event not found.");
  const actor = await requireEventEditor(pre.get("groupId"), uid, pre.get("createdBy"));
  const now = new Date();
  const result = await db().runTransaction(async (tx) => {
    const ev = await tx.get(eventRef);
    const e = ev.data()!;
    if (e.status !== "active") throw new HttpsError("failed-precondition", "This event series was cancelled.");
    const start = changes.start ?? e.startAt.toDate();
    const end = changes.end ?? e.endAt.toDate();
    const recurrence = changes.recurrence ?? recurrenceFromFirestore(e.recurrence);
    const timezone = changes.timezone ?? e.timezone;
    validateTimes(start, end, recurrence);
    const people = await resolvePeople(
      tx,
      e.groupId,
      changes.primaryId !== undefined ? changes.primaryId : e.primaryId,
      changes.backupId !== undefined ? changes.backupId : e.backupId,
    );
    const group = await tx.get(db().collection(COL.groups).doc(e.groupId));
    const lead = (group.get("settings.confirmationLeadHours") as number) ?? 24;
    const existingSnap = await tx.get(
      db().collection(COL.occurrences).where("eventId", "==", eventId).where("status", "==", "upcoming").where("startAt", ">=", Timestamp.fromDate(now)),
    );
    const existing = new Map(existingSnap.docs.map((d) => [d.id, d]));
    const horizon = new Date(now.getTime() + HORIZON_DAYS * 86400000);
    const slots = expandOccurrences(start, end, timezone, recurrence, now, horizon, UPDATE_LIMIT).filter((s) => s.start.getTime() >= now.getTime());
    const occId = (s: OccurrenceSlot) => occurrenceIdFor(eventId, s.originalStart);
    const regenerated = slots.filter((s) => !existing.get(occId(s))?.get("isException"));
    await checkPeople(tx, people, regenerated, occId, new Set(existing.keys()));
    // ---- writes ----
    touchPeople(tx, people);
    const title = changes.title ?? e.title;
    const description = changes.description ?? e.description;
    const location = changes.location ?? e.location;
    const reminderMinutes = changes.reminderMinutes ?? e.reminderMinutes;
    const horizonEnd = slots.length >= UPDATE_LIMIT ? new Date(slots[slots.length - 1].originalStart.getTime() + 1) : horizon;
    tx.update(eventRef, {
      title,
      description,
      location,
      startAt: Timestamp.fromDate(start),
      endAt: Timestamp.fromDate(end),
      timezone,
      recurrence: recurrenceToFirestore(recurrence),
      ...people,
      reminderMinutes,
      horizonEnd: Timestamp.fromDate(horizonEnd),
      updatedAt: FieldValue.serverTimestamp(),
    });
    const base: OccurrenceBase = {
      eventId,
      groupId: e.groupId,
      groupName: e.groupName,
      title,
      description,
      location,
      timezone,
      isRecurring: recurrence.freq !== "none",
      reminderMinutes,
      createdBy: e.createdBy,
    };
    const keep = new Set<string>();
    for (const s of slots) {
      const oid = occId(s);
      keep.add(oid);
      const prev = existing.get(oid);
      if (prev?.get("isException")) continue;
      const ref = db().collection(COL.occurrences).doc(oid);
      if (prev && prev.get("primaryId") === people.primaryId && prev.get("startAt").toMillis() === s.start.getTime()) {
        const status = prev.get("responsibilityStatus") as string;
        tx.update(ref, {
          ...base,
          ...people,
          startAt: Timestamp.fromDate(s.start),
          endAt: Timestamp.fromDate(s.end),
          updatedAt: FieldValue.serverTimestamp(),
        });
        writeResponsibilities(tx, oid, people, base, s.start, s.end, status);
      } else {
        const status = initialStatus(people.primaryId, uid);
        const doc = occurrenceDoc(base, s, people, status, lead, uid);
        if (prev) {
          // Keep counters for an existing occurrence whose time/lead changed.
          for (const k of ["taskCount", "completedTaskCount", "goingCount", "maybeCount", "declinedCount", "createdAt"]) delete doc[k];
          tx.update(ref, doc);
        } else {
          tx.set(ref, doc);
        }
        writeResponsibilities(tx, oid, people, base, s.start, s.end, status);
      }
    }
    let removed = 0;
    for (const [oid, d] of existing) {
      if (keep.has(oid) || d.get("isException")) continue;
      tx.delete(d.ref);
      tx.delete(respRef(oid, "primary"));
      tx.delete(respRef(oid, "backup"));
      removed++;
    }
    return { e, people, title, count: slots.length, removed, first: slots[0] ? occId(slots[0]) : null };
  });
  await logActivity({
    groupId: result.e.groupId,
    actorId: uid,
    actorName: actor.displayName,
    type: "event_updated",
    message: `${actor.displayName} updated the series ${result.title}`,
    eventId,
  });
  await notify({
    userIds: await groupMemberIds(result.e.groupId),
    exclude: [uid],
    type: "event_updated",
    title: "Event series updated",
    body: `${actor.displayName} updated "${result.title}".`,
    route: result.first ? `/occurrence/${result.first}` : `/groups/${result.e.groupId}`,
    groupId: result.e.groupId,
  });
  return { ok: true, occurrenceCount: result.count, removed: result.removed };
}

export async function cancelEvent(uid: string, data: Record<string, unknown>) {
  const scope = oneOf(data.scope, "scope", ["occurrence", "series"] as const, "occurrence");
  const reason = str(data.reason, "Reason", { optional: true, max: 300 });
  if (scope === "occurrence") {
    const occurrenceId = id(data.occurrenceId, "occurrenceId");
    const occRef = db().collection(COL.occurrences).doc(occurrenceId);
    const pre = await occRef.get();
    if (!pre.exists) throw new HttpsError("not-found", "Event not found.");
    const actor = await requireEventEditor(pre.get("groupId"), uid, pre.get("createdBy"));
    await db().runTransaction(async (tx) => {
      const o = await tx.get(occRef);
      if (o.get("status") !== "upcoming") throw new HttpsError("failed-precondition", "Only upcoming events can be cancelled.");
      tx.update(occRef, { status: "cancelled", cancelReason: reason, cancelledAt: FieldValue.serverTimestamp(), cancelledBy: uid, updatedAt: FieldValue.serverTimestamp() });
      tx.delete(respRef(occurrenceId, "primary"));
      tx.delete(respRef(occurrenceId, "backup"));
    });
    await logActivity({ groupId: pre.get("groupId"), actorId: uid, actorName: actor.displayName, type: "event_cancelled", message: `${actor.displayName} cancelled ${pre.get("title")}`, occurrenceId, eventId: pre.get("eventId") });
    await notify({
      userIds: await groupMemberIds(pre.get("groupId")),
      exclude: [uid],
      type: "event_cancelled",
      title: "Event cancelled",
      body: `"${pre.get("title")}" was cancelled${reason ? `: ${reason}` : "."}`,
      route: `/occurrence/${occurrenceId}`,
      groupId: pre.get("groupId"),
      dedupeKey: `cancel_${occurrenceId}`,
    });
    return { ok: true };
  }
  const eventId = id(data.eventId, "eventId");
  const eventRef = db().collection(COL.events).doc(eventId);
  const ev = await eventRef.get();
  if (!ev.exists) throw new HttpsError("not-found", "Event not found.");
  const actor = await requireEventEditor(ev.get("groupId"), uid, ev.get("createdBy"));
  const future = await db().collection(COL.occurrences).where("eventId", "==", eventId).where("status", "==", "upcoming").get();
  const writer = db().bulkWriter();
  writer.update(eventRef, { status: "cancelled", cancelReason: reason, updatedAt: FieldValue.serverTimestamp() });
  for (const d of future.docs) {
    writer.update(d.ref, { status: "cancelled", cancelReason: reason, cancelledAt: FieldValue.serverTimestamp(), cancelledBy: uid, updatedAt: FieldValue.serverTimestamp() });
    writer.delete(respRef(d.id, "primary"));
    writer.delete(respRef(d.id, "backup"));
  }
  await writer.close();
  await logActivity({ groupId: ev.get("groupId"), actorId: uid, actorName: actor.displayName, type: "event_cancelled", message: `${actor.displayName} cancelled the series ${ev.get("title")}`, eventId });
  await notify({
    userIds: await groupMemberIds(ev.get("groupId")),
    exclude: [uid],
    type: "event_cancelled",
    title: "Event series cancelled",
    body: `All upcoming "${ev.get("title")}" events were cancelled${reason ? `: ${reason}` : "."}`,
    route: `/groups/${ev.get("groupId")}`,
    groupId: ev.get("groupId"),
  });
  return { ok: true, cancelled: future.size };
}

export async function deleteEvent(uid: string, data: Record<string, unknown>) {
  const eventId = id(data.eventId, "eventId");
  const eventRef = db().collection(COL.events).doc(eventId);
  const ev = await eventRef.get();
  if (!ev.exists) throw new HttpsError("not-found", "Event not found.");
  const m = await requireMember(ev.get("groupId"), uid);
  if (!isAdminRole(m.role) && ev.get("createdBy") !== uid) throw new HttpsError("permission-denied", "Only the organiser or an administrator can delete this event.");
  const writer = db().bulkWriter();
  for (const col of [COL.occurrences, COL.responsibilities, COL.tasks, COL.attendance, COL.handovers, COL.reports, COL.feedback]) {
    const snap = await db().collection(col).where("eventId", "==", eventId).get();
    snap.docs.forEach((d) => writer.delete(d.ref));
  }
  writer.delete(eventRef);
  await writer.close();
  await logActivity({ groupId: ev.get("groupId"), actorId: uid, actorName: m.displayName, type: "event_deleted", message: `${m.displayName} deleted ${ev.get("title")}` });
  return { ok: true };
}

/**
 * Daily job: extend recurring series so there are always ~6 months of occurrences.
 * If a person has a conflict on a newly generated occurrence they are left off it
 * and the occurrence is flagged "replacement_needed" instead of blocking the series.
 */
export async function extendRecurringSeries(now = new Date()) {
  const threshold = Timestamp.fromMillis(now.getTime() + (HORIZON_DAYS - 30) * 86400000);
  const snap = await db().collection(COL.events).where("status", "==", "active").where("horizonEnd", "<", threshold).limit(200).get();
  let created = 0;
  for (const ev of snap.docs) {
    const e = ev.data();
    const recurrence = recurrenceFromFirestore(e.recurrence);
    if (recurrence.freq === "none") continue;
    const from = (e.horizonEnd as FirebaseFirestore.Timestamp).toDate();
    const to = new Date(now.getTime() + HORIZON_DAYS * 86400000);
    const slots = expandOccurrences(e.startAt.toDate(), e.endAt.toDate(), e.timezone, recurrence, from, to, 60).filter((s) => s.originalStart.getTime() >= from.getTime());
    const newHorizon = slots.length >= 60 ? new Date(slots[slots.length - 1].originalStart.getTime() + 1) : to;
    if (slots.length === 0) {
      await ev.ref.update({ horizonEnd: Timestamp.fromDate(newHorizon) });
      continue;
    }
    const occId = (s: OccurrenceSlot) => occurrenceIdFor(ev.id, s.originalStart);
    await db().runTransaction(async (tx) => {
      const group = await tx.get(db().collection(COL.groups).doc(e.groupId));
      const lead = (group.get("settings.confirmationLeadHours") as number) ?? 24;
      const people: People = { primaryId: e.primaryId ?? null, primaryName: e.primaryName ?? null, backupId: e.backupId ?? null, backupName: e.backupName ?? null };
      const cands = slots.map((s) => ({ start: s.start, end: s.end, occurrenceId: occId(s) }));
      const pConf = people.primaryId ? await readConflicts(tx, people.primaryId, cands) : [];
      const bConf = people.backupId ? await readConflicts(tx, people.backupId, cands) : [];
      const clashP = new Set(pConf.map((c) => c.candidateStart));
      const clashB = new Set(bConf.map((c) => c.candidateStart));
      touchPeople(tx, people);
      const base: OccurrenceBase = {
        eventId: ev.id,
        groupId: e.groupId,
        groupName: e.groupName,
        title: e.title,
        description: e.description,
        location: e.location,
        timezone: e.timezone,
        isRecurring: true,
        reminderMinutes: e.reminderMinutes ?? [],
        createdBy: e.createdBy,
      };
      for (const s of slots) {
        const p: People = {
          primaryId: clashP.has(s.start.getTime()) ? null : people.primaryId,
          primaryName: clashP.has(s.start.getTime()) ? null : people.primaryName,
          backupId: clashB.has(s.start.getTime()) ? null : people.backupId,
          backupName: clashB.has(s.start.getTime()) ? null : people.backupName,
        };
        const status = p.primaryId ? "awaiting_confirmation" : "replacement_needed";
        const oid = occId(s);
        tx.set(db().collection(COL.occurrences).doc(oid), occurrenceDoc(base, s, p, status, lead, ""));
        writeResponsibilities(tx, oid, p, base, s.start, s.end, status);
      }
      tx.update(ev.ref, { horizonEnd: Timestamp.fromDate(newHorizon) });
    });
    created += slots.length;
  }
  return created;
}
