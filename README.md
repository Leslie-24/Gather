<p align="center">
  <img src="docs/poster.png" alt="Gather — coordinate with calm" width="100%">
</p>

<h1 align="center">Gather</h1>

<p align="center">
  <b>Calm, accountable coordination for families, church choirs, cooperatives and class committees: one agenda across all your groups, with clear responsibilities and no double-booking.</b>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-3.13-0175C2?logo=dart&logoColor=white" alt="Dart">
  <img src="https://img.shields.io/badge/Firebase-Auth%20%7C%20Firestore-FFCA28?logo=firebase&logoColor=black" alt="Firebase">
  <img src="https://img.shields.io/badge/State-Riverpod%203-00B4AB" alt="Riverpod">
  <img src="https://img.shields.io/badge/Navigation-GoRouter-6E40C9" alt="GoRouter">
  <img src="https://img.shields.io/badge/Android-7.0%2B-3DDC84?logo=android&logoColor=white" alt="Android">
  <img src="https://img.shields.io/badge/Cost-Free%20Spark%20plan-2E7D32" alt="Free plan">
</p>

<p align="center">
  <a href="#demo">Demo</a> ·
  <a href="#download">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#how-it-is-built">How it is built</a> ·
  <a href="#run-it-yourself">Run it yourself</a> ·
  <a href="#author">Author</a>
</p>

---

## Demo

