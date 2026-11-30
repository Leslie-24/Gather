# Testing

## Commands

```bash
# Flutter (unit, backend-service and widget tests)
flutter pub get
dart format -l 160 lib test integration_test
flutter analyze
flutter test

# Security rules against the Firestore emulator (needs Java 11+)
cd rules-tests && npm install && npm test

# On-device end-to-end (Android emulator/device + Firebase emulators)
cd rules-tests && npx.cmd firebase emulators:start --only auth,firestore --project demo-gather --config ../firebase.json
flutter test integration_test
```

## Results (2026-11-30)

| Suite | Result |
| --- | --- |
| `flutter analyze` | **No issues found** |
| `flutter test` | **98 passed**: 43 app unit/widget tests, 30 backend logic tests, 25 backend service tests |
| `rules-tests` (Vitest + Firestore emulator) | **30 passed** |
| `flutter build apk --release` | **built**, `app-release.apk` 74.1 MB, package `com.gatherapp.mobile`, minSdk 24 |
| `integration_test/app_test.dart` | written; **not executed**: no Android emulator/device in this environment |

### What the two backend layers cover

- `test/backend/services_test.dart` runs the real `lib/backend` transactions against an in-memory Firestore
  (`fake_cloud_firestore`): groups and invitations, conflict detection, recurring edits, handovers, rescue, reports,
  availability, announcements, task deadlines, lock self-healing, and account deletion.
- `rules-tests/test/emulator/rules.test.ts` replays the same write patterns (same documents, fields and
  transactions) against the real rules in the emulator:
  - Allowed: join by code, create a 100-occurrence recurring event in one transaction, claim, complete, delete cascade.
  - Refused: self-promotion, assigning others, editing someone else's event, spoofed notifications, strangers.
  - Concurrency: three simultaneous overlapping bookings of one person, exactly one commits.

`fake_cloud_firestore` does not enforce security rules, and the emulator tests do not run Dart. Together they cover
logic and permissions, but only the on-device integration test runs both at once.

## Coverage of the required scenarios

| # | Scenario | Where |
| --- | --- | --- |
| 1 | Authentication | `test/widget/login_screen_test.dart`, `test/unit/router_redirect_test.dart`, rules (profile ownership) |
| 2 | Group creation | services `creator is owner…`, rules `createGroup batch` |
| 3 | Group invitations | services `invalid / expired codes…`, `email invitations…`; rules `join with code…`, `accepting an email invitation…` |
| 4 | Group permissions | services `roles…`; rules `roles: admins promote…`, `nobody can make themselves owner` |
| 5 | Event creation | services conflict tests; rules `100 occurrences … in ONE transaction` |
| 6 | Event editing | services `assigning and moving re-check conflicts`, `an occurrence edit becomes an exception…`; rules `members cannot edit…` |
| 7 | Recurring events | `test/backend/logic_test.dart` (daily/weekly/monthly, count/until, DST, month clamping), services series tests |
| 8 | Cross-group conflicts | services `the spec example: family 10-12 vs choir 11-13`, `every occurrence of a recurring series`, `backups count… midnight` |
| 9 | Simultaneous conflicting assignments | rules `concurrency: three simultaneous overlapping bookings… exactly one commits` |
| 10 | Responsibility handovers | services `handover needs acceptance and re-checks conflicts`, `rejection keeps the original owner`; rules `handover…` |
| 11 | Task completion | rules `tasks: managers create, assignee toggles…`; services completion report |
| 12 | Automatic responsibility rescue | logic `rescue rules` (6 cases); services `rescue: unconfirmed -> request -> at risk -> backup claims` (incl. no duplicate alerts across devices), `decline without a backup…`, `events without a report become missed` |
| 13 | Availability calculations | logic `availability finder`; services `availability: answers + existing commitments, then finalise` |
| 14 | Event reports | services `completion report and reliability from records`; rules `completion…` |
| 15 | Reliability dashboard | logic `reliability dashboard aggregation`; services reliability assertions; `test/unit/models_test.dart` |
| 16 | Announcement acknowledgments | services `announcements notify targets; receipts update counters; ack reminders once`; rules one-way receipts |
| 17 | Notifications | rules `members can notify co-members…`, `dedupe…`; services inbox assertions throughout |

## Not yet verified

- Delivery of system notifications on a real phone: the foreground listener, the WorkManager background task, and
  scheduled reminders. This needs a device with the configured Firebase project.
- The integration test (needs an Android emulator/device).
- Pixel-exact visuals versus the Stitch designs were reviewed manually, not with golden tests.
