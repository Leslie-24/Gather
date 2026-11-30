/**
 * Firestore security rules tests (Firestore emulator):  npm test
 *
 * Gather runs on the Spark (free) plan, so every write comes from a member's
 * app (lib/backend). These tests replay the app's real write patterns —
 * same documents, same fields, same batches/transactions — and check both
 * that they are allowed and that the obvious abuses are refused.
 */
import { readFileSync } from "fs";
import { resolve } from "path";
import { assertFails, assertSucceeds, initializeTestEnvironment, RulesTestEnvironment } from "@firebase/rules-unit-testing";
import {
  Firestore,
  Timestamp,
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  increment,
  limit,
  query,
  runTransaction,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
} from "firebase/firestore";

let env: RulesTestEnvironment;
const G = "g1";
const H = 3600000;
const now = Date.now();
const ts = (ms: number) => Timestamp.fromMillis(ms);

beforeAll(async () => {
  const [host, port] = (process.env.FIRESTORE_EMULATOR_HOST ?? "127.0.0.1:8080").split(":");
  env = await initializeTestEnvironment({
    projectId: "demo-gather-rules",
    firestore: { rules: readFileSync(resolve(__dirname, "../../../firebase/firestore.rules"), "utf8"), host, port: Number(port) },
  });
});
afterAll(async () => env?.cleanup());

const member = (u: string, role: string) => ({ groupId: G, userId: u, role, displayName: u, photoUrl: null, email: `${u}@example.com`, groupName: "Choir", groupType: "choir", inviteId: null });

const occDoc = (over: Record<string, unknown> = {}) => ({
  eventId: "e1",
  groupId: G,
  groupName: "Choir",
  title: "Rehearsal",
  description: "",
  location: "",
  timezone: "UTC",
  isRecurring: false,
  reminderMinutes: [60],
  createdBy: "admin",
  startAt: ts(now + 48 * H),
  endAt: ts(now + 50 * H),
  originalStartAt: ts(now + 48 * H),
  isException: false,
  status: "upcoming",
  primaryId: "member",
  primaryName: "member",
  backupId: "backup",
  backupName: "backup",
  responsibilityStatus: "awaiting_confirmation",
  rescue: { requestSent: false, reminderSent: false, escalated: false, replacementNeededNotified: false, requestSentAt: null },
  taskCount: 0,
  goingCount: 0,
  ...over,
});

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "groups", G), { name: "Choir", type: "choir", ownerId: "owner", memberCount: 4, settings: { confirmationLeadHours: 24, membersCanCreateEvents: true } });
    for (const [u, role] of [["owner", "owner"], ["admin", "admin"], ["member", "member"], ["backup", "member"], ["plain", "member"]]) {
      await setDoc(doc(db, "memberships", `${G}_${u}`), member(u, role));
    }
    await setDoc(doc(db, "events", "e1"), { groupId: G, title: "Rehearsal", status: "active", createdBy: "admin", horizonEnd: ts(now) });
    await setDoc(doc(db, "eventOccurrences", "occ1"), occDoc());
    await setDoc(doc(db, "eventOccurrences", "done1"), occDoc({ status: "completed", startAt: ts(now - 50 * H), endAt: ts(now - 48 * H) }));
    await setDoc(doc(db, "responsibilities", "occ1_primary"), { userId: "member", occurrenceId: "occ1", eventId: "e1", groupId: G, role: "primary", active: true, status: "awaiting_confirmation" });
    await setDoc(doc(db, "announcements", "a1"), { groupId: G, title: "Hi", body: "x", authorId: "admin", requireAck: true, audience: "all", targetUserIds: [], pinned: false, seenCount: 0, ackCount: 0, targetCount: 3, ackReminderSent: false });
    await setDoc(doc(db, "invitations", "ABCD2345"), { kind: "code", code: "ABCD2345", groupId: G, groupName: "Choir", groupType: "choir", status: "active", useCount: 0, maxUses: 5, expiresAt: ts(now + 86400000), createdBy: "admin", email: null });
    await setDoc(doc(db, "invitations", "inv-email"), { kind: "email", code: null, groupId: G, groupName: "Choir", groupType: "choir", status: "active", useCount: 0, maxUses: 1, expiresAt: ts(now + 86400000), createdBy: "admin", email: "newbie@example.com" });
  });
});

