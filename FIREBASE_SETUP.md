# Firebase setup

Gather uses the same approach as Classync: the native Android config file
`android/app/google-services.json` plus `Firebase.initializeApp()` with no options.
No Firebase credentials are committed to this repository.

## What you need

| Item | Where it goes | Committed? |
| --- | --- | --- |
| `google-services.json` for Android package **`com.gatherapp.mobile`** | `android/app/google-services.json` | No (git-ignored) |
| Firebase project id | `.firebaserc` (copy `.firebaserc.example`) | No |
| Functions runtime settings | `functions/.env` (copy `functions/.env.example`) | No |
| **Blaze (pay-as-you-go) plan** | Firebase console → Usage and billing | — |

> **Billing:** Cloud Functions (including scheduled functions / Cloud Scheduler) require the Blaze plan.
> Gather's backend logic — conflict detection, handovers, rescue monitor, reports, notifications — runs
> in Cloud Functions, so the app is not functional on the Spark plan. Usage for small groups normally
> stays inside the free quotas, but a billing account is mandatory.

## 1. Create the project

1. https://console.firebase.google.com → **Add project** (Analytics: enable).
2. **Build → Authentication → Sign-in method → Email/Password → Enable.**
   Templates: customise the verification and password-reset emails (optional).
3. **Build → Firestore Database → Create database** (production mode, choose a region close to users).
4. **Build → Storage → Get started.**
5. **Build → Functions** — upgrade to Blaze when prompted.
6. **Crashlytics** — open it once so the dashboard is created.
7. **App Check** (optional, recommended for production): register the Android app with **Play Integrity**.
   Callable functions only *enforce* App Check when `ENFORCE_APP_CHECK=true` in `functions/.env`, so
   sideloaded test APKs keep working until you are ready.

## 2. Register the Android app

1. Project settings → **Add app → Android**, package name **`com.gatherapp.mobile`**, nickname "Gather".
2. Add your SHA-1/SHA-256 (needed for App Check / Play Integrity):
   ```bash
   cd android && ./gradlew signingReport
   ```
3. Download **google-services.json** into `android/app/`.

The Google Services and Crashlytics Gradle plugins are applied automatically when that file exists
(`android/app/build.gradle.kts`). Optionally run `flutterfire configure` — not required for Android.

## 3. Deploy rules, indexes, storage rules and functions

```bash
npm install -g firebase-tools      # or use functions/node_modules/.bin/firebase
firebase login
cp .firebaserc.example .firebaserc # set your project id
cp functions/.env.example functions/.env
cd functions && npm install && npm run build && cd ..
firebase deploy --only firestore:rules,firestore:indexes,storage,functions
```

Composite indexes can take a few minutes to build; queries return a "requires an index" error until then.

Deployed functions:

- **Callables:** `createGroup`, `createInviteCode`, `inviteByEmail`, `joinGroupWithCode`, `respondToInvite`,
  `revokeInvite`, `leaveGroup`, `removeMember`, `setMemberRole`, `transferOwnership`, `deleteGroup`,
  `createEvent`, `updateEvent`, `cancelEvent`, `deleteEvent`, `assignResponsibility`, `confirmResponsibility`,
  `declineResponsibility`, `claimResponsibility`, `requestHandover`, `respondHandover`, `cancelHandover`,
  `completeOccurrence`, `getGroupReliability`, `createAvailabilityProposal`, `finalizeAvailabilityProposal`,
  `refreshAvailability`, `deleteAccount`
- **Firestore triggers:** task counters & assignment notifications, RSVP enrichment & counts, occurrence
  denormalisation sync, announcement fan-out, receipt counters, availability recomputation, group/user renames
- **Scheduled:** `rescueMonitor` (15 min), `taskDeadlineMonitor` (15 min), `missedEventMonitor` (hourly),
  `ackReminderMonitor` (hourly), `extendRecurringSeries` (daily 03:00), `refreshReliabilityScores` (daily 04:00)

## 4. Cloud Messaging

- No server key is needed in the app: the backend uses the Admin SDK with its built-in service account.
- Devices register their FCM token under `users/{uid}/devices/{token}` after sign-in; invalid tokens are pruned.
- Android 13+ asks for the notification permission on first sign-in.
- Channels (created on startup): `gather_responsibilities`, `gather_events`, `gather_announcements`, `gather_general`.

## 5. Region

Functions default to `us-central1` (the region the Flutter `cloud_functions` plugin calls by default).
If you change `FUNCTIONS_REGION`, also change `FirebaseFunctions.instanceFor(region: …)` in
`lib/core/services/firebase_providers.dart`.

## 6. Local development with emulators

```bash
firebase emulators:start --project demo-gather   # Auth, Firestore, Functions, Storage, UI on :4000
```

`demo-*` project ids need no login or billing. See TESTING.md for the integration test.

## Required permissions (Android)

`INTERNET`, `ACCESS_NETWORK_STATE`, `POST_NOTIFICATIONS` (runtime, Android 13+), `VIBRATE`,
`RECEIVE_BOOT_COMPLETED` (local notification scheduling). Camera/gallery access for profile photos uses the
system photo picker (no storage permission needed).