[![Watch the demo](https://img.youtube.com/vi/RK4jR4GHJtU/maxresdefault.jpg)](https://www.youtube.com/watch?v=RK4jR4GHJtU)

One full journey: sign up → create a group and invite members → schedule a recurring event with a lead and a backup →
the app blocks a double-booking across groups → hand over a responsibility → tick off tasks → file the completion report
→ check the reliability dashboard.

## Download

<table>
  <tr>
    <td>
      <a href="https://github.com/Leslie-24/Gather/releases/latest"><img src="https://img.shields.io/badge/Download-APK%20v1.0.0-1F3A2D?style=for-the-badge&logo=android&logoColor=white" alt="Download the APK"></a>
      <br><br>
      Android 7.0 or newer. Open the APK on your phone and allow <i>Install unknown apps</i> when asked.
    </td>
    <td align="center">
      <img src="docs/download-qr.png" width="150" alt="QR code to the download"><br>
      <sub>Scan to download</sub>
    </td>
  </tr>
</table>

## Features

**Groups and people**
- Sign up, log in, email verification, password reset, profile photo, account deletion
- Groups for families, choirs, cooperatives and class committees, with owner / admin / member roles
- Invite by 8-character code, shareable link or email; leave, remove, promote and transfer ownership

**Events and your agenda**
- Events with recurrence (daily, weekly on chosen days, monthly, until a date or a number of times)
- Edit one occurrence or the whole series; RSVP; month, week and day calendars
- **Cross-group conflict detection**: nobody can be made responsible for two overlapping events, even in different
  groups. It stays correct when two people book the same person at the same moment
- **Unified agenda**: everything you lead, back up, attend or must do, across all your groups

**Seven accountability features**
1. **Responsibility handover**: request, accept or decline, with a conflict re-check and full history
2. **Event task checklist**: assign tasks with deadlines and priority, track readiness
3. **Automatic rescue**: confirmation request, then reminder, then *At Risk*, then the backup and admins are alerted, then *Replacement Needed*, then someone claims it
4. **Availability finder**: weekly availability, polls, a heatmap and best-time suggestions that become an event
5. **Completion reports**: summary, problems, finished and unfinished tasks, attendance, feedback
6. **Reliability dashboard**: completion, confirmation and attendance rates with an 8-week trend
7. **Announcement acknowledgment**: who acknowledged, who only saw it, who hasn't opened it

**Notifications**: in-app inbox, Android notifications, on-device event reminders, per-category settings.

## Screenshots

<p align="center">
  <img src="screenshots/login.png" width="200" alt="Sign in">
  <img src="screenshots/home.png" width="200" alt="Home">
  <img src="screenshots/agenda.png" width="200" alt="Unified agenda">
  <img src="screenshots/calendar.png" width="200" alt="Calendar">
</p>
<p align="center">
  <img src="screenshots/groups.png" width="200" alt="Groups">
  <img src="screenshots/group.png" width="200" alt="Group detail">
  <img src="screenshots/event.png" width="200" alt="Event and responsibilities">
  <img src="screenshots/tasks.png" width="200" alt="RSVP and task checklist">
</p>
<p align="center">
  <img src="screenshots/handover.png" width="200" alt="Handover request">
  <img src="screenshots/availability.png" width="200" alt="Availability finder">
  <img src="screenshots/reliability.png" width="200" alt="Reliability dashboard">
  <img src="screenshots/announcement.png" width="200" alt="Announcement receipts">
</p>
<p align="center">
  <img src="screenshots/notifications.png" width="200" alt="Notifications">
  <img src="screenshots/profile.png" width="200" alt="Profile">
</p>

## How it is built

| Layer | Technology |
| --- | --- |
| App | Flutter 3.47, Dart 3.13, Material 3, bundled Manrope font, design from Google Stitch ("Botanical Precision") |
| State management | Riverpod 3 (providers and notifiers, realtime Firestore streams) |
| Navigation | GoRouter 18: auth guards and a 5-tab shell (Home, Calendar, Agenda, Groups, Profile) |
| Backend | **Firebase on the free Spark plan**: Authentication and Cloud Firestore, plus Analytics and Crashlytics |
| Business logic | An on-device backend (`lib/backend/`): Firestore transactions and batches, protected by security rules |
| Notifications | `flutter_local_notifications`, plus a `workmanager` background task every ~15 min |
| Tests | 98 Flutter tests (unit, widget, backend services); 30 security-rules tests on the Firestore emulator |

**No paid server.** Everything that would normally live in Cloud Functions runs in the app:

- **Conflict checks** use a per-person lock document (`userSchedulingLocks/{uid}`) read and written in the same
  transaction, so simultaneous bookings can't both win. This is tested with three concurrent clients.
- **Scheduled jobs** (rescue, deadlines, missed events, reminders) run as a maintenance pass on members' devices.
- **Security** comes from the Firestore rules (`firebase/firestore.rules`), which decide who may write what.

Details: [DATABASE.md](DATABASE.md) · [TESTING.md](TESTING.md) · [DEPLOYMENT.md](DEPLOYMENT.md).

### Folder structure (feature-first, layered)

```
lib/
├── main.dart                     bootstrap: Firebase, Crashlytics, Riverpod
├── app/                          app widget, router (GoRouter + 5-tab shell), theme (design system)
├── backend/                      on-device backend: groups, events, responsibilities, reports,
│                                 availability, hooks, maintenance, schedule_book (conflict locks)
├── core/                         errors, services (Firebase, notifications, background worker), utils, widgets
└── features/<feature>/
    ├── data/                     repositories + Riverpod providers (Firestore access)
    ├── domain/                   models
    └── presentation/             screens and widgets
        features: authentication, home, calendar, agenda, groups, events, responsibilities,
                  tasks, availability, announcements, reports, notifications, profile
firebase/                         firestore.rules, firestore.indexes.json
rules-tests/                      security-rules tests + demo seed script (Firestore emulator)
test/  integration_test/          Flutter tests
```

## Run it yourself

**You need:** Flutter 3.47+, Android Studio or the Android SDK (with an emulator or a phone), Node.js 20+ and Java 17+
for the Firebase tools.

```bash
git clone https://github.com/Leslie-24/Gather.git
cd Gather
flutter pub get
```

**Option A — try it with demo data (no Firebase account needed)**

```bash
cd rules-tests && npm install
npx firebase emulators:start --only auth,firestore --project gather-2b999 --config ../firebase.json
# second terminal:
node rules-tests/scripts/seed-demo.cjs
flutter run --dart-define=USE_EMULATORS=true
```

Sign in as **elena@gather.demo / gatherdemo1**. The emulator UI at http://127.0.0.1:4000 shows the data.

**Option B — your own Firebase project (free)**

1. Create a Firebase project (Spark plan), enable **Email/Password** sign-in and create a **Firestore** database.
2. Add an Android app with package `com.gatherapp.mobile` and put `google-services.json` in `android/app/`.
3. Deploy the rules and indexes: `cd rules-tests && npx firebase deploy --only firestore --config ../firebase.json`
4. `flutter run`, or build the APK with `flutter build apk --release`.

On Windows PowerShell use `npx.cmd` / `npm.cmd` if script execution is disabled. Full steps:
[FIREBASE_SETUP.md](FIREBASE_SETUP.md).

**Tests**

```bash
flutter analyze
flutter test
cd rules-tests && npm test
```

## Author

**Akariza Gasana Leslie** · Student ID **27413**
Mobile Programming — AUCA Innovation Center