const as = (uid: string, email = `${uid}@example.com`, verified = true): Firestore => env.authenticatedContext(uid, { email, email_verified: verified }).firestore();

/* ------------------------------------------------------------------ */

describe("users & inbox notifications", () => {
  it("profiles can be fetched by id or exact email, but the user list cannot be enumerated", async () => {
    await env.withSecurityRulesDisabled(async (ctx) => setDoc(doc(ctx.firestore(), "users/ann"), { displayName: "Ann", email: "ann@example.com" }));
    const db = as("x");
    await assertSucceeds(getDoc(doc(db, "users/ann")));
    await assertSucceeds(getDocs(query(collection(db, "users"), where("email", "==", "ann@example.com"), limit(1))));
    await assertFails(getDocs(collection(db, "users")));
    await assertFails(getDocs(query(collection(db, "users"), limit(50))));
  });

  it("lets users create and edit only their own profile", async () => {
    await assertSucceeds(setDoc(doc(as("x"), "users/x"), { displayName: "X", email: "x@example.com", photoUrl: "data:image/jpeg;base64,AAAA", createdAt: serverTimestamp() }));
    await assertFails(setDoc(doc(as("x"), "users/other"), { displayName: "X", email: "x@example.com" }));
    await assertFails(setDoc(doc(as("x"), "users/x"), { displayName: "X", email: "spoof@example.com" }));
  });

  const notif = (sender: string, over: Record<string, unknown> = {}) => ({ type: "rescue_alert", category: "responsibilities", title: "t", body: "b", route: "/occurrence/occ1", groupId: G, senderId: sender, read: false, createdAt: serverTimestamp(), ...over });

  it("members can notify co-members, never strangers or with a spoofed sender", async () => {
    await assertSucceeds(setDoc(doc(as("member"), "users/admin/notifications/n1"), notif("member")));
    await assertFails(setDoc(doc(as("member"), "users/stranger/notifications/n2"), notif("member")));
    await assertFails(setDoc(doc(as("stranger"), "users/member/notifications/n3"), notif("stranger")));
    await assertFails(setDoc(doc(as("member"), "users/admin/notifications/n4"), notif("admin")));
  });

  it("dedupe: re-sending the same notification id is refused, and only the owner reads its inbox", async () => {
    await assertSucceeds(setDoc(doc(as("member"), "users/admin/notifications/confreq_occ1"), notif("member")));
    await assertFails(setDoc(doc(as("member"), "users/admin/notifications/confreq_occ1"), notif("member")));
    await assertFails(getDocs(collection(as("member"), "users/admin/notifications")));
    await assertSucceeds(getDocs(collection(as("admin"), "users/admin/notifications")));
    await assertSucceeds(updateDoc(doc(as("admin"), "users/admin/notifications/confreq_occ1"), { read: true }));
    await assertFails(updateDoc(doc(as("admin"), "users/admin/notifications/confreq_occ1"), { title: "edited" }));
  });

  it("admins may notify an invitee who is not a member yet", async () => {
    await assertSucceeds(setDoc(doc(as("admin"), "users/newbie/notifications/invite_x"), notif("admin", { type: "group_invite", category: "groups" })));
    await assertFails(setDoc(doc(as("member"), "users/newbie/notifications/invite_y"), notif("member", { type: "group_invite", category: "groups" })));
  });
});

