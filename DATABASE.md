# Firestore database design

All timestamps are Firestore `Timestamp` (UTC instants). Wall-clock semantics (recurrence, DST) are evaluated in
each event's IANA `timezone` with the `timezone` package. Ids are stable and deterministic where uniqueness matters
(`{groupId}_{uid}`, `{occurrenceId}_{uid}`, `{eventId}_{originalStartMillis}`, invite code = document id).

**Who writes what:** Gather runs on the free Spark plan, so there is no server. Every document is written by a
member's app (`lib/backend/` or a repository), and `firebase/firestore.rules` decides who may write each document
and which fields.

## Collections

| Collection | Id | Written by | Purpose / key fields |
| --- | --- | --- | --- |
| `users` | uid | self (anyone signed in may fetch one profile by id, or search by exact email with limit 1; listing is denied) | `displayName, email, photoUrl (inline JPEG data URI), bio, phone, timezone, notificationPrefs{push,events,responsibilities,tasks,announcements,availability,reports,groups}` |
| `users/{uid}/notifications` | auto / dedupe key | any co-member (create only); owner marks read | `type, category, title, body, route, groupId, senderId, read, createdAt` |
| `groups` | auto | creator; admins edit details; members bump `memberCount` / reliability badge | `name, type, description, photoUrl, ownerId, memberCount, reliabilityScore, reliabilityUpdatedAt, settings{confirmationLeadHours, membersCanCreateEvents}` |
| `memberships` | `{groupId}_{uid}` | self (joining with a valid invitation, or as creator), admins (roles, removal) | `groupId, userId, role(owner/admin/member), displayName, photoUrl, email, groupName, groupType, inviteId, joinedAt`. The source of truth for authorisation |
| `invitations` | **code** (code invites) / auto (email) | admins; joiners bump `useCount`; invitees accept/decline | `kind(code/email), code, email, groupId, status, maxUses, useCount, expiresAt, invitedByName` |
| `events` | auto | members (if the group allows) | Series: `groupId, title, description, location, startAt, endAt, timezone, recurrence{freq, interval, byWeekday[], until, count}, primaryId, backupId, reminderMinutes[], status, horizonEnd, createdBy` |
| `eventOccurrences` | `{eventId}_{originalStartMs}` | organiser/admins (schedule); members (rescue flags, counters, claim/handover for themselves, missed) | Instances: times, `status (upcoming/completed/cancelled/missed)`, `primaryId/Name, backupId/Name, responsibilityStatus (awaiting_confirmation/confirmed/at_risk/replacement_needed/reassigned), confirmationDeadline, confirmedAt, confirmedOnTime, rescue{…}, pendingHandoverId, isException`, counters |
| `responsibilities` | `{occurrenceId}_{primary\|backup}` | members (written with the occurrence) | Personal index for the agenda: `userId, occurrenceId, eventId, groupId, groupName, title, location, role, startAt, endAt, status, active` |
| `userSchedulingLocks` | uid | any signed-in member (in assignment transactions) | `items{ "{occId}_{role}": {s, e, occ, role, groupId} }`. Each person's active responsibility time ranges (times only, no titles), used for conflict detection |
| `responsibilityHandovers` | auto | holder requests; target accepts/rejects | `occurrenceId, role, fromUserId, toUserId, reason, status(pending/accepted/rejected/cancelled/expired), responseNote` |
| `eventAttendance` | `{occurrenceId}_{uid}` | self (RSVP with event copies); reporter (attended / walk-ins) | `rsvp(going/maybe/declined), attended, walkIn`, copies `title, groupName, location, startAt, endAt` |
| `eventTasks` | auto | managers; assignee toggles completion | `occurrenceId, groupId, title, notes, assigneeId/Name, dueAt, priority, completed, completedBy/At, dueSoonNotified, overdueNotified` |
| `eventReports` | occurrenceId | lead, backup, organiser or admin | `summary, problems, completedTasks[], unfinishedTasks[], attendedCount, submittedBy/Name, submittedAt, late` |
| `eventFeedback` | `{occurrenceId}_{uid}` | self (completed events only) | `rating 1-5, comment` |
| `memberAvailability` | uid | self | `timezone, windows{"1".."7": [{start:"HH:mm", end}]}` |
| `availabilityProposals` | auto | members create; any member's app refreshes `results`; organiser finalises | `title, durationMinutes, timezone, rangeStart/End, slots[≤20], deadline, status, results{…}, finalSlot, eventId` |
| `availabilityResponses` | `{proposalId}_{uid}` | self | `answers{slotIndex: yes/maybe/no}` |
| `announcements` | auto | admins; members' apps keep counters | `title, body, authorId, requireAck, audience(all/selected), targetUserIds[≤100], pinned, seenCount, ackCount, targetCount, ackReminderSent` |
| `announcementReceipts` | `{announcementId}_{uid}` | self | `seen, seenAt, acknowledged, acknowledgedAt` (acknowledgment is one-way) |
| `activityLogs` | auto | members (`actorId` must be the caller) | Group activity + responsibility history: `groupId, occurrenceId, type, message, actorId, actorName, meta{…}` |

