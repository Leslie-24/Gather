/**
 * Seeds the LOCAL Firebase emulators with a realistic demo (screenshots / demo video).
 * Never touches the real project.
 *
 *   cd rules-tests
 *   npx firebase emulators:start --only auth,firestore --project gather-2b999 --config ../firebase.json
 *   node scripts/seed-demo.cjs            # in a second terminal
 *
 * Then run the app against the emulators:
 *   flutter run --dart-define=USE_EMULATORS=true
 * and sign in as  elena@gather.demo / gatherdemo1
 */
const { initializeTestEnvironment } = require("@firebase/rules-unit-testing");
const { doc, setDoc, Timestamp } = require("firebase/firestore");

const PROJECT = process.env.PROJECT || "gather-2b999";
const AUTH = "http://127.0.0.1:9099";
const H = 3600000, D = 24 * H;
const ts = (ms) => Timestamp.fromMillis(ms);

function at(dayOffset, hour, minute = 0) {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  d.setDate(d.getDate() + dayOffset);
  d.setHours(hour, minute);
  return d.getTime();
}

async function authUser(email, name) {
  const r = await fetch(`${AUTH}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo`, {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email, password: "gatherdemo1", displayName: name, returnSecureToken: true }),
  }).then((x) => x.json());
  if (!r.localId) throw new Error(`signUp ${email}: ${JSON.stringify(r)}`);
  await fetch(`${AUTH}/identitytoolkit.googleapis.com/v1/projects/${PROJECT}/accounts:update`, {
    method: "POST", headers: { "Content-Type": "application/json", Authorization: "Bearer owner" },
    body: JSON.stringify({ localId: r.localId, emailVerified: true, displayName: name }),
  });
  return r.localId;
}

