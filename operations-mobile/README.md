# SUREPESA Mobile V2 (development)

Independent Flutter application for Business and Wakala. V2 is a candidate successor to the original Personal Mobile V1, pending team approval and market validation. The operations-mobile folder and native identifiers are retained for stable builds; final product naming is not decided. The existing mobile/, merchant/, pos/, backend/ and admin/ trees are unchanged.

## Infrastructure ownership — Elonix only
SUREPESA V2 belongs to the Elonix infrastructure account. Approved Neon project surepesa (super-king-25830398), development branch dev-mvp-v2 (br-divine-frost-b5748zf2), database operations_mobile_sandbox and the same branch's managed Neon Auth are the only supported sandbox data and identity targets. Do not connect this product to personal or other-business Neon, GitHub or Vercel accounts. Never reuse credentials between products. A backend startup guard pins the verified database host and Auth JWKS endpoint; changing targets requires reviewed configuration changes. No connection strings, passwords or tokens are committed. Production deployment requires separate approval and is not covered by this sandbox configuration.

## UI-only inheritance
Original Personal app commit cfad79bd59f3a40bccf62817f62c4a34266434cc supplies the Ledger/Solara theme, Inter and Bricolage Grotesque fonts, mark, glass panels, splash, reusable visual widgets, formatters and platform scaffolding. No old Personal screens, AppState, wallet, authentication, API clients, payment services, or financial engines in this app. New feature logic is isolated in lib/operations. Native IDs are separate.

## Current sandbox preview
Business, Wakala or both, with separate in-memory workspace state and multiple sample accounts per provider. Business payment requests support multiple open records, payer-method selection distinct from the receiving account, a local checkout preview, and explicitly simulated external gateway events (including Selcom) with duplicate-reference prevention. Wakala includes agency services and finite-reserve sample float replenishment. Separate provider confirmation and cash handover, activity inbox, session-only reports, sample transaction records and rule-based Assistant. No real links, QR, USSD, account connections, push notifications, commission data, auth, persistence or payments. Real provider settlement is not represented by the simulated collections total.

## Scope alignment — 14 December 2026
Wakala and Business are the approved direction; the mobile preview exposes normal collection checkout and QR-intent samples, not PushBill, payment links, Circles, ClaimPay or Combine Pay. The sandbox API has collection and QR-intent request kinds and separate sample settlement/refund outcomes (migration 002). Historical request kinds are retained but rejected for new requests. The mobile UI is not yet wired to this API. SQL verification is included in CI; do not apply to production. Payment links remain excluded pending reconciliation of the team document and latest direction. No production data or provider credentials. The simulated connectivity control blocks financial mutations while offline, but is not real network detection. Device safety is guidance only, not working recovery or revocation. Business settlement/refund and agency cash counts are synthetic session-only records; full refund simulation is limited to unsettled collections. Real provider status, settlement, commissions, persistent records and secure device recovery remain pending.

## Sample onboarding
The preview now uses a three-step role selection, sample account selection and review flow. Selecting both opens a switchable pair of workspaces, with independent connected account sets. This is not real registration, authentication, KYC or provider account linking. The user must not enter real credentials. Sample state still lives in memory.

## Mobile API transport
The scoped OperationsApi client is implemented for workspace discovery, sample account registration, agency position/activity, simulated agency operations, cash reconciliation, business collections and financial outcomes. It requires an explicitly configured HTTPS sandbox origin and verified session callback; no default URL, credentials, or automatic mutation retries. Mock transport tests cover the contract. Current dashboards still use independent local sample state until secure authentication and a deployed sandbox API are available.

## Connected read-only dashboard
A separate authenticated server-data view is wired into OperationsPreviewApp when an approved identity integration injects an OperationsApi for the current session. It discovers authorized workspaces, displays individual provider accounts, cash/float, last cash count, business settlement totals and recent activity, and clears records on scope changes or failed refresh. It never substitutes local sample balances for server data. The initial connected screen was read-only; the subsequent connected sample transaction layer adds controlled mutations (see below). Default main() still opens local sample onboarding. The approved identity integration must replace the API instance on identity changes and remove it at sign-out. No persistent cache or live credentials. Mock transport controller tests cover workspace isolation, response validation, exact money display, authorization loss and stale-response races.

## Connected sample transaction actions
The injected, session-bound connected dashboard now supports sample account registration, agency operations and provider outcomes, cash handover, cash count, business collections, sample payer-method selection, settlement and full pre-settlement refunds. Server reads remain authoritative; no optimistic balance updates. One in-flight write per controller; a transport uncertainty blocks additional writes and scope changes until a successful refresh and explicit retry of the original action. Creation/count retries retain the original random idempotency key and body. The retry envelope lives in memory only, not across app restart or sign-out. A durable recovery journal and verified identity lifecycle are still prerequisites for real operations. Default main() still uses local sandbox preview; no live API or identity deployment.

## Sandbox identity sessions and lost-device access
Migration 004 stores hashed issuer-session identifiers, expiry and revocation per verified owner. Every private workspace API requires an active enrolled issuer session. The injected connected app includes a session gate, session list, current-session termination and explicit remote session revocation. Enrollment and revocation of another session require a verified authentication event within five minutes; expired/revoked issuer session IDs cannot be enrolled again. Sessions expire after 24 hours; refresh does not extend them. Platform labels are self-declared, not hardware binding. The configured identity provider must issue signed, stable, non-reused sid and actual auth_time claims; this contract has not been verified against Neon Auth. No real login/OTP flow, SIM recovery, identity-provider revocation, secure hardware binding, durable offline cache or pending-operation recovery is delivered yet. In-flight accepted actions may complete; reconciliation is required. Default main() remains local sample preview. Apply 004 only to the isolated sandbox after review; CI uses ephemeral PostgreSQL.

## Locked next scope
New merchant/agent onboarding and authentication, access controls, multiple accounts per provider, verified balances and provider events, service-specific flows, authorization, reports, commissions, receipts, float supply/rebalancing and Assistant. Use the existing backend/Neon infrastructure only through approved sandbox resources and new scoped APIs. No mandatory personal wallet. Never collect provider PINs; do not infer permissions from phone numbers. Do not bring original Personal product features into V2. Preserve them only in their existing code. Personal app remains paused. Merchant and POS team work is independent.

## Preview deployment and verification
The current target is the actual Flutter Web application deployed to its own Vercel project, not an APK or a separate mockup. Native Android/iOS scaffolding is retained for later phases; do not build APKs in the current review pipeline.

Vercel project: project-k35bi (existing Elonix V2 project identified by owner; connector access pending)
Git repository: elonixtz-dotcom/Surepesa
Source branch: feature/operations-mobile
Root directory: operations-mobile
Framework: Other
Install command: echo 'Flutter preview'
Build command: bash vercel-build.sh
Output directory: build/web

Use the same stable-channel Flutter build approach as the original mobile project. GitHub Actions runs the web build, Flutter analysis/tests and API unit tests without database or provider secrets. The existing Vercel project must be authorized and linked to the correct branch before deployment. Do not create a duplicate project. Never overwrite surepesa-app, surepesa-merchant, surepesa-admin or POS.

No production DB changes or real credentials. Native signing, platform security and provider authorization remain prerequisites. Keep test disclosures visible.