describe("groups & memberships", () => {
  it("createGroup batch: group + owner membership", async () => {
    const db = as("founder");
    const b = writeBatch(db);
    b.set(doc(db, "groups/g2"), { name: "Family", type: "family", description: "", photoUrl: null, ownerId: "founder", memberCount: 1, reliabilityScore: null, settings: { confirmationLeadHours: 24, membersCanCreateEvents: true }, createdAt: serverTimestamp(), updatedAt: serverTimestamp() });
    b.set(doc(db, "memberships/g2_founder"), { groupId: "g2", userId: "founder", role: "owner", displayName: "Founder", photoUrl: null, email: "founder@example.com", groupName: "Family", groupType: "family", inviteId: null, joinedAt: serverTimestamp() });
    await assertSucceeds(b.commit());
  });

  it("nobody can make themselves owner of an existing group", async () => {
    await assertFails(setDoc(doc(as("stranger"), `memberships/${G}_stranger`), { ...member("stranger", "owner"), userId: "stranger" }));
    await assertFails(setDoc(doc(as("stranger"), `memberships/${G}_stranger`), { ...member("stranger", "member"), userId: "stranger" }));
  });

  it("join with code: membership + use count + member count in one transaction", async () => {
    const db = as("joiner");
    await assertSucceeds(getDoc(doc(db, "invitations/ABCD2345")));
    await assertSucceeds(getDoc(doc(db, "invitations/NOPE2345"))); // a wrong code is just "not found"
    await assertSucceeds(
      runTransaction(db, async (tx) => {
        await tx.get(doc(db, "invitations/ABCD2345"));
        await tx.get(doc(db, `memberships/${G}_joiner`));
        tx.set(doc(db, `memberships/${G}_joiner`), { ...member("joiner", "member"), userId: "joiner", inviteId: "ABCD2345", joinedAt: serverTimestamp() });
        tx.update(doc(db, "invitations/ABCD2345"), { useCount: increment(1) });
        tx.update(doc(db, `groups/${G}`), { memberCount: increment(1), updatedAt: serverTimestamp() });
      }),
    );
    await assertSucceeds(getDoc(doc(db, `groups/${G}`)));
  });

  it("join with code fails without bumping the use count, or with an expired code", async () => {
    const db = as("joiner");
    await assertFails(setDoc(doc(db, `memberships/${G}_joiner`), { ...member("joiner", "member"), userId: "joiner", inviteId: "ABCD2345" }));
    await env.withSecurityRulesDisabled(async (ctx) => updateDoc(doc(ctx.firestore(), "invitations/ABCD2345"), { expiresAt: ts(now - 1000) }));
    const b = writeBatch(db);
    b.set(doc(db, `memberships/${G}_joiner`), { ...member("joiner", "member"), userId: "joiner", inviteId: "ABCD2345" });
    b.update(doc(db, "invitations/ABCD2345"), { useCount: increment(1) });
    await assertFails(b.commit());
  });

  it("accepting an email invitation requires the invited, verified address", async () => {
    const tryAccept = (db: Firestore, uid: string) => {
      const b = writeBatch(db);
      b.update(doc(db, "invitations/inv-email"), { status: "accepted", useCount: 1, respondedAt: serverTimestamp() });
      b.set(doc(db, `memberships/${G}_${uid}`), { ...member(uid, "member"), userId: uid, inviteId: "inv-email" });
      b.update(doc(db, `groups/${G}`), { memberCount: increment(1) });
      return b.commit();
    };
    await assertFails(tryAccept(as("other", "other@example.com"), "other"));
    await assertFails(tryAccept(as("newbie", "newbie@example.com", false), "newbie"));
    await assertSucceeds(tryAccept(as("newbie", "newbie@example.com"), "newbie"));
  });

  it("roles: admins promote members; only the owner demotes admins; nobody self-promotes", async () => {
    await assertFails(updateDoc(doc(as("member"), `memberships/${G}_member`), { role: "admin" }));
    await assertSucceeds(updateDoc(doc(as("admin"), `memberships/${G}_member`), { role: "admin" }));
    await assertFails(updateDoc(doc(as("admin"), `memberships/${G}_member`), { role: "member" }));
    await assertSucceeds(updateDoc(doc(as("owner"), `memberships/${G}_member`), { role: "member" }));
    await assertFails(updateDoc(doc(as("admin"), `memberships/${G}_owner`), { role: "member" }));
  });

  it("ownership transfer batch", async () => {
    const db = as("owner");
    const b = writeBatch(db);
    b.update(doc(db, `memberships/${G}_admin`), { role: "owner" });
    b.update(doc(db, `memberships/${G}_owner`), { role: "admin" });
    b.update(doc(db, `groups/${G}`), { ownerId: "admin", updatedAt: serverTimestamp() });
    await assertSucceeds(b.commit());
  });

  it("leaving: member count down + own membership deleted; removing others needs admin", async () => {
    const db = as("member");
    const b = writeBatch(db);
    b.update(doc(db, `groups/${G}`), { memberCount: increment(-1), updatedAt: serverTimestamp() });
    b.delete(doc(db, `memberships/${G}_member`));
    await assertSucceeds(b.commit());
    await assertFails(deleteDoc(doc(as("backup"), `memberships/${G}_admin`)));
    await assertSucceeds(deleteDoc(doc(as("admin"), `memberships/${G}_backup`)));
    await assertFails(deleteDoc(doc(as("owner"), `memberships/${G}_owner`))); // group still exists
  });

  it("only members read a group; only admins edit it", async () => {
    await assertSucceeds(getDoc(doc(as("member"), `groups/${G}`)));
    await assertFails(getDoc(doc(as("stranger"), `groups/${G}`)));
    await assertFails(updateDoc(doc(as("member"), `groups/${G}`), { name: "Hacked" }));
    await assertSucceeds(updateDoc(doc(as("admin"), `groups/${G}`), { name: "Sunday Choir" }));
    await assertFails(updateDoc(doc(as("admin"), `groups/${G}`), { ownerId: "admin" }));
    await assertSucceeds(updateDoc(doc(as("member"), `groups/${G}`), { reliabilityScore: 90, reliabilityUpdatedAt: serverTimestamp() }));
  });
});

