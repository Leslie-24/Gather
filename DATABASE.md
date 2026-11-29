# Firestore database design

All timestamps are Firestore `Timestamp` (UTC instants). Wall-clock semantics (recurrence, DST) are
evaluated in each event's IANA `timezone` with Luxon on the server. Ids are stable and deterministic where
uniqueness matters (`{groupId}_{uid}`, `{occurrenceId}_{uid}`, `{eventId}_{originalStartMillis}`).

**Who writes what:** documents marked *server* are written only by Cloud Functions (Admin SDK) — clients
are denied by the security rules. *client* documents are written directly by the app and fully validated
in `firebase/firestore.rules`.

## Collections

| Collection | Id | Writer | Purpose / key fields |
| --- | --- | --- | --- |
| `users` | uid | client (self) | `displayName, email, photoUrl, bio, phone, timezone, notificationPrefs{push,events,responsibilities,tasks,announcements,availability,reports,groups}` |
| `users/{uid}/devices` | FCM token | client (self) | `token, platform, updatedAt` |
| `users/{uid}/notifications` | auto / dedupe key | server (client may only set `read`) | `type, category, title, body, route, groupId, read, createdAt` |
| `groups` | auto | server create; admins update limited fields | `name, type, description, photoUrl, ownerId, memberCount, reliabilityScore, settings{confirmationLeadHours, membersCanCreateEvents}` |
| `memberships` | `{groupId}_{uid}` | server | `groupId, userId, role(owner/admin/member), displayName, photoUrl, email, groupName, groupType, joinedAt` — the source of truth for authorization |
| `invitations` | auto | server | `kind(code/email), code, email, groupId, status, maxUses, useCount, expiresAt, invitedByName` |
| `events` | auto | server | Series definition: `groupId, title, description, location, startAt, endAt, timezone, recurrence{freq, interval, byWeekday[], until, count}, primaryId, backupId, reminderMinutes[], status, horizonEnd, createdBy` |
| `eventOccurrences` | `{eventId}_{originalStartMs}` | server | Concrete instances (every event has ≥1): times, status (`upcoming/completed/cancelled/missed`), `primaryId/Name, backupId/Name, responsibilityStatus (awaiting_confirmation/confirmed/at_risk/replacement_needed/reassigned), confirmationDeadline, confirmedAt, confirmedOnTime, rescue{requestSent, requestSentAt, reminderSent, escalated, replacementNeededNotified}, remindersSent[], isException`, counters (`taskCount, completedTaskCount, goingCount, maybeCount, declinedCount, attendedCount, lastMinuteReplacements`) |
| `responsibilities` | `{occurrenceId}_{primary\|backup}` | server | Per-person index used for conflict checks and the agenda: `userId, occurrenceId, eventId, groupId, groupName, title, location, role, startAt, endAt, status, active` |
| `userSchedulingLocks` | uid | server | `version` — read+written in every assignment transaction to serialize concurrent assignments for the same person |
| `responsibilityHandovers` | auto | server | `occurrenceId, role, fromUserId, toUserId, reason, status(pending/accepted/rejected/cancelled/expired), responseNote` |
| `eventAttendance` | `{occurrenceId}_{uid}` | client RSVP; server enriches | `rsvp(going/maybe/declined), attended`, denormalised `title, groupName, location, startAt, endAt` |
| `eventTasks` | auto | client (managers; assignee toggles completion) | `occurrenceId, groupId, title, notes, assigneeId/Name, dueAt, priority, completed, completedBy/At, dueSoonNotified, overdueNotified` |
| `eventReports` | occurrenceId | server | `summary, problems, completedTasks[], unfinishedTasks[], attendedCount, submittedBy/Name, submittedAt, late` |
| `eventFeedback` | `{occurrenceId}_{uid}` | client (completed events only) | `rating 1-5, comment` |
| `memberAvailability` | uid | client (self) | `timezone, windows{"1".."7": [{start:"HH:mm", end}]}` |
| `availabilityProposals` | auto | server create; organiser may close | `title, durationMinutes, timezone, rangeStart/End, slots[≤20], deadline, status(open/finalized/closed), results{slots[], suggestions[], bestSlotIndex, memberNames}, finalSlot, eventId` |
| `availabilityResponses` | `{proposalId}_{uid}` | client (self) | `answers{slotIndex: yes/maybe/no}` |
| `announcements` | auto | client (admins) | `title, body, authorId, requireAck, audience(all/selected), targetUserIds[≤100], pinned`, server counters `seenCount, ackCount, targetCount, ackReminderSent` |
| `announcementReceipts` | `{announcementId}_{uid}` | client (self) | `seen, seenAt, acknowledged, acknowledgedAt` (acknowledgment is one-way) |
| `activityLogs` | auto | server | Group activity + responsibility history: `groupId, occurrenceId, type, message, actorName, meta{lastMinute,…}` |

