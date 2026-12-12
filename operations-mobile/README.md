# SUREPESA Mobile V2 (development)

Independent, installable Flutter mobile application for Business and Wakala. V2 is a candidate successor to the original Personal Mobile V1, pending team approval and market validation. The operations-mobile folder and native identifiers are retained for stable builds; final product naming is not decided. The existing mobile/, merchant/, pos/, backend/ and admin/ trees are unchanged.

## UI-only inheritance
Original Personal app commit cfad79bd59f3a40bccf62817f62c4a34266434cc supplies the Ledger/Solara theme, Inter and Bricolage Grotesque fonts, mark, glass panels, splash, reusable visual widgets, formatters and platform scaffolding. No old Personal screens, AppState, wallet, authentication, API clients, payment services, or financial engines in this app. New feature logic is isolated in lib/operations. Native IDs are separate.

## Current sandbox preview
Business, Wakala or both, with separate in-memory workspace state and multiple sample accounts per provider. Business payment requests support multiple open records, payer-method selection distinct from the receiving account, a local checkout preview, and explicitly simulated external gateway events (including Selcom) with duplicate-reference prevention. Wakala includes agency services and finite-reserve sample float replenishment. Separate provider confirmation and cash handover, activity inbox, session-only reports, sample transaction records and rule-based Assistant. No real links, QR, USSD, account connections, push notifications, commission data, auth, persistence or payments. Real provider settlement is not represented by the simulated collections total.

## Locked next scope
New merchant/agent onboarding and authentication, access controls, multiple accounts per provider, verified balances and provider events, service-specific flows, authorization, reports, commissions, receipts, float supply/rebalancing and Assistant. Use the existing backend/Neon infrastructure only through approved sandbox resources and new scoped APIs. No mandatory personal wallet. Never collect provider PINs; do not infer permissions from phone numbers. Preserve original PushBill/Circles/Combine Pay; adapt only approved features; ClaimPay deferred. Personal app remains paused. Merchant and POS team work is independent.

## Verification
flutter pub get
flutter analyze
flutter test
flutter build apk --debug

The dedicated GitHub Actions workflow builds the native Android development APK and runs Flutter tests plus the standalone sandbox API security tests. It uses no database credentials or real payment-provider secrets. The APK is for internal testing only. iOS release signing and native build verification remain outstanding. Vercel can host the Flutter web build of this same application when the separate surepesa-mobile-v2 project is authorized; there is no alternative browser-only product.

No production DB changes or real credentials. Native signing, platform security and provider authorization remain prerequisites. Keep test disclosures visible.
