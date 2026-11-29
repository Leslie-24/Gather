import { HttpsError } from "firebase-functions/v2/https";
import { COL, db, FieldValue, Timestamp } from "../core/admin";
import { date, id, isAdminRole, optId, requireMember, str } from "../core/guards";
import { groupMemberIds, notify } from "../notifications/notify";
import { createEventCore } from "../events/events";
import { Interval } from "../scheduling/time";
import { evaluateSlots, MemberInput, rankSlots, suggestTimes, WeeklyAvailability, Answer } from "./algorithm";

async function busyFor(userId: string, from: Date, to: Date): Promise<Interval[]> {
  const [resp, att] = await Promise.all([
    db().collection(COL.responsibilities).where("userId", "==", userId).where("active", "==", true).where("endAt", ">", Timestamp.fromDate(from)).get(),
    db().collection(COL.attendance).where("userId", "==", userId).where("rsvp", "==", "going").where("endAt", ">", Timestamp.fromDate(from)).get(),
  ]);
  const out: Interval[] = [];
  for (const d of [...resp.docs, ...att.docs]) {
    const s = d.get("startAt")?.toDate();
    const e = d.get("endAt")?.toDate();
    if (s && e && s.getTime() < to.getTime()) out.push({ start: s, end: e });
  }
  return out;
}

export async function recomputeProposal(proposalId: string) {
  const ref = db().collection(COL.proposals).doc(proposalId);
  const snap = await ref.get();
  if (!snap.exists) return null;
  const p = snap.data()!;
  if (p.status !== "open") return null;
  const slots: Interval[] = (p.slots ?? []).map((s: { start: FirebaseFirestore.Timestamp; end: FirebaseFirestore.Timestamp }) => ({ start: s.start.toDate(), end: s.end.toDate() }));
  const rangeStart: Date = p.rangeStart.toDate();
  const rangeEnd: Date = p.rangeEnd.toDate();
  const from = new Date(Math.min(rangeStart.getTime(), ...slots.map((s) => s.start.getTime())));
  const to = new Date(Math.max(rangeEnd.getTime(), ...slots.map((s) => s.end.getTime())));

  const memberSnap = await db().collection(COL.memberships).where("groupId", "==", p.groupId).limit(300).get();
  const responses = await db().collection(COL.proposalResponses).where("proposalId", "==", proposalId).get();
  const answers = new Map(responses.docs.map((d) => [d.get("userId") as string, (d.get("answers") ?? {}) as Record<string, Answer>]));
  const weeklyRefs = memberSnap.docs.map((m) => db().collection(COL.memberAvailability).doc(m.get("userId")));
  const weeklyDocs = weeklyRefs.length ? await db().getAll(...weeklyRefs) : [];
  const weekly = new Map(weeklyDocs.map((d) => [d.id, d.exists ? (d.data() as WeeklyAvailability) : null]));

  const members: MemberInput[] = await Promise.all(
    memberSnap.docs.map(async (m) => {
      const uid = m.get("userId") as string;
      return { userId: uid, name: m.get("displayName") as string, answers: answers.get(uid), weekly: weekly.get(uid) ?? null, busy: await busyFor(uid, from, to) };
    }),
  );
  const slotResults = evaluateSlots(slots, members);
  const ranked = rankSlots(slotResults);
  const suggestions = suggestTimes(rangeStart, rangeEnd, p.durationMinutes, p.timezone ?? "UTC", members, { max: 5 });
  const results = {
    totalMembers: members.length,
    responded: answers.size,
    slots: slotResults,
    bestSlotIndex: ranked[0]?.index ?? null,
    suggestions,
    memberNames: Object.fromEntries(members.map((m) => [m.userId, m.name])),
    computedAt: FieldValue.serverTimestamp(),
  };
  await ref.update({ results, responseCount: answers.size });
  return results;
}