describe("events: the createEvent transaction", () => {
  it("a recurring event with 100 occurrences, 200 responsibilities and the lock docs commits in ONE transaction", async () => {
    const db = as("admin");
    await assertSucceeds(
      runTransaction(db, async (tx) => {
        await tx.get(doc(db, `groups/${G}`));
        await tx.get(doc(db, `memberships/${G}_member`));
        await tx.get(doc(db, `memberships/${G}_backup`));
        await tx.get(doc(db, "userSchedulingLocks/member"));
        await tx.get(doc(db, "userSchedulingLocks/backup"));
        tx.set(doc(db, "events/e2"), { groupId: G, groupName: "Choir", title: "Weekly practice", status: "active", createdBy: "admin", createdByName: "admin", horizonEnd: ts(now), recurrence: { freq: "weekly" } });
        const items: Record<string, Record<string, Record<string, unknown>>> = { member: {}, backup: {} };
        for (let i = 0; i < 100; i++) {
          const s = now + (i + 1) * 7 * 24 * H;
          const oid = `e2_${s}`;
          tx.set(doc(db, `eventOccurrences/${oid}`), occDoc({ eventId: "e2", isRecurring: true, startAt: ts(s), endAt: ts(s + 2 * H), originalStartAt: ts(s) }));
          tx.set(doc(db, `responsibilities/${oid}_primary`), { userId: "member", occurrenceId: oid, eventId: "e2", groupId: G, role: "primary", status: "awaiting_confirmation", active: true, startAt: ts(s), endAt: ts(s + 2 * H) });
          tx.set(doc(db, `responsibilities/${oid}_backup`), { userId: "backup", occurrenceId: oid, eventId: "e2", groupId: G, role: "backup", status: "standby", active: true, startAt: ts(s), endAt: ts(s + 2 * H) });
          items.member[`${oid}_primary`] = { s, e: s + 2 * H, occ: oid, role: "primary", title: "Weekly practice", groupName: "Choir", groupId: G };
          items.backup[`${oid}_backup`] = { s, e: s + 2 * H, occ: oid, role: "backup", title: "Weekly practice", groupName: "Choir", groupId: G };
        }
        tx.set(doc(db, "userSchedulingLocks/member"), { items: items.member, updatedAt: serverTimestamp() });
        tx.set(doc(db, "userSchedulingLocks/backup"), { items: items.backup, updatedAt: serverTimestamp() });
      }),
    );
  });

  it("strangers cannot create events, and occurrences must belong to their event's group", async () => {
    const db = as("stranger");
    await assertFails(setDoc(doc(db, "events/x"), { groupId: G, title: "Spam", status: "active", createdBy: "stranger" }));
    await assertFails(setDoc(doc(as("member"), "eventOccurrences/x_1"), occDoc({ eventId: "nope" })));
  });

  it("members cannot edit an event they don't organise; editors can", async () => {
    await assertFails(updateDoc(doc(as("member"), "events/e1"), { title: "Changed" }));
    await assertFails(updateDoc(doc(as("member"), "eventOccurrences/occ1"), { title: "Changed" }));
    await assertSucceeds(updateDoc(doc(as("admin"), "eventOccurrences/occ1"), { title: "Changed", isException: true }));
    await assertSucceeds(updateDoc(doc(as("member"), "events/e1"), { horizonEnd: ts(now + 1000) }));
  });

  it("people: members can't assign others, but can claim for themselves", async () => {
    await assertFails(updateDoc(doc(as("backup"), "eventOccurrences/occ1"), { primaryId: "admin" }));
    const db = as("backup");
    await assertSucceeds(
      runTransaction(db, async (tx) => {
        await tx.get(doc(db, "eventOccurrences/occ1"));
        await tx.get(doc(db, "userSchedulingLocks/backup"));
        await tx.get(doc(db, "userSchedulingLocks/member"));
        tx.set(doc(db, "responsibilities/occ1_primary"), { userId: "backup", occurrenceId: "occ1", eventId: "e1", groupId: G, role: "primary", status: "reassigned", active: true });
        tx.delete(doc(db, "responsibilities/occ1_backup"));
        tx.update(doc(db, "eventOccurrences/occ1"), { primaryId: "backup", primaryName: "backup", backupId: null, backupName: null, responsibilityStatus: "reassigned", updatedAt: serverTimestamp() });
        tx.set(doc(db, "userSchedulingLocks/backup"), { items: {}, updatedAt: serverTimestamp() });
        tx.set(doc(db, "userSchedulingLocks/member"), { items: {}, updatedAt: serverTimestamp() });
      }),
    );
  });

  it("the rescue monitor (any member) can update status flags but not the schedule", async () => {
    await assertSucceeds(updateDoc(doc(as("backup"), "eventOccurrences/occ1"), { "rescue.requestSent": true, "rescue.requestSentAt": now, responsibilityStatus: "at_risk", updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(as("backup"), "eventOccurrences/occ1"), { startAt: ts(now) }));
    await assertSucceeds(updateDoc(doc(as("backup"), "eventOccurrences/occ1"), { status: "missed" }));
    await assertFails(updateDoc(doc(as("backup"), "eventOccurrences/done1"), { status: "upcoming" }));
  });

  it("completion: the responsible person files the report in one transaction", async () => {
    const db = as("member");
    await assertSucceeds(
      runTransaction(db, async (tx) => {
        await tx.get(doc(db, "eventOccurrences/occ1"));
        await tx.get(doc(db, "responsibilities/occ1_primary"));
        await tx.get(doc(db, "userSchedulingLocks/member"));
        tx.set(doc(db, "eventReports/occ1"), { occurrenceId: "occ1", eventId: "e1", groupId: G, title: "Rehearsal", summary: "Went well", submittedBy: "member", submittedAt: serverTimestamp() });
        tx.update(doc(db, "eventOccurrences/occ1"), { status: "completed", completedBy: "member", attendedCount: 2, reportSubmitted: true, completedAt: serverTimestamp(), updatedAt: serverTimestamp() });
        tx.update(doc(db, "responsibilities/occ1_primary"), { active: false });
        tx.set(doc(db, "userSchedulingLocks/member"), { items: {}, updatedAt: serverTimestamp() });
      }),
    );
    await assertFails(setDoc(doc(as("backup"), "eventReports/done1"), { occurrenceId: "done1", groupId: G, submittedBy: "admin" }));
  });

  it("deleting an event: children first, then occurrences, then the event (organiser)", async () => {
    const db = as("admin");
    await assertSucceeds(deleteDoc(doc(db, "responsibilities/occ1_primary")));
    await assertSucceeds(deleteDoc(doc(db, "eventOccurrences/occ1")));
    await assertSucceeds(deleteDoc(doc(db, "events/e1")));
    await assertFails(deleteDoc(doc(as("member"), "eventOccurrences/done1")));
  });
});

describe("locks, handovers, RSVPs, tasks", () => {
  it("lock docs: signed-in only, items map only", async () => {
    await assertSucceeds(getDoc(doc(as("member"), "userSchedulingLocks/backup")));
    await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), "userSchedulingLocks/backup")));
    await assertFails(setDoc(doc(as("member"), "userSchedulingLocks/backup"), { items: {}, hacked: true }));
  });

  it("handover: holder requests, target accepts, nobody else", async () => {
    const h = { occurrenceId: "occ1", eventId: "e1", groupId: G, role: "primary", fromUserId: "member", toUserId: "backup", status: "pending", createdAt: serverTimestamp() };
    await assertFails(setDoc(doc(as("admin"), "responsibilityHandovers/h0"), h));
    await assertSucceeds(setDoc(doc(as("member"), "responsibilityHandovers/h1"), h));
    await assertFails(updateDoc(doc(as("admin"), "responsibilityHandovers/h1"), { status: "accepted" }));
    await assertSucceeds(updateDoc(doc(as("backup"), "responsibilityHandovers/h1"), { status: "accepted", respondedAt: serverTimestamp(), responseNote: "" }));
  });

  it("RSVP: own document with event copies; counters by any member", async () => {
    const db = as("backup");
    await assertSucceeds(
      setDoc(doc(db, "eventAttendance/occ1_backup"), { occurrenceId: "occ1", eventId: "e1", groupId: G, groupName: "Choir", title: "Rehearsal", location: "", startAt: ts(now + 48 * H), endAt: ts(now + 50 * H), userId: "backup", displayName: "backup", rsvp: "going", updatedAt: serverTimestamp() }),
    );
    await assertFails(setDoc(doc(db, "eventAttendance/occ1_member"), { occurrenceId: "occ1", groupId: G, userId: "member", rsvp: "going" }));
    await assertSucceeds(updateDoc(doc(db, "eventOccurrences/occ1"), { goingCount: 1, maybeCount: 0, declinedCount: 0 }));
  });

  const task = (over: Record<string, unknown> = {}) => ({ occurrenceId: "occ1", eventId: "e1", groupId: G, eventTitle: "Rehearsal", eventStartAt: ts(now), title: "Print booklets", notes: null, assigneeId: "plain", assigneeName: "plain", dueAt: null, priority: "normal", completed: false, createdBy: "admin", updatedBy: "admin", createdAt: serverTimestamp(), updatedAt: serverTimestamp(), ...over });

  it("tasks: managers create, assignee toggles, deadline flags by anyone in the group", async () => {
    await assertSucceeds(setDoc(doc(as("admin"), "eventTasks/t1"), task()));
    await assertFails(setDoc(doc(as("stranger"), "eventTasks/t2"), task({ createdBy: "stranger", updatedBy: "stranger" })));
    await assertSucceeds(updateDoc(doc(as("plain"), "eventTasks/t1"), { completed: true, completedBy: "plain", completedAt: serverTimestamp(), updatedBy: "plain", updatedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(as("plain"), "eventTasks/t1"), { title: "Renamed", updatedBy: "plain" }));
    await assertSucceeds(updateDoc(doc(as("backup"), "eventTasks/t1"), { title: "Renamed by the backup (a manager)", updatedBy: "backup" }));
    await assertSucceeds(updateDoc(doc(as("plain"), "eventTasks/t1"), { dueSoonNotified: true }));
  });
});

