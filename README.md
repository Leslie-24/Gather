# Gather

Calm, accountable coordination for families, church choirs, cooperatives and class committees.
Gather is a Flutter + Firebase Android app (same stack and Firebase setup approach as Classync).

## Features

| Area | What it does |
| --- | --- |
| Authentication | Register, login, email verification, password reset, session persistence, protected routes, profile + photo, account deletion |
| Groups | Create (Family / Church choir / Cooperative / Class committee / Other), edit, invite by 8-char code, share link (`gather://open/join?code=…`) or email, join, leave, remove members, owner / admin / member roles, ownership transfer |
| Events | Create / view / edit / cancel / delete, recurring (daily, weekly on chosen weekdays, monthly, every *N*, until / count), edit one occurrence or the whole series, reminders, RSVP, month / week / day calendars |
| Cross-group conflict detection | Backend (Cloud Functions + Firestore transaction + per-user scheduling lock) blocks overlapping responsibilities across **all** of a member's groups, including recurring occurrences and events crossing midnight |
| Unified agenda | Responsibilities, RSVPs, assigned tasks and pending handovers merged in realtime, filterable by date, group, role and status |
| 1 · Responsibility handover | Request → explicit acceptance / rejection → conflict re-check → history + notifications |
| 2 · Event task checklist | Create / edit / delete / assign tasks with deadlines and priority, completion, overdue, readiness progress |
| 3 · Automatic responsibility rescue | Scheduled function: confirmation request → reminder → **At Risk** → admin + backup escalation → **Replacement Needed** → claim / reassign (**Reassigned**); idempotent, no duplicate notifications |
| 4 · Group availability finder | Weekly availability, polls with Yes / Maybe / No, heatmap, overlap scoring against existing commitments, best-time suggestions, finalise → creates the event |
| 5 · Completion & accountability reports | Mark complete, summary, problems, completed / unfinished tasks, attendance, submitter + timestamp, member feedback, history; Upcoming / Completed / Cancelled / Missed |
| 6 · Reliability dashboard | Totals, completion, confirmation and attendance rates, outstanding / overdue tasks, last-minute replacements, 8-week trend chart — computed from Firestore records |
| 7 · Announcement acknowledgment | Admin announcements to all or selected members, pin, require acknowledgment, Acknowledged / Seen / Not yet seen tracking, reminders |
| Notifications | FCM push + in-app center (read / unread, mark all read, pagination, preferences per category, deep links), Android channels |

## Technology

- **Flutter 3.47 / Dart 3.13**, Material 3, Riverpod 3, GoRouter 18, fl_chart, flutter_local_notifications, Manrope (bundled variable font)
- **Firebase**: Authentication, Cloud Firestore (offline persistence), Storage, Cloud Messaging, Cloud Functions (TypeScript, Node 22, v2 API), Analytics, Crashlytics, App Check
- Tests: `flutter_test`, `integration_test`, `fake_cloud_firestore`, `firebase_auth_mocks`; Functions: Vitest + Firebase Emulator Suite + `@firebase/rules-unit-testing`

Models are hand-written (`fromDoc`) instead of Freezed/json_serializable: they are small, read-only views of Firestore documents and this avoids a build_runner step.

## Getting started

```bash
flutter pub get
cd functions && npm install && cd ..
```

1. Connect Firebase — see [FIREBASE_SETUP.md](FIREBASE_SETUP.md) (`google-services.json`, rules, indexes, functions).
2. Run on a device: `flutter run`
3. Build an APK — see [DEPLOYMENT.md](DEPLOYMENT.md).

Without `android/app/google-services.json` the app still builds and opens a "Firebase setup required" screen instead of crashing.

## Development commands

```bash
dart format lib test integration_test
flutter analyze
flutter test                                   # unit + widget tests
cd functions && npm run build                  # type-check & compile functions
cd functions && npm run test:unit              # pure business-logic tests
cd functions && npm run test:emulator          # Firestore emulator: services + security rules
flutter build apk --release
```

## Folder structure

```
lib/
  main.dart                      bootstrap (Firebase, Crashlytics, App Check, Riverpod)
  app/                           app.dart, router/ (GoRouter + 5-tab shell), theme/ (design system)
  core/                          errors/, services/ (Firebase, push, timezone), utils/, widgets/
  features/<feature>/{data,domain,presentation}
    authentication, home, calendar, agenda, groups, events, responsibilities,
    tasks, availability, announcements, reports, notifications, profile
functions/src/
  core/ groups/ events/ scheduling/ responsibilities/ availability/ reports/ notifications/ triggers/
  index.ts                       callable, trigger and scheduled function exports
firebase/                        firestore.rules, firestore.indexes.json, storage.rules
design/                          Google Stitch reference screens + design system (Botanical Precision)
test/ integration_test/ functions/test/
```

Further docs: [DATABASE.md](DATABASE.md) · [TESTING.md](TESTING.md) · [PROGRESS.md](PROGRESS.md)
