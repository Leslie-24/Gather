/**
 * Integration tests for the Cloud Functions business logic, run against the
 * Firestore emulator:  npm run test:emulator
 */
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || "demo-gather";
if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("Run with the Firestore emulator (npm run test:emulator).");

import { COL, db, Timestamp } from "../../src/core/admin";
import * as groups from "../../src/groups/groups";
import * as events from "../../src/events/events";
import * as resp from "../../src/responsibilities/responsibilities";
import * as reports from "../../src/reports/reports";
import * as availability from "../../src/availability/availability";
import * as triggers from "../../src/triggers/triggers";

const H = 3600000;
const DAY = 24 * H;

async function clearFirestore() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: "DELETE" });
  if (!res.ok) throw new Error("could not clear emulator");
}

async function user(uid: string, name: string) {
  await db().collection(COL.users).doc(uid).set({ displayName: name, email: `${uid}@example.com`, photoUrl: null, notificationPrefs: {} });
}

async function groupWith(owner: string, name: string, members: string[] = []) {
  const { groupId } = await groups.createGroup(owner, { name, type: "family" });
  if (members.length) {
    const { code } = await groups.createInviteCode(owner, { groupId });
    for (const m of members) await groups.joinGroupWithCode(m, { code });
  }
  return groupId;
}

/** Next Sunday (UTC) at the given hour, at least 3 days ahead. */
function sundayAt(hour: number, weeksAhead = 1) {
  const d = new Date(Date.now() + 3 * DAY);
  d.setUTCDate(d.getUTCDate() + ((7 - d.getUTCDay()) % 7) + (weeksAhead - 1) * 7);
  d.setUTCHours(hour, 0, 0, 0);
  return d.getTime();
}

function ev(groupId: string, title: string, start: number, hours: number, extra: Record<string, unknown> = {}) {
  return { groupId, title, startAt: start, endAt: start + hours * H, timezone: "UTC", reminderMinutes: [60], ...extra };
}

async function expectCode(p: Promise<unknown>, code: string, msg?: RegExp) {
  await expect(p).rejects.toMatchObject({ code });
  if (msg) await expect(p).rejects.toThrow(msg);
}

beforeEach(async () => {
  await clearFirestore();
  await user("elena", "Elena");
  await user("marcus", "Marcus");
  await user("sarah", "Sarah");
  await user("outsider", "Olly");
});

describe("groups & invitations", () => {
  it("creates a group with the creator as owner and lets people join by code", async () => {
    const gid = await groupWith("elena", "Rostov Family", ["marcus"]);
    const g = await db().collection(COL.groups).doc(gid).get();
    expect(g.get("memberCount")).toBe(2);
    const owner = await db().collection(COL.memberships).doc(`${gid}_elena`).get();
    expect(owner.get("role")).toBe("owner");
    const m = await db().collection(COL.memberships).doc(`${gid}_marcus`).get();
    expect(m.get("role")).toBe("member");
  });

  it("rejects invalid and expired codes and non-admin invites", async () => {
    const gid = await groupWith("elena", "Choir", ["marcus"]);
    await expectCode(groups.joinGroupWithCode("sarah", { code: "NOPE1234" }), "not-found");
    const { invitationId, code } = await groups.createInviteCode("elena", { groupId: gid });
    await db().collection(COL.invitations).doc(invitationId).update({ expiresAt: Timestamp.fromMillis(Date.now() - 1000) });
    await expectCode(groups.joinGroupWithCode("sarah", { code }), "deadline-exceeded");
    await expectCode(groups.createInviteCode("marcus", { groupId: gid }), "permission-denied");
  });

  it("enforces role permissions", async () => {
    const gid = await groupWith("elena", "Co-op", ["marcus", "sarah"]);
    await expectCode(groups.removeMember("marcus", { groupId: gid, userId: "sarah" }), "permission-denied");
    await groups.setMemberRole("elena", { groupId: gid, userId: "marcus", role: "admin" });
    await expectCode(groups.removeMember("marcus", { groupId: gid, userId: "elena" }), "permission-denied");
    await groups.removeMember("marcus", { groupId: gid, userId: "sarah" });
    expect((await db().collection(COL.memberships).doc(`${gid}_sarah`).get()).exists).toBe(false);
    await expectCode(groups.leaveGroup("elena", { groupId: gid }), "failed-precondition");
  });

  it("handles email invitations only for the addressed, verified user", async () => {
    const gid = await groupWith("elena", "Committee");
    const { invitationId } = await groups.inviteByEmail("elena", { groupId: gid, email: "sarah@example.com" });
    await expectCode(groups.respondToInvite("marcus", "marcus@example.com", true, { invitationId, accept: true }), "permission-denied");
    await expectCode(groups.respondToInvite("sarah", "sarah@example.com", false, { invitationId, accept: true }), "failed-precondition");
    const r = await groups.respondToInvite("sarah", "sarah@example.com", true, { invitationId, accept: true });
    expect(r.joined).toBe(true);
  });
});

