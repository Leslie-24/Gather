# Implementation progress

Last updated: 2026-11-30

## Done

- [x] Flutter app: design system, 5-tab shell, auth, groups, events + recurrence, unified agenda, all 7 extra features
- [x] **Free-plan backend** (`lib/backend/`): every former Cloud Function ported to on-device Dart services
      (28 actions, 9 triggers turned into hooks, 6 scheduled jobs turned into the maintenance pass)
- [x] Concurrency-safe cross-group conflict detection with per-user lock documents (no server)
- [x] Notifications without FCM: inbox written by members' apps, shown by a foreground listener and a WorkManager
      background task; on-device event reminders
- [x] Photos stored inline in Firestore (no Cloud Storage)
- [x] Security rules rewritten for client writes; 39 composite indexes
- [x] Tests: 98 Flutter (incl. 55 backend), 29 rules/emulator; `flutter analyze` clean
- [x] Release APK built (`build/app/outputs/flutter-apk/app-release.apk`)
- [x] Docs updated for the Spark plan

## Needs the project owner

1. Firebase console: enable **Email/Password** sign-in and create the **Firestore database** (FIREBASE_SETUP.md §1).
2. `firebase login`, then deploy rules + indexes (FIREBASE_SETUP.md §3). Without the deployed rules every
   request is denied (new databases in production mode deny everything).
3. Install the APK and try it on a phone (DEPLOYMENT.md §5).
4. Release keystore (optional for personal use): DEPLOYMENT.md §3.

## Trade-offs of the free design

- **Timing**: rescue escalations, task-deadline alerts, missed-event marking and acknowledgment reminders happen when
  some member's app runs (open, resumed, or the ~15-minute background task). With nobody's phone online, they wait.
- **Background notifications** depend on Android letting WorkManager run (about every 15 min). Some phone makers
  delay or stop it unless battery optimisation is turned off for Gather.
- **Trust**: with no server, a group member running a *modified* app could corrupt derived data in their own group
  (counters, rescue flags, the agenda index). The rules still prevent touching other groups, assigning other
  people, or editing schedules without organiser/admin rights.
- **Privacy**: lock documents hold only *times* (no titles or group names). Conflict messages show the clashing
  event's name only to members of its group; others see "another commitment". User ids cannot be enumerated (the
  user list is not queryable), so a lock, availability or profile can only be read by someone who knows the id,
  i.e. who shares or shared a group with that person. The remaining exposure is that such a person can see
  *when* you are busy in other groups, which cross-group conflict detection inherently needs.
- Availability "busy" time uses responsibilities from all groups plus "going" RSVPs in the same group only.

## Not done / next steps

- Run `integration_test/app_test.dart` on an Android emulator against the Firebase emulators.
- Verify notifications on a real device.
- Event file attachments (removed with Cloud Storage; would need inline storage or another free service).
