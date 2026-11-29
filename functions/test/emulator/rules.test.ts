/**
 * Firestore security rules tests (Firestore emulator).  npm run test:emulator
 */
import { readFileSync } from "fs";
import { resolve } from "path";
import { assertFails, assertSucceeds, initializeTestEnvironment, RulesTestEnvironment } from "@firebase/rules-unit-testing";
import { doc, getDoc, setDoc, updateDoc, collection, getDocs, query, where, deleteDoc, Timestamp, serverTimestamp } from "firebase/firestore";

let env: RulesTestEnvironment;
const G = "g1";

beforeAll(async () => {
  const [host, port] = (process.env.FIRESTORE_EMULATOR_HOST ?? "127.0.0.1:8080").split(":");
  env = await initializeTestEnvironment({
    projectId: "demo-gather-rules",
    firestore: { rules: readFileSync(resolve(__dirname, "../../../firebase/firestore.rules"), "utf8"), host, port: Number(port) },
  });
});
afterAll(async () => env?.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "groups", G), { name: "Choir", type: "choir", ownerId: "owner", memberCount: 3, settings: { confirmationLeadHours: 24, membersCanCreateEvents: true } });
    for (const [u, role] of [["owner", "owner"], ["admin", "admin"], ["member", "member"]]) {
      await setDoc(doc(db, "memberships", `${G}_${u}`), { groupId: G, userId: u, role, displayName: u, groupName: "Choir", groupType: "choir" });
    }
    await setDoc(doc(db, "eventOccurrences", "occ1"), { groupId: G, eventId: "e1", title: "Rehearsal", status: "upcoming", primaryId: "member", backupId: null, createdBy: "admin", startAt: Timestamp.now(), endAt: Timestamp.now() });
    await setDoc(doc(db, "eventOccurrences", "done1"), { groupId: G, eventId: "e1", title: "Old", status: "completed", primaryId: "member", backupId: null, createdBy: "admin" });
    await setDoc(doc(db, "announcements", "a1"), { groupId: G, title: "Hi", body: "x", authorId: "admin", requireAck: true, audience: "all", targetUserIds: [], pinned: false });
  });
});

const as = (uid: string, email = `${uid}@example.com`) => env.authenticatedContext(uid, { email, email_verified: true }).firestore();

describe("users", () => {
  it("lets users create and edit only their own profile", async () => {
    await assertSucceeds(setDoc(doc(as("member"), "users/member"), { displayName: "M", email: "member@example.com", createdAt: serverTimestamp() }));
    await assertFails(setDoc(doc(as("member"), "users/other"), { displayName: "M", email: "member@example.com" }));
    await assertFails(setDoc(doc(as("member"), "users/member"), { displayName: "M", email: "spoof@example.com" }));
    await assertFails(updateDoc(doc(as("member"), "users/member"), { role: "admin" }));
  });
  it("notifications are private and server-created", async () => {
    await assertFails(setDoc(doc(as("member"), "users/member/notifications/n1"), { title: "x", read: false }));
    await assertFails(getDocs(collection(as("admin"), "users/member/notifications")));
  });
});

describe("groups & memberships", () => {
  it("only members read a group and only admins edit it", async () => {
    await assertSucceeds(getDoc(doc(as("member"), `groups/${G}`)));
    await assertFails(getDoc(doc(as("stranger"), `groups/${G}`)));
    await assertFails(updateDoc(doc(as("member"), `groups/${G}`), { name: "Hacked" }));
    await assertSucceeds(updateDoc(doc(as("admin"), `groups/${G}`), { name: "Sunday Choir" }));
    await assertFails(updateDoc(doc(as("admin"), `groups/${G}`), { ownerId: "admin" }));
  });
  it("clients can never write memberships (no self-promotion)", async () => {
    await assertFails(setDoc(doc(as("stranger"), `memberships/${G}_stranger`), { groupId: G, userId: "stranger", role: "owner" }));
    await assertFails(updateDoc(doc(as("member"), `memberships/${G}_member`), { role: "admin" }));
    await assertSucceeds(getDocs(query(collection(as("member"), "memberships"), where("groupId", "==", G))));
    await assertFails(getDocs(query(collection(as("stranger"), "memberships"), where("groupId", "==", G))));
  });
});

describe("events & responsibilities are server-only", () => {
  it("blocks client writes to occurrences and responsibilities", async () => {
    await assertFails(updateDoc(doc(as("admin"), "eventOccurrences/occ1"), { primaryId: "admin" }));
    await assertFails(setDoc(doc(as("member"), "responsibilities/x"), { userId: "member", groupId: G }));
    await assertFails(setDoc(doc(as("member"), "userSchedulingLocks/member"), { version: 1 }));
    await assertSucceeds(getDoc(doc(as("member"), "eventOccurrences/occ1")));
    await assertFails(getDoc(doc(as("stranger"), "eventOccurrences/occ1")));
  });
});

