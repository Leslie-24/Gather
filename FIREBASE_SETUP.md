# Firebase setup (free Spark plan)

Gather needs **no paid plan and no billing account**. It uses only Spark-plan products:
Authentication, Cloud Firestore, Analytics and Crashlytics. There are no Cloud Functions and no Cloud
Storage. The app's backend logic runs on the device (`lib/backend/`), protected by the Firestore security rules.

The app reads the native Android config file `android/app/google-services.json` and calls
`Firebase.initializeApp()` with no options. No Firebase credentials are committed to this repository.

## What you need

| Item | Where it goes | Committed? |
| --- | --- | --- |
| `google-services.json` for Android package **`com.gatherapp.mobile`** | `android/app/google-services.json` | No (git-ignored) |
| Firebase project id | `.firebaserc` (copy `.firebaserc.example`) | No |

## 1. Create the project (Spark plan)

1. https://console.firebase.google.com → **Add project**. Keep the default **Spark (no-cost)** plan. Do not add billing.
2. **Build → Authentication → Get started → Sign-in method → Email/Password → Enable → Save.**
   Optional: under Templates, customise the verification and password-reset emails.
3. **Build → Firestore Database → Create database**. Choose **production mode** and a region close to your users.
   The region cannot be changed later.
4. **Crashlytics**: open it once so the dashboard is created. This step is optional.

Do **not** enable Storage or Functions. The console will ask you to upgrade for those, and Gather does not use them.

## 2. Register the Android app

1. Project settings → **Add app → Android**. Package name **`com.gatherapp.mobile`**, nickname "Gather".
2. Download **google-services.json** into `android/app/`.
3. In the console's "Add Firebase SDK" step, skip the Gradle snippets. The project already applies the
   Google Services and Crashlytics plugins when the file exists (`android/app/build.gradle.kts`), and the Flutter
   Firebase packages bring the SDK libraries themselves, so do not add the BoM by hand.

## 3. Deploy the security rules and indexes

The Firebase CLI is free and needs no billing. It is already installed in `rules-tests/node_modules`.

```bash
cd rules-tests && npm.cmd install            # first time only
npx.cmd firebase login
npx.cmd firebase use --add                   # pick your project, alias "default" (writes ../.firebaserc)
npx.cmd firebase deploy --only firestore --config ../firebase.json
```

You can also install the CLI globally (`npm install -g firebase-tools`) and run `firebase deploy --only firestore`
from the repository root.

This deploys `firebase/firestore.rules` and the 39 composite indexes in `firebase/firestore.indexes.json`.
Indexes take a few minutes to build. Until they finish, some screens show "The database indexes are still being built".

**The rules matter.** With no server, they are the only thing that stops a modified app from writing other
people's data. Always redeploy after changing `firebase/firestore.rules`.

## 4. Notifications (no FCM server needed)

- Members' apps write notifications into the recipient's inbox `users/{uid}/notifications`.
- The recipient's phone shows new inbox entries as Android notifications. A live listener does this while the app
  is open, and a WorkManager background task does it about every 15 minutes when it is closed (Android decides the
  exact timing, and it needs network).
- Event reminders are scheduled on the device itself, so they also work offline.
- Android 13+ asks for the notification permission after the first sign-in.
- Channels: `gather_responsibilities`, `gather_events`, `gather_announcements`, `gather_general`.

## 5. Free-plan limits (Spark)

Firestore on Spark allows 50,000 reads, 20,000 writes and 20,000 deletes per day, and 1 GiB of storage. That is far
more than a personal project or a few small groups needs. If a quota is ever exceeded, Firestore refuses requests
until the daily reset. Nothing is ever charged.

## 6. Local development with emulators

```bash
cd rules-tests && npx.cmd firebase emulators:start --only auth,firestore --project demo-gather --config ../firebase.json
```

`demo-*` project ids need no login. See TESTING.md for the integration test.

## Required permissions (Android)

`INTERNET`, `ACCESS_NETWORK_STATE`, `POST_NOTIFICATIONS` (runtime, Android 13+), `VIBRATE`,
`RECEIVE_BOOT_COMPLETED` (re-schedules reminders after a reboot). Profile and cover photos use the system photo
picker, so no storage permission is needed.
