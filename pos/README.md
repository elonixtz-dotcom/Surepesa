# SurePesa POS · standalone fourth application

Permanent product directory for the dedicated lightweight terminal. Flutter web presentation pilot first; native Android project generation, approved manufacturer SDKs and physical devices follow. No application or environment is connected to real payment rails by this pilot.

## Run
```sh
cd pos
flutter pub get
flutter run -d chrome
flutter test
flutter build web --release
```
The web deployment root, if later configured and approved, is `pos/`. Do not use the personal-app Vercel project.

## Pilot features
- Six-digit demo terminal PIN setup and unlock (no email or account login), large whole-TZS keypad, Collect/Activity/Shift/Settings navigation. QR opens directly from the payment method grid.
- External mobile money choices M-Pesa, Mixx by Yas, Airtel Money and HaloPesa. Only synthetic test numbers 0700000001–0700000009 are accepted; no network calls or PINs.
- Non-payable sample QR, card and bank placeholders, optional Live PushBill simulation.
- Separate verified sample bill destination for GePG/school fees; bill collections excluded from merchant totals.
- Explicit simulator approval/decline, pending survives navigation, duplicate initiation key protection, demo receipt copy, terminal lock and shift totals.
- Demo PIN and data exist only in memory and reset on app restart. Do not use a real password. This is not production security. No printer or certified card-reader SDK yet.

## Next implementation gate
Replace the local engine with an authenticated adapter to the existing shared API, not a new financial system. Register/activate devices through merchant-administered, expiring one-time pairing and bind cashier, business and outlet server-side. Everyday access uses PIN-only unlock of an enrolled device, with server-side verification, attempt limits, scoped short-lived sessions and revocation. Never reuse personal email sign-in at the till. The merchant dashboard manages enrollment and reads shared API activity; it is not a transaction server. The POS remains usable as an independent offline demo until the authorized API adapter is implemented. Reuse existing payment intent creation and status endpoints, implement provider-selected external collection safely, reconcile late outcomes and use server-side idempotency. Never store external wallet PINs, card PINs or full card details. Use backend-derived method capabilities, certified SDKs and approved provider arrangements. Bill payments require separate verified biller routing. Merchant receives scoped near-real-time ledger activity; Admin receives authorized oversight and exceptions. FCM is an alert transport, never proof of payment. Native Android packaging, device/SDK compatibility, real TANQR, payment rail integrations, operational acceptance and regulated rollout are separate gates. NBC custody remains future, subject to agreement.
