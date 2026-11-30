# Deployment

Gather runs on the **free Firebase Spark plan**. "Deploying the backend" just means publishing the Firestore
security rules and indexes. There is no server code.

## 1. Firebase (rules + indexes)

```bash
cd rules-tests
npm.cmd install                                 # first time only (provides the Firebase CLI)
npx.cmd firebase login
npx.cmd firebase use --add                        # choose your project
npx.cmd firebase deploy --only firestore --config ../firebase.json
```

Redeploy after every change to `firebase/firestore.rules` or `firebase/firestore.indexes.json`.
Run `npm test` first: the rules tests replay the app's real write patterns.

## 2. Android build prerequisites

| Requirement | Value |
| --- | --- |
| Flutter | 3.47.7 stable (Dart 3.13.5) |
| JDK | 17–21 |
| Android SDK | platform `android-37.0` (required by flutter_local_notifications 23), build-tools, **NDK 28.2.13676358**, CMake 3.22.1. Gradle downloads these once the licenses are accepted |
| Android Gradle Plugin | 9.1.1 |
| SDK licenses | accept once: `sdkmanager --licenses` |
| Application id | `com.gatherapp.mobile`, label "Gather", minSdk 24, compileSdk 37, targetSdk 36 |
| Firebase config | `android/app/google-services.json` (without it the APK builds but shows a setup screen) |

On this machine the SDK in `C:\Program Files (x86)\Android\android-sdk` is read-only. A user-writable SDK lives at
`C:\Users\gasan\AndroidSdk`, which links to the installed packages, and `android/local.properties` points at it.

## 3. Release signing

Create a keystore once. Keep it and its passwords safe: if you lose it, you cannot publish updates to the app.

```powershell
keytool -genkey -v -keystore C:\Users\<you>\keys\gather-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias gather
```

Copy `android/key.properties.example` to `android/key.properties` and fill in the values. Both the keystore and
`key.properties` are git-ignored. Without `key.properties`, release builds are signed with the debug key. That is fine
for installing on your own phone, but not for the Play Store.

## 4. Build the APK

```bash
flutter pub get
flutter build apk --release                 # universal APK
flutter build apk --release --split-per-abi # optional smaller per-ABI APKs
```

Output: `build/app/outputs/flutter-apk/app-release.apk`.

## 5. Install on a phone

1. Copy the APK to the phone (USB, Google Drive, email, or `adb install build/app/outputs/flutter-apk/app-release.apk`).
2. Open the file on the phone. When asked, allow **Install unknown apps** for the app you opened it with.
3. Open Gather, register, verify your email, and allow notifications.
4. For background notifications, turn off battery optimisation for Gather if your phone kills background apps
   aggressively (Settings → Apps → Gather → Battery → Unrestricted). Some phone makers stop WorkManager otherwise.

## 6. Publish as a GitHub Release (shareable download link)

```bash
git tag v1.0.0 && git push origin v1.0.0
gh release create v1.0.0 build/app/outputs/flutter-apk/app-release.apk --title "Gather 1.0.0" --notes "First release"
```

Never attach keystores or `google-services.json` to a release.