The personal agenda is not a stored collection. The app merges four realtime queries
(`responsibilities`, `eventAttendance`, `eventTasks` and `responsibilityHandovers` for the user).

## Relationships

```
groups 1─* memberships *─1 users
groups 1─* events 1─* eventOccurrences 1─(0..2) responsibilities ─1 users
users 1─1 userSchedulingLocks (mirror of the user's active responsibilities)
eventOccurrences 1─* eventTasks / eventAttendance / eventFeedback / responsibilityHandovers / activityLogs
eventOccurrences 1─0..1 eventReports
groups 1─* availabilityProposals 1─* availabilityResponses
groups 1─* announcements 1─* announcementReceipts
```

## Recurrence strategy

A series is expanded into `eventOccurrences` for a rolling 180-day horizon, at most 100 per write. The maintenance pass
(any member's app) tops it up when the horizon is less than 150 days ahead. Occurrence ids come from the *original*
start, so regenerating a series keeps the ids, and the tasks and RSVPs attached to them, stable. Editing one occurrence
marks it `isException`, and later series edits leave it alone. Monthly rules on the 29th–31st clamp to the month end.

## Conflict detection (concurrency-safe, no server)

The client SDK cannot run queries inside a transaction. So each person's active responsibilities are mirrored in one
document, `userSchedulingLocks/{uid}` (`lib/backend/schedule_book.dart`). Every assignment transaction works like this:

1. It **reads** the lock document of every person involved (old and new holders).
2. It checks half-open overlap (`aStart < bEnd && bStart < aEnd`) for every candidate occurrence.
3. It **writes** the responsibility documents, the occurrence, and the updated lock documents.

Two simultaneous assignments for the same person touch the same lock document. Firestore commits one and retries the
other, and the retry sees the first booking and reports the conflict. `rules-tests` verifies this with three
concurrent clients against the emulator: exactly one commits.

Lock entries are added and removed in the same transactions that change responsibilities (assign, claim, handover,
cancel, complete, leave, delete). As a safety net, each user's app reconciles its own lock against its active
responsibilities during the maintenance pass.

## Security rules summary (`firebase/firestore.rules`)

- Membership is checked with `exists(/memberships/{groupId}_{uid})`; roles come from that document only.
- Joining needs a valid invitation, checked in the rules: code active, not expired, under its use limit and bumped in
  the same transaction; or an email invitation for the caller's verified address.
- Schedule fields of events/occurrences can only be changed by the organiser or an admin. Other members may only
  change the lead/backup to *themselves* (claim / accept a handover) or release a role they hold.
- Notifications can be created only for co-members, with `senderId` = caller. A deterministic id makes a second
  delivery an update, which is denied, so each notification is delivered at most once.
- Writes are key-whitelisted and validated (types, lengths, enums, ids that embed `request.auth.uid`).
- List queries include `groupId` (or the user's own id) so the rules can be proven.
- Large transactions (a recurring event with 100 occurrences) only look up the same few documents, which keeps them
  inside Firestore's per-request access limit. This is verified in `rules-tests`.

Trade-off: with no server, a modified client run by a *group member* could write inconsistent derived data, such as
counters, rescue flags or responsibility index entries. It still cannot change another group's data, give
responsibilities to other people, or change the schedule unless it is the organiser or an admin.

## Indexes

All composite indexes are declared in `firebase/firestore.indexes.json` (39). Every client query is scoped by
`groupId` or by the user's own id.

## Initialization & migrations

No seeding is required. Profiles are created on registration (or first sign-in), and groups by `createGroup`.
Schema changes should be additive, and readers tolerate missing fields (`lib/core/utils/firestore_x.dart`).

## Pagination & limits

Notifications are loaded 30 at a time, event history in cursor pages of 20, and activity as the latest 5–30 per group.
Announcements show 30 per group. Arrays are bounded: slots ≤20, targetUserIds ≤100, reminderMinutes ≤4.
Photos are ≤180 KB data URIs, and lock items are capped at 600 per user.
