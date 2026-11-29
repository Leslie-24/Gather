# Implementation progress

Last updated: 2026-11-29

## Done

- [x] Inspection: Flutter skeleton (3.47.7 / Dart 3.13.5), Android config, Stitch designs, Classync Firebase approach
- [x] Toolchain on this machine: Flutter SDK installed at `C:\Users\gasan\flutter`; writable Android SDK at `C:\Users\gasan\AndroidSdk`
- [x] Design system from `design/gather_botanical_precision` (palette, Manrope, cards with rails, pills, header, glass bottom nav)
- [x] Architecture: feature-based `data / domain / presentation`, Riverpod 3, GoRouter 18 with auth guards and 5-tab shell
- [x] Firebase initialisation (Core, Auth, Firestore offline cache, Storage, FCM, Functions, Analytics, Crashlytics, App Check) with graceful "setup required" mode
- [x] Authentication (register, login, logout, verification, reset, profile, avatar, password change, delete account)
- [x] Groups (types, roles, invitations by code / link / email, join, leave, remove, promote/demote, transfer, delete)
- [x] Events (CRUD via callables, recurrence, single vs. series edits, RSVP, reminders, month/week/day calendar)
- [x] Cross-group conflict detection (transaction + scheduling lock, recurring + midnight + timezone aware)
- [x] Unified agenda with filters
- [x] Feature 1 Handover · 2 Task checklist · 3 Automatic rescue · 4 Availability finder · 5 Reports · 6 Reliability dashboard · 7 Announcement acknowledgment
- [x] Notifications (FCM + in-app center, preferences, deep links, channels, dedupe)
- [x] Firestore rules, Storage rules, 40 composite indexes
- [x] Tests: 43 Flutter, 31 functions unit, 31 emulator (services + rules); `flutter analyze` clean
- [x] Docs: README, FIREBASE_SETUP, DATABASE, TESTING, DEPLOYMENT, `.env.example`, key.properties template
- [x] Android: app id `com.gatherapp.mobile`, icon, splash, permissions, deep links, signing config, desugaring

## Blocked — needs the project owner

1. **Accept Android SDK licenses** (legal agreement): the APK build stops because `ndk;28.2.13676358`
   cannot be installed until licenses are accepted. Command in DEPLOYMENT.md §2. After that:
   `flutter build apk --release`.
2. **Firebase project**: create it, register `com.gatherapp.mobile`, add `android/app/google-services.json`,
   upgrade to Blaze, deploy (FIREBASE_SETUP.md). The app is fully wired but cannot talk to a backend until then.
3. **Release keystore** (optional for testing): DEPLOYMENT.md §3.

## Not done / next steps

- Run `integration_test/app_test.dart` on an Android emulator against the Firebase emulators.
- Real-device push notification check once the Firebase project exists.
- Event file attachments: Storage rules are in place, upload UI not yet built.