describe("announcements & availability", () => {
  it("only admins post; members update counters; receipts are one-way", async () => {
    await assertFails(setDoc(doc(as("member"), "announcements/a2"), { groupId: G, title: "Hey", body: "x", authorId: "member", requireAck: false, audience: "all", targetUserIds: [], pinned: false, seenCount: 0, ackCount: 0, targetCount: 0, ackReminderSent: false }));
    await assertSucceeds(updateDoc(doc(as("member"), "announcements/a1"), { seenCount: 1, ackCount: 0, targetCount: 3 }));
    await assertFails(updateDoc(doc(as("member"), "announcements/a1"), { title: "Edited" }));
    const r = doc(as("member"), "announcementReceipts/a1_member");
    await assertSucceeds(setDoc(r, { announcementId: "a1", groupId: G, userId: "member", displayName: "member", seen: true, seenAt: serverTimestamp(), acknowledged: false, acknowledgedAt: null }));
    await assertSucceeds(updateDoc(r, { acknowledged: true, acknowledgedAt: serverTimestamp() }));
    await assertFails(updateDoc(r, { acknowledged: false }));
  });

  it("proposals: members create and refresh results; only organiser finalises", async () => {
    await assertSucceeds(setDoc(doc(as("member"), "availabilityProposals/p1"), { groupId: G, title: "Retreat", createdBy: "member", status: "open", slots: [], results: null, responseCount: 0 }));
    await assertSucceeds(updateDoc(doc(as("backup"), "availabilityProposals/p1"), { results: { totalMembers: 4 }, responseCount: 1 }));
    await assertFails(updateDoc(doc(as("backup"), "availabilityProposals/p1"), { status: "finalized" }));
    await assertSucceeds(updateDoc(doc(as("member"), "availabilityProposals/p1"), { status: "finalized", eventId: "e9", finalizedBy: "member" }));
  });
});

