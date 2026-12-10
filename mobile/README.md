# SurePesa mobile (Flutter)

The teal/mint wallet app. Sign-in uses Neon Auth, and account data comes from the SurePesa API.

## Native apps (Android and iOS)

The `android/` and `ios/` folders are committed (app ID `tz.surepesa.surepesa`). The web build
(`vercel-build.sh`) still ships from the same `lib/`.

```bash
cd mobile
flutter pub get
flutter test
# Play bundle against the live API (bump the version in pubspec.yaml first):
flutter build appbundle --release --dart-define=API_BASE_URL=https://surepesa-api.vercel.app
# Release APK (sideloading / quick device check):
flutter build apk --release --dart-define=API_BASE_URL=https://surepesa-api.vercel.app
# iOS needs a Mac with Xcode:
flutter build ipa --release --dart-define=API_BASE_URL=https://surepesa-api.vercel.app
```

Before publishing:
- **Signing:** release builds are signed with the upload keystore when `android/key.properties`
  exists, and fall back to the debug key when it does not — see
  [Release signing](#release-signing-android). The iOS team is set in Xcode / via CI secrets.
- **Push:** download `google-services.json` (Android) and `GoogleService-Info.plist` (iOS) for the
  `surepesa` Firebase project, registered with app ID `tz.surepesa.surepesa`. Until then push is
  off on native and everything else works.

### Branding (launcher icon and splash)

The launcher icon and native splash are generated from one source mark so every surface stays in
sync. The source PNGs in `assets/branding/` are written by the brand generator, and the
per-platform assets are rendered by `flutter_launcher_icons` and `flutter_native_splash`:

```bash
python ../tools/brand/make_logo.py mobile   # regenerate assets/branding/*.png from the mark
dart run flutter_launcher_icons              # android mipmaps + adaptive icon, iOS AppIcon set
dart run flutter_native_splash:create        # launch screens (splash color #0F0703)
```

### Release signing (Android)

The upload keystore and its passwords are **never** committed (`android/.gitignore` blocks
`key.properties`, `*.jks` and `*.keystore`). `android/app/build.gradle.kts` reads
`android/key.properties`; when it is present, release builds are signed with the upload key, and
when it is absent they fall back to the debug key (so `flutter run --release` and unsigned CI
builds still work).

Create the upload keystore once (keep it and the passwords safe — if you lose them you can no
longer update the app on Play without resetting the upload key with Google):

```bash
keytool -genkey -v -keystore android/app/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Then create `android/key.properties` (gitignored):

```properties
storeFile=upload-keystore.jks   # path relative to android/app/
storePassword=…
keyAlias=upload
keyPassword=…
```

**Back up the keystore and passwords** — this is the single most important secret for the app:

- Store `upload-keystore.jks` in a password manager / encrypted backup (e.g. 1Password, Bitwarden)
  and in SureCom's secure offline backup. Do **not** keep the only copy on this machine.
- Record `storePassword`, `keyPassword` and `keyAlias` in the same vault, separately from the file.
- For CI, the keystore is base64-encoded into a GitHub secret (see
  [Continuous integration](#continuous-integration)); that is a convenience copy, not the backup.
- With Google Play App Signing enabled (recommended), this key signs only your *uploads*; Google
  holds the app signing key. You can reset a lost upload key through the Play Console, but losing
  it still blocks releases until Google processes the reset, so treat it as critical.

### Developer mode blocks the app (release builds)

Release builds refuse to run while the phone is not safe for payments, and show a block screen
with how to fix it. The check runs at launch and every time the app returns to the foreground.

| Platform | Blocks when | Native code |
|---|---|---|
| Android | Developer options on, or USB debugging on | `android/app/src/main/kotlin/tz/surepesa/surepesa/MainActivity.kt` |
| iOS | Jailbroken device, or a debugger attached (iOS does not let apps read Developer Mode) | `ios/Runner/AppDelegate.swift` |

Debug and profile builds skip the check so you can develop with Developer options on. To see the
block screen while developing: `flutter run --dart-define=ENFORCE_DEVICE_INTEGRITY=true`.
The web app is not affected.

### Android: local HTTP API and cleartext traffic

Release builds set `android:usesCleartextTraffic="false"` (Play hardening — production is HTTPS).
The **debug** manifest (`android/app/src/debug/AndroidManifest.xml`) overrides it back to
`true`, so debug builds can still reach a local dev API over HTTP (`http://10.0.2.2:4000` from the
emulator, or a LAN IP on a physical device) with no manual edits. Nothing to toggle.