describe("tasks", () => {
  const task = (over: Record<string, unknown> = {}) => ({ occurrenceId: "occ1", eventId: "e1", groupId: G, title: "Print booklets", notes: null, assigneeId: "member", assigneeName: "member", dueAt: null, priority: "normal", completed: false, createdBy: "admin", updatedBy: "admin", createdAt: serverTimestamp(), updatedAt: serverTimestamp(), ...over });
  it("managers create tasks; assignees can only toggle completion", async () => {
    await assertSucceeds(setDoc(doc(as("admin"), "eventTasks/t1"), task()));
    await assertFails(setDoc(doc(as("stranger"), "eventTasks/t2"), task({ createdBy: "stranger", updatedBy: "stranger" })));
    await assertFails(setDoc(doc(as("admin"), "eventTasks/t3"), task({ assigneeId: "stranger" })));
    await assertSucceeds(updateDoc(doc(as("member"), "eventTasks/t1"), { completed: true, updatedBy: "member", updatedAt: serverTimestamp() }));
  });
  it("non-manager non-assignee cannot edit", async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), "eventTasks/t9"), task({ assigneeId: "owner" }));
      await setDoc(doc(ctx.firestore(), "eventOccurrences/occ2"), { groupId: G, status: "upcoming", primaryId: "owner", backupId: null, createdBy: "owner" });
      await setDoc(doc(ctx.firestore(), "eventTasks/t10"), task({ occurrenceId: "occ2", assigneeId: "owner" }));
    });
    await assertFails(updateDoc(doc(as("member"), "eventTasks/t10"), { title: "Changed", updatedBy: "member" }));
    await assertFails(deleteDoc(doc(as("member"), "eventTasks/t10")));
  });
});

describe("attendance, feedback, availability", () => {
  it("members RSVP only for themselves", async () => {
    const rsvp = { occurrenceId: "occ1", groupId: G, userId: "member", displayName: "m", rsvp: "going", updatedAt: serverTimestamp() };
    await assertSucceeds(setDoc(doc(as("member"), "eventAttendance/occ1_member"), rsvp));
    await assertFails(setDoc(doc(as("member"), "eventAttendance/occ1_admin"), { ...rsvp, userId: "admin" }));
    await assertFails(setDoc(doc(as("stranger"), "eventAttendance/occ1_stranger"), { ...rsvp, userId: "stranger" }));
    await assertFails(setDoc(doc(as("member"), "eventAttendance/occ1_member"), { ...rsvp, attended: true }));
  });
  it("feedback only on completed events", async () => {
    const fb = { occurrenceId: "done1", groupId: G, userId: "member", displayName: "m", rating: 5, comment: "Great", createdAt: serverTimestamp() };
    await assertSucceeds(setDoc(doc(as("member"), "eventFeedback/done1_member"), fb));
    await assertFails(setDoc(doc(as("member"), "eventFeedback/occ1_member"), { ...fb, occurrenceId: "occ1" }));
    await assertFails(setDoc(doc(as("member"), "eventFeedback/done1_member"), { ...fb, rating: 9 }));
  });
  it("weekly availability is owner-writable", async () => {
    await assertSucceeds(setDoc(doc(as("member"), "memberAvailability/member"), { timezone: "UTC", windows: { "1": [{ start: "09:00", end: "17:00" }] }, updatedAt: serverTimestamp() }));
    await assertFails(setDoc(doc(as("member"), "memberAvailability/admin"), { timezone: "UTC", windows: {} }));
  });
});

describe("announcements", () => {
  const ann = { groupId: G, groupName: "Choir", title: "Venue", body: "Hall B", authorId: "admin", authorName: "a", requireAck: true, audience: "all", targetUserIds: [], pinned: false, eventId: null, createdAt: serverTimestamp(), updatedAt: serverTimestamp(), seenCount: 0, ackCount: 0, targetCount: 0, ackReminderSent: false };
  it("only admins post; counters cannot be faked", async () => {
    await assertSucceeds(setDoc(doc(as("admin"), "announcements/a2"), ann));
    await assertFails(setDoc(doc(as("member"), "announcements/a3"), { ...ann, authorId: "member" }));
    await assertFails(setDoc(doc(as("admin"), "announcements/a4"), { ...ann, ackCount: 99 }));
  });
  it("members acknowledge for themselves; acknowledgment cannot be withdrawn", async () => {
    const r = { announcementId: "a1", groupId: G, userId: "member", displayName: "m", seen: true, seenAt: serverTimestamp(), acknowledged: false, acknowledgedAt: null };
    await assertSucceeds(setDoc(doc(as("member"), "announcementReceipts/a1_member"), r));
    await assertSucceeds(updateDoc(doc(as("member"), "announcementReceipts/a1_member"), { acknowledged: true, acknowledgedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(as("member"), "announcementReceipts/a1_member"), { acknowledged: false }));
    await assertFails(setDoc(doc(as("member"), "announcementReceipts/a1_admin"), { ...r, userId: "admin" }));
    await assertSucceeds(getDocs(query(collection(as("admin"), "announcementReceipts"), where("groupId", "==", G), where("announcementId", "==", "a1"))));
    await assertFails(getDocs(query(collection(as("member"), "announcementReceipts"), where("groupId", "==", G), where("announcementId", "==", "a1"))));
  });
});
