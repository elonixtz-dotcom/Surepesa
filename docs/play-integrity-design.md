# Play Integrity for SurePesa — design proposal (NOT YET BUILT)

> **Status: proposal awaiting approval.** Nothing in this document is implemented. Per the build
> plan, the Play Integrity feature is built only after sign-off. This is the design to approve,
> amend or reject first.

## Goal
Server-verified proof that a request comes from a genuine, untampered Android device before
SurePesa lets money move. Specifically: **refuse login and payments when the device fails
`MEETS_DEVICE_INTEGRITY`.**

This complements — does not replace — the existing client-side Developer-options / USB-debugging
block (`device_integrity.dart`, `MainActivity.kt`). That block is a local, bypassable deterrent;
Play Integrity is a Google-signed verdict checked on our server, which an attacker cannot forge.

## How it fits the current architecture
- The app signs in against **Neon Auth** directly, then calls the **SurePesa API** with a Bearer
  JWT. The API's `requireAuth` middleware is the single choke point where every authenticated
  request is already validated.
- "Login" for our purposes = the **first authenticated SurePesa API call** of a session
  (`GET /v1/me` / onboarding). We gate that call, not the Neon Auth sign-in itself (which is
  external). "Payments" = the money-moving endpoints under `payments.routes.ts` (send, QR pay,
  airtime, bills) and equivalent Circle/escrow money moves.

## Proposed flow (Play Integrity **Standard** request)
1. **Warm up** a `StandardIntegrityTokenProvider` at app start (Kotlin, via a method channel),
   using the Google Cloud project number linked to Play.
2. Before a gated action, the app requests an integrity token with a **requestHash** bound to the
   action (e.g. SHA-256 of `userId|action|amount|idempotencyKey|serverNonce`).
3. The app sends the token in an **`X-Integrity-Token`** header on the gated request.
4. Backend middleware `requireDeviceIntegrity` calls Google's
   `playintegrity.googleapis.com/v1/{packageName}:decodeIntegrityToken` (service-account auth),
   and checks:
   - `deviceIntegrity.deviceRecognitionVerdict` **contains `MEETS_DEVICE_INTEGRITY`** → required.
   - `appIntegrity.appRecognitionVerdict == PLAY_RECOGNIZED` and `appIntegrity.packageName ==
     tz.surepesa.surepesa` → required (blocks repackaged/sideloaded builds).
   - `requestDetails.requestHash` matches what the server expected → anti-replay.
5. Pass → proceed. Fail → `AppError('DEVICE_UNTRUSTED', …, 403)`; the app shows a block screen
   reusing the existing `DeviceBlockedScreen` pattern with a Play-Integrity-specific message.

### Why Standard (not Classic)
Lower latency (token provider is pre-warmed), built-in replay protection via requestHash, and
Google's recommended default. Classic is heavier and rate-limited per-day; we'd only need it if we
required `MEETS_STRONG_INTEGRITY` with hardware backing, which is stricter than the stated goal.

## Caching & latency
- Cache a **pass** server-side for a short TTL (proposed **10 minutes**) keyed to `userId + device`
  so we don't decode a token on every request (Google quotas + latency).
- **Payments always require a fresh token** (no cache) bound to that payment's requestHash.
- Login requires a token but may use the short cache for subsequent `GET /v1/me` polls.

## Failure & edge cases (needs a policy decision — see questions)
- **No Google Play Services / non-GMS device** (some Huawei etc.): Play Integrity is unavailable.
  Proposed: **fail-closed for payments**, and for login show a clear "SurePesa needs Google Play
  services to run securely" screen. (Alternative: allow login, block only payments.)
- **Transient Google/API outage:** short retry, then fail-closed for payments; for login, allow a
  brief grace window so a Google outage doesn't lock everyone out. (Tunable.)
- **Emulators / CI:** emulators fail device integrity by design. Gate behind the same
  `ENFORCE_DEVICE_INTEGRITY`-style switch so debug/CI builds skip it (mirrors today's behaviour).

## What this requires (config & secrets)
- Play Console: **Play Integrity API enabled** for `tz.surepesa.surepesa`, linked to a Google Cloud
  project.
- Backend secret: a **Google service account JSON** with Play Integrity access (never committed;
  added as an env/secret like the other backend secrets).
- App: the linked **Cloud project number** (not a secret).

## Rough work breakdown (for when approved)
1. Android: method channel + `StandardIntegrityManager` warm-up and token request (Kotlin).
2. Flutter: `IntegrityService` that fetches a token with a requestHash; wire it into the API client
   for gated calls; block screen on `DEVICE_UNTRUSTED`.
3. Backend: `requireDeviceIntegrity` middleware + Google decode client + verdict checks + pass
   cache; apply to the first-auth/onboarding route and the payment routes.
4. Tests: verdict parsing (pass/fail/missing-verdict), requestHash mismatch, cache TTL, and the
   skip switch for debug/CI.
5. Docs: secrets and Play Console setup in `backend` + `mobile/README.md`.

## Questions for you before building
1. **Non-GMS devices**: fail-closed everywhere, or allow login and block only payments?
2. **Strictness**: `MEETS_DEVICE_INTEGRITY` only (as stated), or also require `PLAY_RECOGNIZED`
   app verdict (recommended) — and do you ever want `MEETS_STRONG_INTEGRITY` for high-value moves?
3. **Login grace window** during a Google outage: yes (minutes) or hard fail-closed?
4. Who owns the Google Cloud project / service account, and is the Play Integrity API already
   enabled for the app?