describe("cross-group responsibility conflict detection", () => {
  it("blocks the spec example: family 10-12 and choir 11-13 for the same person", async () => {
    const family = await groupWith("elena", "Family");
    const choir = await groupWith("elena", "Sunday Choir");
    await events.createEvent("elena", ev(family, "Family meeting", sundayAt(10), 2, { primaryId: "elena" }));
    const p = events.createEvent("elena", ev(choir, "Choir rehearsal", sundayAt(11), 2, { primaryId: "elena" }));
    await expectCode(p, "failed-precondition", /Family meeting.*Family/);
    // back-to-back is fine
    await events.createEvent("elena", ev(choir, "Choir rehearsal", sundayAt(12), 2, { primaryId: "elena" }));
  });

  it("checks every occurrence of a recurring series", async () => {
    const family = await groupWith("elena", "Family");
    const choir = await groupWith("elena", "Choir");
    await events.createEvent("elena", ev(choir, "Concert", sundayAt(11, 3), 2, { primaryId: "elena" }));
    const p = events.createEvent("elena", ev(family, "Weekly brunch", sundayAt(10, 1), 2, { primaryId: "elena", recurrence: { freq: "weekly", count: 6 } }));
    await expectCode(p, "failed-precondition", /Concert/);
    // starting after the concert works
    const ok = await events.createEvent("elena", ev(family, "Weekly brunch", sundayAt(10, 4), 2, { primaryId: "elena", recurrence: { freq: "weekly", count: 6 } }));
    expect(ok.occurrenceCount).toBe(6);
  });

  it("checks backups too and supports events crossing midnight", async () => {
    const a = await groupWith("elena", "Vigil group", ["marcus"]);
    const b = await groupWith("marcus", "Setup crew");
    const late = sundayAt(22);
    await events.createEvent("elena", ev(a, "Night vigil", late, 4, { primaryId: "elena", backupId: "marcus" }));
    await expectCode(events.createEvent("marcus", ev(b, "Early setup", late + 3 * H, 2, { primaryId: "marcus" })), "failed-precondition", /Night vigil/);
  });

  it("prevents simultaneous conflicting assignments (transaction + scheduling lock)", async () => {
    const g1 = await groupWith("elena", "One");
    const g2 = await groupWith("elena", "Two");
    const g3 = await groupWith("elena", "Three");
    const start = sundayAt(15);
    const results = await Promise.allSettled([
      events.createEvent("elena", ev(g1, "Race A", start, 2, { primaryId: "elena" })),
      events.createEvent("elena", ev(g2, "Race B", start + 30 * 60000, 2, { primaryId: "elena" })),
      events.createEvent("elena", ev(g3, "Race C", start + 60 * 60000, 2, { primaryId: "elena" })),
    ]);
    expect(results.filter((r) => r.status === "fulfilled")).toHaveLength(1);
    const active = await db().collection(COL.responsibilities).where("userId", "==", "elena").where("active", "==", true).get();
    expect(active.size).toBe(1);
  });

  it("re-checks conflicts when an occurrence is moved", async () => {
    const g = await groupWith("elena", "Family");
    await events.createEvent("elena", ev(g, "Lunch", sundayAt(12), 1, { primaryId: "elena" }));
    const other = await events.createEvent("elena", ev(g, "Dinner", sundayAt(18), 1, { primaryId: "elena" }));
    await expectCode(events.updateEvent("elena", { scope: "occurrence", occurrenceId: other.occurrenceId, changes: { startAt: sundayAt(12), endAt: sundayAt(13) } }), "failed-precondition", /Lunch/);
  });
});