describe("queries must be provable", () => {
  it("group-scoped queries work for members and fail for strangers", async () => {
    await assertSucceeds(getDocs(query(collection(as("member"), "eventOccurrences"), where("groupId", "==", G))));
    await assertFails(getDocs(query(collection(as("stranger"), "eventOccurrences"), where("groupId", "==", G))));
    await assertSucceeds(getDocs(query(collection(as("member"), "responsibilities"), where("userId", "==", "member"))));
    await assertSucceeds(getDocs(query(collection(as("admin"), "invitations"), where("groupId", "==", G))));
    await assertFails(getDocs(query(collection(as("member"), "invitations"), where("groupId", "==", G))));
  });
});

describe("group deletion cascade (owner)", () => {
  it("data, then the group, then other memberships, then the owner's own", async () => {
    const db = as("owner");
    for (const p of ["responsibilities/occ1_primary", "announcements/a1", "invitations/ABCD2345", "eventOccurrences/occ1", "eventOccurrences/done1", "events/e1"]) {
      await assertSucceeds(deleteDoc(doc(db, p)));
    }
    await assertSucceeds(deleteDoc(doc(db, `groups/${G}`)));
    for (const u of ["admin", "member", "backup"]) await assertSucceeds(deleteDoc(doc(db, `memberships/${G}_${u}`)));
    await assertSucceeds(deleteDoc(doc(db, `memberships/${G}_owner`)));
  });
});

