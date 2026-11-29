# Deployment

## 1. Firebase backend

```bash
firebase login
cp .firebaserc.example .firebaserc        # set your project id
cp functions/.env.example functions/.env
cd functions && npm install && npm run build && cd ..
firebase deploy --only firestore:rules,firestore:indexes,storage,functions
```

Requires the Blaze plan (see FIREBASE_SETUP.md). Redeploy functions after any change in `functions/src`.

## 2. Android build prerequisites

| Requirement | Value |
| --- | --- |
| Flutter | 3.47.7 stable (Dart 3.13.5) |
| JDK | 17–21 (`flutter config --jdk-dir "C:\Program Files\Android\openjdk\jdk-21.0.8"`) |
| Android SDK | platform `android-36`, build-tools, **NDK 28.2.13676358** (required by the Flutter 3.47 Gradle plugin) |
| SDK licenses | must be accepted once: `sdkmanager --licenses` |
| Application id | `com.gatherapp.mobile`, label "Gather", minSdk 24, targetSdk 36 |
| Firebase config | `android/app/google-services.json` (without it the APK builds but shows a setup screen) |

On this machine the SDK in `C:\Program Files (x86)\Android\android-sdk` is read-only, so a user-writable SDK was
prepared at `C:\Users\gasan\AndroidSdk` (junctions to the installed platforms/build-tools) and
`android/local.properties` points at it. Accept the licenses there once:

```powershell
& "C:\Users\gasan\AndroidSdk\cmdline-tools\latest\bin\sdkmanager.bat" --sdk_root=C:\Users\gasan\AndroidSdk --licenses
```

Gradle then downloads the NDK automatically on the next build.

## 3. Release signing

Create a keystore once (keep it and its passwords safe — losing it means you cannot update the app):

```powershell
keytool -genkey -v -keystore C:\Users\<you>\keys\gather-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias gather
```

Copy `android/key.properties.example` to `android/key.properties` and fill in the values. Both the keystore and
`key.properties` are git-ignored. Without `key.properties`, release builds are signed with the debug key (fine for
side-loading tests, not for Play Store).

## 4. Build the APK

```bash
flutter clean && flutter pub get
flutter build apk --release                 # universal APK
flutter build apk --release --split-per-abi # optional smaller per-ABI APKs
```

Output: `build/app/outputs/flutter-apk/app-release.apk` (split builds: `app-arm64-v8a-release.apk`, …).

Verify:

```powershell
Get-Item build\app\outputs\flutter-apk\app-release.apk | Select Name, Length, LastWriteTime
```

## 5. Install on a phone

1. Copy the APK to the phone (USB, Google Drive, email, or `adb install build/app/outputs/flutter-apk/app-release.apk`).
2. On the phone open the file; allow **Install unknown apps** for the app you opened it with when prompted.
3. Open Gather, register, verify your email, and allow notifications.

## 6. Publish as a GitHub Release (shareable download link)

```bash
git tag v1.0.0 && git push origin v1.0.0
# with GitHub CLI:
gh release create v1.0.0 build/app/outputs/flutter-apk/app-release.apk --title "Gather 1.0.0" --notes "First release"
```

Or on github.com → Releases → *Draft a new release* → choose the tag → attach `app-release.apk` → Publish.
The asset URL (`https://github.com/<owner>/Gather/releases/download/v1.0.0/app-release.apk`) is the download link.
Never attach keystores or `google-services.json` to a release.