describe("recurring event edits", () => {
  it("edits a single occurrence as an exception and regenerates the series", async () => {
    const g = await groupWith("elena", "Choir", ["marcus"]);
    const r = await events.createEvent("elena", ev(g, "Rehearsal", sundayAt(10), 2, { primaryId: "elena", recurrence: { freq: "weekly", count: 4 } }));
    await events.updateEvent("elena", { scope: "occurrence", occurrenceId: r.occurrenceId, changes: { location: "Hall B" } });
    const first = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(first.get("isException")).toBe(true);
    expect(first.get("location")).toBe("Hall B");
    await events.updateEvent("elena", { scope: "series", eventId: r.eventId, changes: { title: "Advent rehearsal", primaryId: "marcus" } });
    const occ = await db().collection(COL.occurrences).where("eventId", "==", r.eventId).get();
    const titles = occ.docs.map((d) => [d.get("title"), d.get("primaryId"), d.get("isException")]);
    expect(titles.filter(([t]) => t === "Advent rehearsal")).toHaveLength(3);
    expect(titles.find(([, , ex]) => ex)?.[1]).toBe("elena"); // exception untouched
    await events.cancelEvent("elena", { scope: "series", eventId: r.eventId });
    const left = await db().collection(COL.responsibilities).where("eventId", "==", r.eventId).get();
    expect(left.size).toBe(0);
  });
});

describe("handover, decline, claim and rescue", () => {
  it("handover requires acceptance and re-checks conflicts", async () => {
    const g = await groupWith("elena", "Choir", ["marcus", "sarah"]);
    const other = await groupWith("marcus", "Elsewhere");
    const r = await events.createEvent("elena", ev(g, "Rehearsal", sundayAt(10), 2, { primaryId: "elena" }));
    await events.createEvent("marcus", ev(other, "Busy thing", sundayAt(11), 1, { primaryId: "marcus" }));
    await expectCode(resp.requestHandover("elena", { occurrenceId: r.occurrenceId, toUserId: "marcus" }), "failed-precondition", /Busy thing/);
    await expectCode(resp.requestHandover("sarah", { occurrenceId: r.occurrenceId, toUserId: "marcus" }), "permission-denied");

    const { handoverId } = await resp.requestHandover("elena", { occurrenceId: r.occurrenceId, toUserId: "sarah", reason: "Travelling" });
    await expectCode(resp.respondHandover("marcus", { handoverId, accept: true }), "permission-denied");
    let occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("primaryId")).toBe("elena"); // still pending
    await resp.respondHandover("sarah", { handoverId, accept: true });
    occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("primaryId")).toBe("sarah");
    expect(occ.get("responsibilityStatus")).toBe("confirmed");
    const h = await db().collection(COL.handovers).doc(handoverId).get();
    expect(h.get("status")).toBe("accepted");
    const history = await db().collection(COL.activity).where("occurrenceId", "==", r.occurrenceId).get();
    expect(history.docs.map((d) => d.get("type"))).toEqual(expect.arrayContaining(["handover_requested", "handover_accepted"]));
    const elenaResp = await db().collection(COL.responsibilities).where("userId", "==", "elena").get();
    expect(elenaResp.size).toBe(0);
  });

  it("rejection keeps the original owner", async () => {
    const g = await groupWith("elena", "Choir", ["sarah"]);
    const r = await events.createEvent("elena", ev(g, "Rehearsal", sundayAt(10), 2, { primaryId: "elena" }));
    const { handoverId } = await resp.requestHandover("elena", { occurrenceId: r.occurrenceId, toUserId: "sarah" });
    await resp.respondHandover("sarah", { handoverId, accept: false, note: "Sorry" });
    const occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("primaryId")).toBe("elena");
    expect((await db().collection(COL.handovers).doc(handoverId).get()).get("status")).toBe("rejected");
  });

  it("rescue: unconfirmed -> at risk -> backup claims -> reassigned", async () => {
    const g = await groupWith("elena", "Co-op", ["marcus", "sarah"]);
    const start = Date.now() + 30 * H;
    const r = await events.createEvent("elena", ev(g, "Compost shift", start, 2, { primaryId: "marcus", backupId: "sarah" }));
    let occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("responsibilityStatus")).toBe("awaiting_confirmation");

    expect(await resp.processOccurrenceRescue(r.occurrenceId, Date.now())).toEqual(["send_confirmation_request"]);
    expect(await resp.processOccurrenceRescue(r.occurrenceId, Date.now())).toEqual([]); // no duplicate
    const notifs = await db().collection(COL.users).doc("marcus").collection("notifications").where("type", "==", "confirmation_request").get();
    expect(notifs.size).toBe(1);

    const deadline = occ.get("confirmationDeadline").toMillis();
    const acted = await resp.processOccurrenceRescue(r.occurrenceId, deadline + 1000);
    expect(acted).toEqual(expect.arrayContaining(["mark_at_risk", "escalate"]));
    occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("responsibilityStatus")).toBe("at_risk");
    const backupAlert = await db().collection(COL.users).doc("sarah").collection("notifications").where("type", "==", "rescue_alert").get();
    expect(backupAlert.size).toBe(1);

    await expectCode(resp.claimResponsibility("outsider", { occurrenceId: r.occurrenceId }), "permission-denied");
    await resp.claimResponsibility("sarah", { occurrenceId: r.occurrenceId });
    occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("primaryId")).toBe("sarah");
    expect(occ.get("backupId")).toBeNull();
    expect(occ.get("responsibilityStatus")).toBe("reassigned");
    expect(occ.get("lastMinuteReplacements")).toBe(0);
  });

  it("decline without backup -> replacement needed, admin reassigns", async () => {
    const g = await groupWith("elena", "Family", ["marcus", "sarah"]);
    const r = await events.createEvent("elena", ev(g, "Dinner", Date.now() + 10 * H, 2, { primaryId: "marcus" }));
    await resp.confirmResponsibility("marcus", { occurrenceId: r.occurrenceId });
    await resp.declineResponsibility("marcus", { occurrenceId: r.occurrenceId, reason: "Sick" });
    let occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("responsibilityStatus")).toBe("replacement_needed");
    await resp.assignResponsibility("elena", { occurrenceId: r.occurrenceId, role: "primary", userId: "sarah" });
    occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect(occ.get("primaryId")).toBe("sarah");
    expect(occ.get("responsibilityStatus")).toBe("reassigned");
    expect(occ.get("lastMinuteReplacements")).toBe(1);
  });

  it("marks events without a report as missed", async () => {
    const g = await groupWith("elena", "Family");
    const r = await events.createEvent("elena", ev(g, "Old thing", Date.now() + 2 * H, 1, { primaryId: "elena" }));
    await resp.runMissedEventMonitor(Date.now() + 20 * H);
    expect((await db().collection(COL.occurrences).doc(r.occurrenceId).get()).get("status")).toBe("missed");
  });
});