describe("concurrency: the scheduling lock", () => {
  it("three simultaneous overlapping bookings of the same person: exactly one commits", async () => {
    const s = now + 72 * H;
    // The same read-check-write the app performs (lib/backend/schedule_book.dart).
    const book = (actor: string, occ: string, offsetMin: number) => {
      const db = as(actor);
      const lockRef = doc(db, "userSchedulingLocks/member");
      return runTransaction(db, async (tx) => {
        const lock = await tx.get(lockRef);
        const items = (lock.data()?.items ?? {}) as Record<string, { s: number; e: number }>;
        const cs = s + offsetMin * 60000, ce = cs + 2 * H;
        for (const it of Object.values(items)) if (cs < it.e && it.s < ce) throw new Error("schedule-conflict");
        tx.set(lockRef, { items: { ...items, [`${occ}_primary`]: { s: cs, e: ce, occ, role: "primary", title: occ, groupName: "Choir", groupId: G } }, updatedAt: serverTimestamp() });
      });
    };
    const results = await Promise.allSettled([book("owner", "x1", 0), book("admin", "x2", 30), book("backup", "x3", 60)]);
    expect(results.filter((r) => r.status === "fulfilled")).toHaveLength(1);
    expect(results.filter((r) => r.status === "rejected").every((r) => String((r as PromiseRejectedResult).reason).includes("schedule-conflict"))).toBe(true);
    let count = -1;
    await env.withSecurityRulesDisabled(async (ctx) => {
      const lock = await getDoc(doc(ctx.firestore(), "userSchedulingLocks/member"));
      count = Object.keys(lock.data()?.items ?? {}).length;
    });
    expect(count).toBe(1);
  });
});
