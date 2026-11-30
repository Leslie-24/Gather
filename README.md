# Gather

Calm, accountable coordination for families, church choirs, cooperatives and class committees.
Gather is a Flutter + Firebase Android app that runs entirely on the **free Firebase Spark plan**:
no Cloud Functions, no Cloud Storage, no billing account.

## Features

| Area | What it does |
| --- | --- |
| Authentication | Register, login, email verification, password reset, session persistence, protected routes, profile + photo, account deletion |
| Groups | Create (Family / Church choir / Cooperative / Class committee / Other), edit, invite by 8-char code, share link (`gather://open/join?code=…`) or email, join, leave, remove members, owner / admin / member roles, ownership transfer |
| Events | Create / view / edit / cancel / delete, recurring (daily, weekly on chosen weekdays, monthly, every *N*, until / count), edit one occurrence or the whole series, reminders, RSVP, month / week / day calendars |
| Cross-group conflict detection | Blocks overlapping responsibilities across **all** of a member's groups (recurring occurrences, backups, events crossing midnight). Concurrency-safe: a Firestore transaction on each person's scheduling-lock document |
| Unified agenda | Responsibilities, RSVPs, assigned tasks and pending handovers merged in realtime, filterable by date, group, role and status |
| 1 · Responsibility handover | Request → explicit acceptance / rejection → conflict re-check → history + notifications |
| 2 · Event task checklist | Create / edit / delete / assign tasks with deadlines and priority, completion, overdue, readiness progress |
| 3 · Automatic responsibility rescue | Confirmation request → reminder → **At Risk** → admin + backup escalation → **Replacement Needed** → claim / reassign (**Reassigned**); idempotent, no duplicate notifications |
| 4 · Group availability finder | Weekly availability, polls with Yes / Maybe / No, heatmap, overlap scoring against existing commitments, best-time suggestions, finalise → creates the event |
| 5 · Completion & accountability reports | Mark complete, summary, problems, completed / unfinished tasks, attendance, submitter + timestamp, member feedback, history; Upcoming / Completed / Cancelled / Missed |
| 6 · Reliability dashboard | Totals, completion, confirmation and attendance rates, outstanding / overdue tasks, last-minute replacements, 8-week trend chart — computed from Firestore records |
| 7 · Announcement acknowledgment | Admin announcements to all or selected members, pin, require acknowledgment, Acknowledged / Seen / Not yet seen tracking, reminders |
| Notifications | In-app center (read / unread, mark all read, pagination, per-category preferences, deep links) shown as Android system notifications; on-device event reminders |

## How it works without a server

Everything that used to be a Cloud Function now runs in the app (`lib/backend/`), directly against Firestore:

- **Actions** (create event, assign, handover, join group, …) are Firestore transactions/batches. The security rules
  (`firebase/firestore.rules`) decide who may write what; the app enforces the business rules.
- **Conflict detection**: `userSchedulingLocks/{uid}` holds each person's active responsibility time ranges. Every
  assignment transaction reads it, checks for overlap and writes it back, so two simultaneous bookings of the same
  person cannot both succeed (tested against the emulator with three concurrent clients).
- **Scheduled jobs** (rescue escalation, task deadlines, missed events, acknowledgment reminders, topping up
  recurring series, reliability badge) run as a *maintenance pass* on members' devices — on app start, on resume,
  every 15 minutes while open, and from an Android WorkManager background task (~every 15 min, OS permitting).
  Each step is claimed in a transaction and notifications use deterministic ids, so several devices running it at
  once never double-act.
- **Notifications**: members' apps write to the recipient's `users/{uid}/notifications`; the recipient's device shows
  new entries as system notifications (foreground listener + background worker). Event reminders are scheduled
  locally on the device.
- **Photos** are small JPEG data URIs stored in Firestore (Cloud Storage needs the paid plan for new projects).

Trade-offs of the free design are listed in [PROGRESS.md](PROGRESS.md).

## Technology

- **Flutter 3.47 / Dart 3.13**, Material 3, Riverpod 3, GoRouter 18, fl_chart, flutter_local_notifications,
  workmanager, timezone, Manrope (bundled variable font)
- **Firebase (Spark plan)**: Authentication, Cloud Firestore (offline persistence), Analytics, Crashlytics
- Tests: `flutter_test`, `fake_cloud_firestore`, `firebase_auth_mocks`, `integration_test`; security rules:
  Vitest + Firestore emulator + `@firebase/rules-unit-testing` (`rules-tests/`)

Models are hand-written (`fromDoc`) instead of Freezed/json_serializable: they are small, read-only views of Firestore
documents and this avoids a build_runner step.

## Getting started

```bash
flutter pub get
cd rules-tests && npm install && cd ..     # only for the security-rules tests / Firebase CLI
```

1. Connect Firebase — see [FIREBASE_SETUP.md](FIREBASE_SETUP.md) (`google-services.json`, Email/Password sign-in,
   deploy rules + indexes). No billing account is needed.
2. Run on a device: `flutter run`
3. Build an APK — see [DEPLOYMENT.md](DEPLOYMENT.md).

Without `android/app/google-services.json` the app still builds and opens a "Firebase setup required" screen.

### Run it on a computer (Chrome)

1. Firebase console → Project settings → **Your apps → Add app → Web** (`</>`), nickname "Gather Web". Skip hosting.
2. Copy `firebase_web.example.json` to `firebase_web.json` and paste the `apiKey` and `appId` the console shows.
   That file is git-ignored.
3. `flutter run -d chrome --dart-define-from-file=firebase_web.json`

In the browser everything works except Android system notifications and the background worker. Notifications
still appear in the in-app bell, and the maintenance pass runs while the tab is open.

## Development commands

```bash
dart format -l 160 lib test integration_test
flutter analyze
flutter test                         # unit, backend-service and widget tests
cd rules-tests && npm test           # security rules on the Firestore emulator (needs Java)
flutter build apk --release
```

## Folder structure

```
lib/
  main.dart                      bootstrap (Firebase, Crashlytics, Riverpod)
  app/                           app.dart, router/ (GoRouter + 5-tab shell), theme/ (design system)
  backend/                       the on-device backend: groups, events, responsibilities, reports,
                                 availability, hooks (former triggers), maintenance (former schedules),
                                 schedule_book (conflict locks), notify, gather_backend (dispatcher)
  core/                          errors/, services/ (Firebase, notifications, background worker, timezone), utils/, widgets/
  features/<feature>/{data,domain,presentation}
    authentication, home, calendar, agenda, groups, events, responsibilities,
    tasks, availability, announcements, reports, notifications, profile
firebase/                        firestore.rules, firestore.indexes.json
rules-tests/                     security-rules tests (Node, Firestore emulator)
design/                          Google Stitch reference screens + design system (Botanical Precision)
test/ integration_test/
```

Further docs: [DATABASE.md](DATABASE.md) · [TESTING.md](TESTING.md) · [DEPLOYMENT.md](DEPLOYMENT.md) · [PROGRESS.md](PROGRESS.md)