### Continuous integration

`.github/workflows/mobile-build.yml` builds Android and iOS in parallel on every push to a
`feature/**` branch and on pull requests that touch `mobile/`. Both jobs run `flutter pub get`,
`flutter analyze` and `flutter test` first.

- **android** (ubuntu): builds `app-release.aab`. Signed with the upload keystore when the Android
  secrets below are set, otherwise with the debug key.
- **ios** (macos): with the Apple secrets set it builds a signed `.ipa` (`flutter build ipa`);
  without them it builds an unsigned archive (`flutter build ios --no-codesign`) and uploads a
  zipped `Runner.app`.

**Download the builds:** open the workflow run under the repo's **Actions** tab → the run's
**Artifacts** section at the bottom (`surepesa-…-appbundle`, `surepesa-ios-ipa` or
`surepesa-ios-unsigned-runner-app`).

**Secrets** (repo → Settings → Secrets and variables → Actions). Signing is skipped when the
platform's secrets are absent, so CI stays green before they are added.

| Secret | Used for |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | upload keystore, base64 (`base64 -w0 upload-keystore.jks`) |
| `ANDROID_KEYSTORE_PASSWORD` | keystore (store) password |
| `ANDROID_KEY_PASSWORD` | key password |
| `ANDROID_KEY_ALIAS` | key alias (e.g. `upload`) |
| `IOS_DIST_CERTIFICATE_P12_BASE64` | Apple distribution certificate, `.p12`, base64 |
| `IOS_DIST_CERTIFICATE_PASSWORD` | password for the `.p12` |
| `IOS_PROVISIONING_PROFILE_BASE64` | App Store provisioning profile, base64 |
| `APPSTORE_API_KEY_ID` | App Store Connect API key ID |
| `APPSTORE_API_ISSUER_ID` | App Store Connect API issuer ID |
| `APPSTORE_API_PRIVATE_KEY_BASE64` | App Store Connect API key (`.p8`), base64 |

`ExportOptions.plist` is generated in CI from the provisioning profile, so no team ID is stored in
the repo. On macOS/Linux, base64-encode a file with `base64 -i file` / `base64 -w0 file`.

### Run

```bash
# Terminal 1: API
cd backend && npm run dev

# Terminal 2: app (Android emulator)
cd mobile && flutter run

# Physical device on the same Wi-Fi: point at your computer's LAN IP
flutter run --dart-define=API_BASE_URL=http://192.168.x.x:4000
```

## How auth works

1. `AuthService` calls Neon Auth `sign-up/email` or `sign-in/email`.
2. The returned session cookie is kept in secure storage (Keychain or Keystore).
3. Before each API call it mints a 15-minute JWT from `/token` and caches it.
4. The API verifies that JWT against Neon Auth's JWKS. The first call creates the SurePesa user, and onboarding adds the name and `+255` phone number.

## Status

| Screen | State |
| --- | --- |
| Sign in / sign up | Live (Neon Auth) |
| Onboarding | Live (`POST /v1/me/onboarding`) |
| Home: greeting, balance card, verification card | Live (`GET /v1/me`), pull to refresh |
| Quick actions, activity and receipts | Connected to payment and history endpoints; provider rails remain simulated unless a provider is configured |
| Services catalogue | Grouped and searchable; available payment, QR, cards, Circles, Escrow and cross-border entry points are connected. Billers and planned services are visibly marked as coming soon. |
| Profile: details, KYC status, sign out | Live |