(async () => {
  await fetch(`${AUTH}/emulator/v1/projects/${PROJECT}/accounts`, { method: "DELETE" });
  const env = await initializeTestEnvironment({ projectId: PROJECT, firestore: { host: "127.0.0.1", port: 8080 } });
  await env.clearFirestore();

  const people = {
    elena: ["elena@gather.demo", "Elena Rostova"],
    marcus: ["marcus@gather.demo", "Marcus Habimana"],
    aisha: ["aisha@gather.demo", "Aisha Uwase"],
    daniel: ["daniel@gather.demo", "Daniel Mugisha"],
    grace: ["grace@gather.demo", "Grace Ingabire"],
  };
  const U = {};
  for (const [k, [email, name]] of Object.entries(people)) U[k] = { uid: await authUser(email, name), email, name };

  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const put = (path, data) => setDoc(doc(db, path), data);
    const locks = {}; // uid -> items
    const lock = (u, occ, role, s, e, groupId) => ((locks[u] ??= {})[`${occ}_${role}`] = { s, e, occ, role, groupId });

    for (const u of Object.values(U)) {
      await put(`users/${u.uid}`, {
        displayName: u.name, email: u.email, photoUrl: null, bio: null, phone: null, timezone: "Africa/Kigali",
        notificationPrefs: { push: true, events: true, responsibilities: true, tasks: true, announcements: true, availability: true, reports: true, groups: true },
        createdAt: ts(at(-60, 9)), updatedAt: ts(at(-1, 9)),
      });
    }

    const groups = {
      choir: { name: "Sunday Choir", type: "choir", owner: "elena", members: ["elena", "aisha", "daniel", "grace", "marcus"], desc: "St. Michael parish choir — rehearsals, services and concerts.", score: 92.5 },
      family: { name: "Rostova Family", type: "family", owner: "elena", members: ["elena", "marcus", "grace"], desc: "Family dinners, visits and birthdays.", score: 88 },
      coop: { name: "Kimironko Cooperative", type: "cooperative", owner: "marcus", members: ["marcus", "elena", "aisha", "daniel"], desc: "Savings cooperative — monthly meetings and market days.", score: 79.4 },
    };
    for (const [gid, g] of Object.entries(groups)) {
      await put(`groups/${gid}`, { name: g.name, type: g.type, description: g.desc, photoUrl: null, ownerId: U[g.owner].uid, memberCount: g.members.length, reliabilityScore: g.score, reliabilityUpdatedAt: ts(Date.now()), settings: { confirmationLeadHours: 24, membersCanCreateEvents: true }, createdAt: ts(at(-50, 10)), updatedAt: ts(at(-2, 10)) });
      for (const m of g.members) {
        const role = m === g.owner ? "owner" : (gid === "choir" && m === "aisha") ? "admin" : "member";
        await put(`memberships/${gid}_${U[m].uid}`, { groupId: gid, userId: U[m].uid, role, displayName: U[m].name, photoUrl: null, email: U[m].email, groupName: g.name, groupType: g.type, inviteId: null, joinedAt: ts(at(-45, 10)) });
      }
    }

    let n = 0;
    async function event({ gid, title, location = "", start, hours = 2, primary, backup, status = "upcoming", rs, creator, going = [], tasks = [], report, isRecurring = false, confirmedAt }) {
      const g = groups[gid];
      const eid = `ev${++n}`, oid = `${eid}_${start}`, end = start + hours * H;
      const base = { eventId: eid, groupId: gid, groupName: g.name, title, description: "", location, timezone: "Africa/Kigali", isRecurring, reminderMinutes: [60, 1440], createdBy: U[creator ?? g.owner].uid };
      const p = primary ? U[primary] : null, b = backup ? U[backup] : null;
      const responsibilityStatus = rs ?? (p ? "confirmed" : "replacement_needed");
      await put(`events/${eid}`, { ...base, startAt: ts(start), endAt: ts(end), recurrence: { freq: isRecurring ? "weekly" : "none", interval: 1, byWeekday: [], until: null, count: null }, primaryId: p?.uid ?? null, primaryName: p?.name ?? null, backupId: b?.uid ?? null, backupName: b?.name ?? null, status: "active", createdByName: U[creator ?? g.owner].name, horizonEnd: ts(start + 180 * D), createdAt: ts(start - 10 * D), updatedAt: ts(start - 10 * D) });
      const done = tasks.filter((t) => t.done).length;
      await put(`eventOccurrences/${oid}`, {
        ...base, startAt: ts(start), endAt: ts(end), originalStartAt: ts(start), isException: false, status,
        primaryId: p?.uid ?? null, primaryName: p?.name ?? null, backupId: b?.uid ?? null, backupName: b?.name ?? null,
        responsibilityStatus, confirmationDeadline: ts(start - 24 * H),
        confirmedAt: responsibilityStatus === "confirmed" || responsibilityStatus === "reassigned" || confirmedAt ? ts(start - 3 * D) : null,
        confirmedOnTime: responsibilityStatus === "confirmed" ? true : null,
        rescue: { requestSent: true, reminderSent: false, escalated: responsibilityStatus === "at_risk", replacementNeededNotified: false, requestSentAt: start - 6 * D },
        pendingHandoverId: null, taskCount: tasks.length, completedTaskCount: done,
        goingCount: going.length, maybeCount: 0, declinedCount: 0, attendedCount: report ? report.attended : 0,
        lastMinuteReplacements: 0, reportSubmitted: !!report, createdAt: ts(start - 10 * D), updatedAt: ts(start - 2 * D),
      });
      for (const [role, person] of [["primary", p], ["backup", b]]) {
        if (!person) continue;
        await put(`responsibilities/${oid}_${role}`, { userId: person.uid, occurrenceId: oid, eventId: eid, groupId: gid, groupName: g.name, title, location, role, startAt: ts(start), endAt: ts(end), status: role === "primary" ? responsibilityStatus : "standby", active: status === "upcoming", updatedAt: ts(Date.now()) });
        if (status === "upcoming") lock(person.uid, oid, role, start, end, gid);
      }
      for (const u of going) {
        await put(`eventAttendance/${oid}_${U[u].uid}`, { occurrenceId: oid, eventId: eid, groupId: gid, groupName: g.name, title, location, startAt: ts(start), endAt: ts(end), userId: U[u].uid, displayName: U[u].name, rsvp: "going", attended: report ? true : null, updatedAt: ts(Date.now()) });
      }
      let ti = 0;
      for (const t of tasks) {
        await put(`eventTasks/${oid}_t${++ti}`, { occurrenceId: oid, eventId: eid, groupId: gid, eventTitle: title, eventStartAt: ts(start), title: t.title, notes: null, assigneeId: t.who ? U[t.who].uid : null, assigneeName: t.who ? U[t.who].name : null, dueAt: t.due ? ts(t.due) : null, priority: t.critical ? "critical" : "normal", completed: !!t.done, completedAt: t.done ? ts(Date.now() - H) : null, completedBy: t.done ? U[t.who].uid : null, completedByName: t.done ? U[t.who].name : null, createdBy: U[g.owner].uid, updatedBy: U[g.owner].uid, createdAt: ts(start - 5 * D), updatedAt: ts(Date.now()) });
      }
      if (report) {
        await put(`eventReports/${oid}`, { occurrenceId: oid, eventId: eid, groupId: gid, groupName: g.name, title, startAt: ts(start), summary: report.summary, problems: report.problems ?? "", completedTasks: tasks.filter((t) => t.done).map((t, i) => ({ id: `t${i}`, title: t.title, assigneeName: t.who ? U[t.who].name : null })), unfinishedTasks: tasks.filter((t) => !t.done).map((t, i) => ({ id: `u${i}`, title: t.title, assigneeName: null })), attendedCount: report.attended, goingCount: going.length, late: false, submittedBy: p ? p.uid : U[g.owner].uid, submittedByName: p ? p.name : U[g.owner].name, submittedAt: ts(end + 2 * H) });
      }
      return oid;
    }

    // ---- upcoming ----
    const rehearsal = await event({ gid: "choir", title: "Choir Rehearsal", location: "St. Michael Hall", start: at(1, 18), primary: "elena", backup: "aisha", going: ["elena", "aisha", "daniel", "grace"], isRecurring: true,
      tasks: [{ title: "Print the carol booklets", who: "elena", due: at(1, 12), critical: true }, { title: "Tune the piano", who: "daniel", done: true }, { title: "Bring the music stands", who: "grace", due: at(1, 17) }] });
    const dinner = await event({ gid: "family", title: "Family Dinner", location: "Grandma's house", start: at(2, 12), primary: "elena", rs: "awaiting_confirmation", going: ["marcus", "grace"], tasks: [{ title: "Buy groceries", who: "marcus", due: at(2, 9) }] });
    await event({ gid: "coop", title: "Monthly Savings Meeting", location: "Kimironko Market Office", start: at(3, 10), primary: "marcus", backup: "elena", rs: "at_risk", going: ["elena", "aisha"] });
    await event({ gid: "choir", title: "Sunday Service", location: "St. Michael Parish", start: at(4, 9), hours: 2, primary: "aisha", backup: "elena", going: ["elena", "aisha", "grace", "daniel", "marcus"] });
    const setup = await event({ gid: "choir", title: "Concert Stage Setup", location: "Kigali Conference Hall", start: at(6, 14), hours: 3, primary: "daniel", creator: "elena", rs: "confirmed" });
    await event({ gid: "coop", title: "Market Day Stall", location: "Kimironko Market", start: at(8, 7), hours: 5, primary: null, rs: "replacement_needed" });
    await event({ gid: "choir", title: "Christmas Concert", location: "Kigali Conference Hall", start: at(13, 17), hours: 3, primary: "elena", backup: "aisha", going: ["elena", "aisha", "daniel", "grace", "marcus"],
      tasks: [{ title: "Confirm the sound engineer", who: "aisha", due: at(10, 12) }, { title: "Rehearse the solos", who: "grace" }] });

    // ---- past (feeds reports + reliability) ----
    const past = [
      ["choir", "Choir Rehearsal", -6, "elena", "completed", 5], ["choir", "Sunday Service", -4, "aisha", "completed", 5], ["family", "Family Dinner", -5, "elena", "completed", 3],
      ["coop", "Monthly Savings Meeting", -27, "marcus", "completed", 4], ["choir", "Choir Rehearsal", -13, "elena", "completed", 4], ["choir", "Sunday Service", -11, "daniel", "missed", 0],
      ["family", "Grandpa's Birthday", -18, "grace", "completed", 3], ["choir", "Choir Rehearsal", -20, "aisha", "completed", 5], ["coop", "Market Day Stall", -22, "daniel", "cancelled", 0],
      ["choir", "Choir Rehearsal", -34, "elena", "completed", 4], ["choir", "Sunday Service", -39, "grace", "completed", 5], ["family", "Family Dinner", -45, "elena", "completed", 3],
    ];
    let lastDone;
    for (const [gid, title, day, who, status, attended] of past) {
      const oid = await event({ gid, title, start: at(day, gid === "family" ? 12 : 18), primary: who, status, going: groups[gid].members.slice(0, Math.max(attended, 2)), confirmedAt: true,
        tasks: status === "completed" ? [{ title: "Prepare the room", who, done: true }, { title: "Share the minutes", who, done: true }] : [],
        report: status === "completed" ? { attended, summary: "Everyone came on time and the plan worked well. Notes shared in the group.", problems: day === -6 ? "The projector cable was missing; borrowed one from the office." : "" } : undefined });
      if (gid === "choir" && day === -6) lastDone = oid;
    }
    await put(`eventFeedback/${lastDone}_${U.grace.uid}`, { occurrenceId: lastDone, groupId: "choir", userId: U.grace.uid, displayName: U.grace.name, rating: 5, comment: "Great rehearsal — the new arrangement sounds lovely.", createdAt: ts(Date.now() - 4 * D), updatedAt: ts(Date.now() - 4 * D) });

    // ---- handover: Daniel asks Elena to take over the stage setup ----
    await put("responsibilityHandovers/h1", { occurrenceId: setup, eventId: setup.split("_")[0], groupId: "choir", groupName: "Sunday Choir", eventTitle: "Concert Stage Setup", startAt: ts(at(6, 14)), endAt: ts(at(6, 17)), role: "primary", fromUserId: U.daniel.uid, fromName: U.daniel.name, fromPhotoUrl: null, toUserId: U.elena.uid, toName: U.elena.name, reason: "I'm travelling to Musanze for work that weekend.", status: "pending", swapsWithOtherRole: false, createdAt: ts(Date.now() - 2 * H), respondedAt: null, responseNote: "" });

    for (const [u, items] of Object.entries(locks)) await put(`userSchedulingLocks/${u}`, { items, updatedAt: ts(Date.now()) });

    // ---- announcements ----
    await put("announcements/a1", { groupId: "choir", groupName: "Sunday Choir", title: "Robes for the Christmas Concert", body: "Please collect your cleaned robes from the vestry before Thursday's rehearsal and confirm you have them.", authorId: U.elena.uid, authorName: U.elena.name, requireAck: true, audience: "all", targetUserIds: [], pinned: true, eventId: null, seenCount: 3, ackCount: 2, targetCount: 4, ackReminderSent: false, createdAt: ts(Date.now() - 20 * H), updatedAt: ts(Date.now() - 20 * H) });
    for (const [u, ack] of [["aisha", true], ["grace", true], ["daniel", false]]) {
      await put(`announcementReceipts/a1_${U[u].uid}`, { announcementId: "a1", groupId: "choir", userId: U[u].uid, displayName: U[u].name, seen: true, seenAt: ts(Date.now() - 10 * H), acknowledged: ack, acknowledgedAt: ack ? ts(Date.now() - 9 * H) : null });
    }
    await put("announcements/a2", { groupId: "coop", groupName: "Kimironko Cooperative", title: "Contributions due Friday", body: "Monthly contributions are due this Friday. Mobile money details are in the group description.", authorId: U.marcus.uid, authorName: U.marcus.name, requireAck: false, audience: "all", targetUserIds: [], pinned: false, eventId: null, seenCount: 2, ackCount: 0, targetCount: 3, ackReminderSent: false, createdAt: ts(Date.now() - 2 * D), updatedAt: ts(Date.now() - 2 * D) });

    // ---- availability poll ----
    const slots = [at(16, 18), at(17, 18), at(18, 10)];
    const members = ["elena", "aisha", "daniel", "grace", "marcus"];
    const grid = [{ elena: "yes", aisha: "yes", daniel: "maybe", grace: "yes", marcus: "no" }, { elena: "yes", aisha: "conflict", daniel: "yes", grace: "yes", marcus: "likely" }, { elena: "maybe", aisha: "yes", daniel: "unknown", grace: "no", marcus: "yes" }];
    const results = {
      totalMembers: 5, responded: 4, bestSlotIndex: 1, memberNames: Object.fromEntries(members.map((m) => [U[m].uid, U[m].name])),
      slots: slots.map((s, i) => {
        const st = grid[i]; const vals = Object.values(st);
        const c = (k) => vals.filter((v) => v === k).length;
        return { index: i, start: s, end: s + 2 * H, available: c("yes"), maybe: c("maybe"), unavailable: c("no") + c("conflict"), conflicts: c("conflict"), likely: c("likely"), noResponse: c("likely") + c("unknown"), score: c("yes") + 0.5 * c("maybe") + 0.3 * c("likely"), members: Object.fromEntries(Object.entries(st).map(([k, v]) => [U[k].uid, v])) };
      }),
      suggestions: [{ start: at(17, 18), end: at(17, 20), available: 4, total: 5, availableUserIds: ["elena", "daniel", "grace", "marcus"].map((m) => U[m].uid) }, { start: at(16, 18), end: at(16, 20), available: 3, total: 5, availableUserIds: ["elena", "aisha", "grace"].map((m) => U[m].uid) }],
      computedAt: ts(Date.now()),
    };
    results.slots[1].score = 3.3; results.slots[0].score = 3.5; results.bestSlotIndex = 0;
    await put("availabilityProposals/p1", { groupId: "choir", groupName: "Sunday Choir", title: "Carol practice with the orchestra", description: "Two hours with the orchestra before the concert.", durationMinutes: 120, timezone: "Africa/Kigali", rangeStart: ts(at(15, 0)), rangeEnd: ts(at(19, 0)), slots: slots.map((s) => ({ start: ts(s), end: ts(s + 2 * H) })), deadline: ts(at(9, 18)), status: "open", createdBy: U.elena.uid, createdByName: U.elena.name, responseCount: 4, results, finalSlot: null, eventId: null, createdAt: ts(Date.now() - D) });
    await put(`memberAvailability/${U.elena.uid}`, { timezone: "Africa/Kigali", windows: { 1: [{ start: "17:00", end: "21:00" }], 2: [{ start: "17:00", end: "21:00" }], 3: [{ start: "17:00", end: "21:00" }], 4: [{ start: "17:00", end: "21:00" }], 6: [{ start: "09:00", end: "18:00" }], 7: [{ start: "08:00", end: "13:00" }] }, updatedAt: ts(Date.now()) });

    // ---- Elena's inbox + activity ----
    const inbox = [
      ["handover_request", "responsibilities", "Transfer request", "Daniel Mugisha asked you to take over as lead for \"Concert Stage Setup\" (Sunday Choir).", "/handover/h1", "choir", 2 * H, false],
      ["confirmation_request", "responsibilities", "Please confirm your responsibility", "Can you still lead \"Family Dinner\" (Rostova Family)? Tap to confirm or hand over.", `/occurrence/${dinner}`, "family", 5 * H, false],
      ["rescue_alert", "responsibilities", "You may need to step in", "\"Monthly Savings Meeting\" is unconfirmed. Tap to claim the lead role.", "/groups/coop", "coop", 9 * H, false],
      ["announcement", "announcements", "Sunday Choir: Robes for the Christmas Concert", "Please collect your cleaned robes… — acknowledgment requested", "/announcement/a1", "choir", 20 * H, true],
      ["task_assigned", "tasks", "New task for you", "Print the carol booklets · Choir Rehearsal", `/occurrence/${rehearsal}`, "choir", 26 * H, true],
    ];
    let i = 0;
    for (const [type, category, title, body, route, groupId, ago, read] of inbox) {
      await put(`users/${U.elena.uid}/notifications/n${++i}`, { type, category, title, body, route, groupId, senderId: U.daniel.uid, read, createdAt: ts(Date.now() - ago) });
    }
    const acts = [
      ["choir", "aisha", "responsibility_confirmed", "Aisha Uwase confirmed Sunday Service", 3 * H],
      ["choir", "daniel", "handover_requested", "Daniel Mugisha requested a handover of Concert Stage Setup to Elena Rostova", 2 * H],
      ["coop", "marcus", "event_created", "Marcus Habimana scheduled Market Day Stall", 30 * H],
      ["family", "grace", "member_joined", "Grace Ingabire joined the group", 4 * D],
      ["choir", "elena", "event_completed", "Elena Rostova filed the report for Choir Rehearsal", 5 * D],
    ];
    i = 0;
    for (const [groupId, who, type, message, ago] of acts) {
      await put(`activityLogs/act${++i}`, { groupId, actorId: U[who].uid, actorName: U[who].name, type, message, occurrenceId: null, eventId: null, meta: {}, createdAt: ts(Date.now() - ago) });
    }
  });
  await env.cleanup();
  console.log("Seeded. Sign in as elena@gather.demo / gatherdemo1");
})().catch((e) => { console.error(e); process.exit(1); });
