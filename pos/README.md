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
- Demo activation, large whole-TZS keypad, Collect/Activity/Shift/Settings navigation.
- External mobile money choices M-Pesa, Mixx by Yas, Airtel Money and HaloPesa. Only synthetic test numbers 0700000001–0700000009 are accepted; no network calls or PINs.
- Non-payable sample QR, card and bank placeholders, optional Live PushBill simulation.
- Separate verified sample bill destination for GePG/school fees; bill collections excluded from merchant totals.
- Explicit simulator approval/decline, pending survives navigation, duplicate initiation key protection, demo receipt copy, terminal lock and shift totals.
- Demo data exists only in memory and resets on app restart. No printer or certified card-reader SDK yet.

## Next implementation gate
Replace the local engine with an authenticated adapter to the existing shared API, not a new financial system. Register/activate devices securely and bind cashier, business and outlet server-side. Reuse existing payment intent creation and status endpoints, implement provider-selected external collection safely, reconcile late outcomes and use server-side idempotency. Never store external wallet PINs, card PINs or full card details. Use backend-derived method capabilities, certified SDKs and approved provider arrangements. Bill payments require separate verified biller routing. Merchant receives scoped near-real-time ledger activity; Admin receives authorized oversight and exceptions. FCM is an alert transport, never proof of payment. Native Android packaging, device/SDK compatibility, real TANQR, payment rail integrations, operational acceptance and regulated rollout are separate gates. NBC custody remains future, subject to agreement.
