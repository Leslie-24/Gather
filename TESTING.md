# Testing

## Commands

```bash
# Flutter
flutter pub get
dart format lib test integration_test
flutter analyze
flutter test

# Cloud Functions (from functions/)
npm install
npm run build                 # tsc type-check + compile
npm run test:unit             # pure logic, no emulator
npm run test:emulator         # starts the Firestore emulator, runs services + security-rules tests

# On-device end-to-end (Android emulator/device + Firebase emulators)
firebase emulators:start --project demo-gather
flutter test integration_test
```

The Firestore emulator needs Java 11+ (Java 21/25 verified).

## Results (2026-11-29)

| Suite | Result |
| --- | --- |
| `flutter analyze` | **No issues found** |
| `flutter test` (unit + widget) | **43 passed** |
| `functions: npm run build` | compiles with `strict` TypeScript, 0 errors |
| `functions: test/unit` (Vitest) | **31 passed** |
| `functions: test/emulator` (Vitest + Firestore emulator) | **31 passed** (19 service tests, 12 security-rules tests) |
| `integration_test/app_test.dart` | written; **not executed** — no Android emulator/device was available in this environment |

## Coverage of the required scenarios

| # | Scenario | Where |
| --- | --- | --- |
| 1 | Authentication | `test/widget/login_screen_test.dart` (validation, errors, register), `test/unit/router_redirect_test.dart` (protected routes, verification gate), rules tests (profile ownership) |
| 2 | Group creation | `services.test.ts › creates a group with the creator as owner…` |
| 3 | Group invitations | `…join by code`, `…invalid and expired codes`, `…email invitations only for the addressed, verified user` |
| 4 | Group permissions | `…enforces role permissions`, rules tests (`clients can never write memberships`, admin-only group edits) |
| 5 | Event creation | conflict tests create events through `createEvent` |
| 6 | Event editing | `re-checks conflicts when an occurrence is moved`, `edits a single occurrence as an exception…` |
| 7 | Recurring events | `functions/test/unit/time.test.ts` (daily/weekly/monthly, count/until, DST, month clamping), `test/unit/scheduling_test.dart`, series regeneration test |
| 8 | Cross-group conflicts | `blocks the spec example: family 10-12 and choir 11-13`, `checks every occurrence of a recurring series`, `checks backups too and supports events crossing midnight` |
| 9 | Simultaneous conflicting assignments | `prevents simultaneous conflicting assignments (transaction + scheduling lock)` — 3 parallel overlapping assignments, exactly 1 succeeds |
| 10 | Responsibility handovers | `handover requires acceptance and re-checks conflicts`, `rejection keeps the original owner` |
| 11 | Task completion | `files a completion report…` (task counters), rules tests (assignee may only toggle completion), `test/unit/agenda_test.dart` |
| 12 | Automatic responsibility rescue | `logic.test.ts › automatic responsibility rescue rules` (7 cases incl. no duplicates), emulator `rescue: unconfirmed -> at risk -> backup claims -> reassigned`, `decline without backup…`, `marks events without a report as missed` |
| 13 | Availability calculations | `logic.test.ts › availability finder`, emulator `computes availability from answers and existing commitments, then finalises` |
| 14 | Event reports | `files a completion report and computes reliability from records` |
| 15 | Reliability dashboard | `logic.test.ts › reliability dashboard aggregation` (empty-state nulls, rates), emulator `loadReliability` assertions, `test/unit/models_test.dart` |
| 16 | Announcement acknowledgments | emulator `tracks announcement acknowledgment counts` (+ reminder only to non-acknowledgers), rules tests (one-way ack, admin-only receipt list), `models_test.dart › receiptStatuses` |
| 17 | Notifications | dedupe verified in rescue test (one `confirmation_request`), ack reminder & task deadline alerts sent once |

## Known limitations

- FCM delivery to a real device was not tested (needs a configured Firebase project and device).
  Notification documents, dedupe and preference logic are covered by emulator tests.
- The integration test needs an Android emulator/device plus the Functions emulator; it is not run in CI here.
- Widget tests use the default test font, so pixel-exact visuals versus the Stitch designs were reviewed manually,
  not by golden tests.
- Firestore emulator transaction semantics differ slightly from production (optimistic vs. pessimistic locking);
  the lock-document approach is correct for both.
