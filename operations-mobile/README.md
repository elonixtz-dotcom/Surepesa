# SUREPESA operations mobile (working name)

Independent Flutter mobile app for businesses and Wakala. The existing mobile/, merchant/, pos/, backend/ and admin/ trees are unchanged.

## UI-only inheritance
Original Personal app commit cfad79bd59f3a40bccf62817f62c4a34266434cc supplies the Ledger/Solara theme, Inter and Bricolage Grotesque fonts, mark, glass panels, splash, reusable visual widgets, formatters and platform scaffolding. No old Personal screens, AppState, wallet, authentication, API clients, payment services, or financial engines in this app. New feature logic is isolated in lib/operations. Native IDs are separate.

## Current sandbox preview
Workspace selection, provider connection samples, cash-in/out, send, bills, electricity, airtime, school fees, float replenishment using a finite fictional reserve, collection/link/PushBill request previews, activity and low-float assistance. All balances, references and provider responses are synthetic. Confirmation and cash handover are distinct. Failures leave balances unchanged. Nothing persists after restart; no real login, links, USSD, payments, provider notifications, receipts or integration.

## Locked next scope
New merchant/agent onboarding and authentication, access controls, multiple accounts per provider, verified balances and provider events, service-specific flows, authorization, reports, commissions, receipts, float supply/rebalancing and Assistant. Use the existing backend/Neon infrastructure only through approved sandbox resources and new scoped APIs. No mandatory personal wallet. Never collect provider PINs; do not infer permissions from phone numbers. Preserve original PushBill/Circles/Combine Pay; adapt only approved features; ClaimPay deferred. Personal app remains paused. Merchant and POS team work is independent.

## Verification
flutter pub get
flutter analyze
flutter test
flutter build web --release

No production DB changes or real credentials. Native signing, platform security and provider authorization remain prerequisites. Keep test disclosures visible.