describe("tasks, reports, reliability, availability, announcements", () => {
  it("files a completion report and computes reliability from records", async () => {
    const g = await groupWith("elena", "Choir", ["marcus"]);
    const r = await events.createEvent("elena", ev(g, "Rehearsal", Date.now() + H, 1, { primaryId: "elena" }));
    const tasks = db().collection(COL.tasks);
    await tasks.add({ occurrenceId: r.occurrenceId, groupId: g, title: "Print booklets", completed: true, assigneeId: null, dueAt: null });
    await tasks.add({ occurrenceId: r.occurrenceId, groupId: g, title: "Tune organ", completed: false, assigneeId: "marcus", dueAt: Timestamp.fromMillis(Date.now() - H) });
    await triggers.recountTasks(r.occurrenceId);
    const occ = await db().collection(COL.occurrences).doc(r.occurrenceId).get();
    expect([occ.get("taskCount"), occ.get("completedTaskCount")]).toEqual([2, 1]);

    await expectCode(reports.completeOccurrence("elena", { occurrenceId: r.occurrenceId, summary: "Went well" }), "failed-precondition"); // not started yet
    await db().collection(COL.occurrences).doc(r.occurrenceId).update({ startAt: Timestamp.fromMillis(Date.now() - H), endAt: Timestamp.fromMillis(Date.now() - 1000), goingCount: 2 });
    await expectCode(reports.completeOccurrence("marcus", { occurrenceId: r.occurrenceId, summary: "Marcus tries" }), "permission-denied");
    const res = await reports.completeOccurrence("elena", { occurrenceId: r.occurrenceId, summary: "Went well", problems: "Organ out of tune", attendedUserIds: ["elena", "marcus", "outsider"] });
    expect(res).toMatchObject({ completedTasks: 1, unfinishedTasks: 1, attended: 2 });
    const rep = await db().collection(COL.reports).doc(r.occurrenceId).get();
    expect(rep.get("unfinishedTasks")[0].title).toBe("Tune organ");
    expect(rep.get("submittedBy")).toBe("elena");

    const rel = await reports.loadReliability(g, 30);
    expect(rel.completed).toBe(1);
    expect(rel.outstandingTasks).toBe(1);
    expect(rel.overdueTasks).toBe(1);
    expect(rel.attendanceRate).toBe(100);
    expect(rel.confirmationRate).toBe(100);
  });

  it("computes availability from answers and existing commitments, then finalises", async () => {
    const g = await groupWith("elena", "Committee", ["marcus", "sarah"]);
    const other = await groupWith("marcus", "Other");
    const s1 = sundayAt(10), s2 = sundayAt(15);
    await events.createEvent("marcus", ev(other, "Marcus busy", s1, 2, { primaryId: "marcus" }));
    const { proposalId } = await availability.createProposal("elena", { groupId: g, title: "Planning", durationMinutes: 60, timezone: "UTC", rangeStart: s1 - 2 * H, rangeEnd: s1 + 10 * H, slots: [{ start: s1 }, { start: s2 }] });
    await db().collection(COL.proposalResponses).doc(`${proposalId}_marcus`).set({ proposalId, groupId: g, userId: "marcus", answers: { "0": "yes", "1": "yes" } });
    await db().collection(COL.proposalResponses).doc(`${proposalId}_sarah`).set({ proposalId, groupId: g, userId: "sarah", answers: { "0": "no", "1": "yes" } });
    const res = await availability.recomputeProposal(proposalId);
    expect(res!.slots[0].conflicts).toBe(1); // marcus said yes but is busy
    expect(res!.slots[1].available).toBe(2);
    expect(res!.bestSlotIndex).toBe(1);
    expect(res!.suggestions.length).toBeGreaterThan(0);
    const fin = await availability.finalizeProposal("elena", { proposalId, slotIndex: 1, primaryId: "sarah" });
    const p = await db().collection(COL.proposals).doc(proposalId).get();
    expect(p.get("status")).toBe("finalized");
    expect((await db().collection(COL.occurrences).doc(fin.occurrenceId).get()).get("primaryId")).toBe("sarah");
  });

  it("tracks announcement acknowledgment counts", async () => {
    const g = await groupWith("elena", "Choir", ["marcus", "sarah"]);
    const a = await db().collection(COL.announcements).add({ groupId: g, groupName: "Choir", title: "Venue moved", body: "Hall B", authorId: "elena", requireAck: true, audience: "all", targetUserIds: [], pinned: false, seenCount: 0, ackCount: 0, ackReminderSent: false, createdAt: Timestamp.fromMillis(Date.now() - 2 * DAY) });
    await triggers.onAnnouncementCreated(a.id, (await a.get()).data()!);
    expect((await a.get()).get("targetCount")).toBe(2);
    await db().collection(COL.receipts).doc(`${a.id}_marcus`).set({ announcementId: a.id, groupId: g, userId: "marcus", seen: true, acknowledged: true });
    await db().collection(COL.receipts).doc(`${a.id}_sarah`).set({ announcementId: a.id, groupId: g, userId: "sarah", seen: true, acknowledged: false });
    await triggers.recountReceipts(a.id);
    expect([(await a.get()).get("seenCount"), (await a.get()).get("ackCount")]).toEqual([2, 1]);
    await triggers.runAckReminders();
    const rem = await db().collection(COL.users).doc("sarah").collection("notifications").where("type", "==", "ack_reminder").get();
    expect(rem.size).toBe(1);
    const none = await db().collection(COL.users).doc("marcus").collection("notifications").where("type", "==", "ack_reminder").get();
    expect(none.size).toBe(0);
  });

  it("sends task deadline alerts once", async () => {
    const g = await groupWith("elena", "Family", ["marcus"]);
    await db().collection(COL.tasks).add({ occurrenceId: "x", groupId: g, title: "Buy bread", completed: false, assigneeId: "marcus", dueAt: Timestamp.fromMillis(Date.now() + H) });
    expect(await triggers.runTaskDeadlineMonitor()).toBe(1);
    expect(await triggers.runTaskDeadlineMonitor()).toBe(0);
  });
});
