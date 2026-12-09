# SurePesa mobile (Flutter)

The teal/mint wallet app. Sign-in uses Neon Auth, and account data comes from the SurePesa API.

## Native apps (Android and iOS)

The `android/` and `ios/` folders are committed (app ID `tz.surepesa.surepesa`). The web build
(`vercel-build.sh`) still ships from the same `lib/`.

```bash
cd mobile
flutter pub get
flutter test
# Release APK against the live API:
flutter build apk --release --dart-define=API_BASE_URL=https://surepesa-api.vercel.app
# iOS needs a Mac with Xcode:
flutter build ipa --release --dart-define=API_BASE_URL=https://surepesa-api.vercel.app
```

Before publishing:
- **Signing:** `android/app/build.gradle.kts` still signs release builds with the debug key. Add an
  upload keystore (kept out of git) before uploading to Google Play; set the iOS team in Xcode.
- **Push:** download `google-services.json` (Android) and `GoogleService-Info.plist` (iOS) for the
  `surepesa` Firebase project, registered with app ID `tz.surepesa.surepesa`. Until then push is
  off on native and everything else works.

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

### Android: allow the local HTTP API (development only)

The API runs on `http://10.0.2.2:4000` from the emulator. In `android/app/src/main/AndroidManifest.xml`, add this to the `<application>` tag:

```xml
android:usesCleartextTraffic="true"
```

Remove it once the API is served over HTTPS.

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