The "personal agenda" is not a stored collection: the app merges four realtime queries
(`responsibilities`, `eventAttendance`, `eventTasks`, `responsibilityHandovers` for the user), which keeps it
consistent without fan-out writes.

## Relationships

```
groups 1─* memberships *─1 users
groups 1─* events 1─* eventOccurrences 1─(0..2) responsibilities ─1 users
eventOccurrences 1─* eventTasks / eventAttendance / eventFeedback / responsibilityHandovers / activityLogs
eventOccurrences 1─0..1 eventReports
groups 1─* availabilityProposals 1─* availabilityResponses
groups 1─* announcements 1─* announcementReceipts
```

## Recurrence strategy

Series are expanded into `eventOccurrences` for a rolling 180-day horizon (≤100 per write);
`extendRecurringSeries` tops this up daily. Occurrence ids derive from the *original* start, so regenerating a
series keeps ids (and their tasks / RSVPs) stable. Editing one occurrence marks it `isException` and later series
edits leave it untouched. Monthly rules on the 29th–31st clamp to the month end.

## Conflict detection (concurrency-safe)

`readConflicts()` runs inside the assignment transaction: it reads `userSchedulingLocks/{uid}` and the user's active
`responsibilities` whose `endAt` is after the earliest candidate start, checks half-open overlap
(`aStart < bEnd && bStart < aEnd`) for every candidate occurrence, then the write phase bumps the lock. Two concurrent
assignments for one person both touch the lock document, so one transaction is retried and sees the other's new
responsibility (verified by the emulator test "prevents simultaneous conflicting assignments").

## Security rules summary (`firebase/firestore.rules`)

- Membership is checked with `exists(/memberships/{groupId}_{uid})`; roles come from that document only.
- Server-only: groups (create/delete), memberships, invitations, events, occurrences, responsibilities, locks,
  handovers, reports, activity logs, notification creation.
- Client writes are key-whitelisted and validated (types, lengths, enums, ids that must embed `request.auth.uid`).
- List queries must include `groupId` (or the user's own id) so rules can be proven.
- Storage (`firebase/storage.rules`): avatars ≤5 MB images by their owner; group covers by admins; event attachments
  ≤15 MB by members; everything else denied.

## Indexes

All composite indexes are declared in `firebase/firestore.indexes.json` (40 indexes), including:
`responsibilities(userId, active, endAt)`, `eventOccurrences(groupId, startAt)`, `eventOccurrences(status, startAt)`,
`eventOccurrences(status, endAt)`, `eventTasks(assigneeId, completed, dueAt)`, `eventTasks(completed, dueAt)`,
`responsibilityHandovers(toUserId, status, createdAt desc)`, `announcements(groupId, createdAt desc)`,
`activityLogs(groupId, occurrenceId, createdAt desc)`.

## Initialization & migrations

No manual data seeding is required: profiles are created on registration (or on first sign-in), groups via
`createGroup`. Schema changes should be additive; readers tolerate missing fields (`lib/core/utils/firestore_x.dart`).
For breaking changes add a one-off callable / script under `functions/src` that migrates documents in batches,
deploy it, run it, then remove it.

## Pagination & limits

Notifications (load more by 30), event history (cursor pages of 20), activity (latest 5–30 per group),
announcements (30 per group). Arrays are bounded: slots ≤20, targetUserIds ≤100, reminderMinutes ≤4,
remindersSent ≤4.