export async function createProposal(uid: string, data: Record<string, unknown>) {
  const groupId = id(data.groupId, "groupId");
  const m = await requireMember(groupId, uid);
  const title = str(data.title, "Title", { min: 2, max: 120 });
  const description = str(data.description, "Description", { optional: true, max: 1000 });
  const durationMinutes = Math.min(720, Math.max(15, Math.floor(Number(data.durationMinutes ?? 60))));
  const timezone = typeof data.timezone === "string" ? data.timezone : "UTC";
  const rangeStart = date(data.rangeStart, "Range start")!;
  const rangeEnd = date(data.rangeEnd, "Range end")!;
  if (rangeEnd.getTime() <= rangeStart.getTime()) throw new HttpsError("invalid-argument", "The date range must end after it starts.");
  if (rangeEnd.getTime() - rangeStart.getTime() > 31 * 86400000) throw new HttpsError("invalid-argument", "The search range can be at most 31 days.");
  const rawSlots = Array.isArray(data.slots) ? (data.slots as Array<Record<string, unknown>>).slice(0, 20) : [];
  const slots = rawSlots.map((s, i) => {
    const start = date(s.start, `Slot ${i + 1} start`)!;
    const end = new Date(start.getTime() + durationMinutes * 60000);
    return { start: Timestamp.fromDate(start), end: Timestamp.fromDate(end) };
  });
  const deadline = date(data.deadline, "Response deadline", true);
  const ref = db().collection(COL.proposals).doc();
  await ref.set({
    groupId,
    groupName: m.groupName,
    title,
    description,
    durationMinutes,
    timezone,
    rangeStart: Timestamp.fromDate(rangeStart),
    rangeEnd: Timestamp.fromDate(rangeEnd),
    slots,
    deadline: deadline ? Timestamp.fromDate(deadline) : null,
    status: "open",
    createdBy: uid,
    createdByName: m.displayName,
    responseCount: 0,
    results: null,
    finalSlot: null,
    eventId: null,
    createdAt: FieldValue.serverTimestamp(),
  });
  await recomputeProposal(ref.id);
  await notify({
    userIds: await groupMemberIds(groupId),
    exclude: [uid],
    type: "availability_proposal",
    title: `When works for you? · ${m.groupName}`,
    body: `${m.displayName} is finding a time for "${title}". Share your availability.`,
    route: `/availability/${ref.id}`,
    groupId,
    dedupeKey: `proposal_${ref.id}`,
  });
  return { proposalId: ref.id };
}

export async function finalizeProposal(uid: string, data: Record<string, unknown>) {
  const proposalId = id(data.proposalId, "proposalId");
  const ref = db().collection(COL.proposals).doc(proposalId);
  const snap = await ref.get();
  if (!snap.exists) throw new HttpsError("not-found", "Proposal not found.");
  const p = snap.data()!;
  const m = await requireMember(p.groupId, uid);
  if (p.createdBy !== uid && !isAdminRole(m.role)) throw new HttpsError("permission-denied", "Only the organiser or an administrator can finalise.");
  if (p.status !== "open") throw new HttpsError("failed-precondition", "This proposal was already finalised.");
  let start: Date;
  if (data.slotIndex !== undefined && data.slotIndex !== null) {
    const s = p.slots?.[Number(data.slotIndex)];
    if (!s) throw new HttpsError("invalid-argument", "Unknown time option.");
    start = s.start.toDate();
  } else {
    start = date(data.start, "Start")!;
  }
  const end = new Date(start.getTime() + p.durationMinutes * 60000);
  const created = await createEventCore(uid, {
    groupId: p.groupId,
    title: p.title,
    description: p.description ?? "",
    location: str(data.location, "Location", { optional: true, max: 200 }),
    start,
    end,
    timezone: p.timezone ?? "UTC",
    recurrence: { freq: "none" },
    primaryId: optId(data.primaryId, "primaryId"),
    backupId: optId(data.backupId, "backupId"),
    reminderMinutes: [60, 1440],
  });
  await ref.update({
    status: "finalized",
    finalSlot: { start: Timestamp.fromDate(start), end: Timestamp.fromDate(end) },
    eventId: created.eventId,
    occurrenceId: created.occurrenceId,
    finalizedAt: FieldValue.serverTimestamp(),
    finalizedBy: uid,
  });
  await notify({
    userIds: await groupMemberIds(p.groupId),
    exclude: [uid],
    type: "availability_result",
    title: "Time confirmed",
    body: `"${p.title}" is set for ${start.toLocaleString("en-US", { timeZone: p.timezone ?? "UTC", weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" })}.`,
    route: `/occurrence/${created.occurrenceId}`,
    groupId: p.groupId,
    dedupeKey: `proposal_final_${proposalId}`,
  });
  return created;
}
