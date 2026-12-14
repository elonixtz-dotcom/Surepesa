# Operations mobile sandbox API

This is independent of Personal wallet, Merchant, POS and their API clients. No live financial rails or real account credentials. The service is a local development server, not yet deployed on Vercel or wired to Flutter.

## Ownership and isolation

Elonix Primary owns the approved SUREPESA Neon project super-king-25830398; development branch br-divine-frost-b5748zf2 (dev-mvp-v2). The financial sandbox database is operations_mobile_sandbox. Neon Auth resides in neondb on the same development branch, not in a different Neon account. Never use another business's Neon endpoints. The module src/elonix-sandbox.mjs pins the verified direct DB host, Auth origin and JWKS path before any connection. It rejects alternative hosts, database names, TLS modes and connection overrides. Actual JWT issuer, audience, sid and auth_time semantics remain to be validated with the approved development identity provider; no credentials are stored in the repository. Migrations 001–004 were verified in the isolated Elonix sandbox on 14 December 2026. No production changes.

## Database

Neon project surepesa; dev-mvp-v2; database operations_mobile_sandbox. Apply sql/001_init.sql to a fresh sandbox only; then sql/002_collection_scope.sql. For a sandbox already on 001, apply only 002. Verification files run in order (001_verify before 002, then 002_verify); fixtures roll back. GitHub CI runs both on an ephemeral PostgreSQL database. Monetary values are integer minor-unit strings. Never use a production database. Schema owner is for migrations; configure a least-privilege runtime role before deploying.

## Configuration

Set via your protected sandbox environment, never commit credentials:
- OPS_MODE=sandbox
- OPS_DATABASE_URL: separate database URL with sslmode=verify-full
- OPS_AUTH_ISSUER, OPS_AUTH_AUDIENCE, OPS_AUTH_JWKS_URL: approved development Neon Auth settings, not the production issuer
- OPS_TEST_SUBJECTS: explicitly allowlisted, verified test identities
- OPS_LINK_SECRET: unique random 32+ byte secret for sandbox link signatures
- OPS_PUBLIC_ORIGIN: dedicated HTTPS sandbox origin
- PORT: local port (default 8080)

npm install; npm test; npm start. Runtime binds loopback. No password or PIN capture. The existing Neon Auth JWT verifier pattern is reused but the Personal user/wallet provisioning flow is not. Auth provider setup, login UI, rate limiting, runtime role, HTTPS deployment and security review are still pending.

## API

Bearer auth for /v1/workspaces, then scoped /v1/workspaces/:id/accounts and /requests. POST /v1/workspaces with kind BUSINESS or WAKALA and displayName. POST accounts with provider and synthetic sampleRef (SAMPLE-...). POST requests with kind COLLECTION/QR, accountId, amountMinor, description and an Idempotency-Key header. Each request returns a signed sandbox checkout URL for payment initiation testing, not a live payment-link product. Historical LINK/PUSHBILL records are retained but not available for current checkout or collection operations. GET /checkout/:token returns minimal JSON and supported methods. POST the same URL with method selects a sample customer method. Only an authenticated workspace owner may POST /v1/workspaces/:id/requests/:requestId/simulate with success true/false. No real provider callbacks or payouts. Duplicate successful outcomes cannot create multiple confirmation events. POST /v1/workspaces/:id/requests/:requestId/financial-outcome records SIMULATED_SETTLED or SIMULATED_REFUNDED only on a confirmed eligible collection; same-outcome retries are idempotent and conflicting outcomes are rejected. GET /v1/workspaces/:id/reports/summary returns gross, refunds, net, settled and awaiting settlement in TZS minor-unit strings. No real settlement or refund occurs.

Public checkout HTML, Flutter HTTP integration, real provider authorization, PIN security, notification transport, live settlement, agent operations endpoints, account verification, reconciliation and reporting are subsequent implementation. An approved customer-facing preview must explicitly show SANDBOX and never request a provider PIN.

## Wakala sandbox (migration 003)
Apply 003_agency_operations.sql after 002; verify with 003_verify.sql. The sample position begins with TZS 1,200,000 physical cash and TZS 1,000,000 fictional reserve. Provider floats begin at zero and sample refill consumes that reserve. These amounts never represent real funds. All monetary values are integer minor-unit strings.
- GET /v1/workspaces/:id/agency/position — scoped position, accounts and most recent cash count.
- GET /v1/workspaces/:id/agency/operations — scoped activity.
- POST /v1/workspaces/:id/agency/operations — accountId, service, amountMinor, SAMPLE- reference and Idempotency-Key.
- POST /v1/workspaces/:id/agency/operations/:operationId/simulate — explicit success boolean.
- POST /v1/workspaces/:id/agency/operations/:operationId/handover — confirmed: true; only after sample provider confirmation.
- POST /v1/workspaces/:id/agency/cash-count — countedMinor and Idempotency-Key. Records expected and counted cash without changing balances.
One unresolved operation per agency workspace; retries are scoped and idempotent. SEND/bills/airtime are cash-funded samples; no real customer identifiers, commissions, pooled balance or provider access. Runtime roles and secure identity setup remain pending. Mobile is not yet wired to these endpoints.

## Mobile transport foundation
The Flutter OperationsApi client defines authenticated scoped requests and same-origin public sample checkout. It requires HTTPS and explicit sandbox responses; mutations are never automatically retried. An uncertain outcome must be reconciled against the server before reuse of the original idempotency key. This client is not yet wired into sample dashboards. Verified sandbox identity, deployed HTTPS API, CORS or same-origin routing and least-privilege runtime DB role are required for connected testing. Cash-count minor-unit parsing has dedicated unit tests.

The mobile app now includes a read-only connected workspace screen, gated on injection of an approved session-bound OperationsApi. It fetches authorized workspace IDs and scoped server records. It does not perform financial mutations or silently fall back to local data. Default main() remains the local synthetic preview. Deployment, session provisioning, real authentication, persistent offline access and remote action integration remain pending.

## Connected sample actions
The injected connected dashboard now sends sample account, agency, collection, cash count, handover, provider simulation and financial-outcome operations through OperationsApi. All displayed financial records are reloaded from the server. Ambiguous results block new writes until a successful refresh and explicit replay with the original arguments; this is session-local, not a durable recovery mechanism. No actual provider, credential or production integration. Default main() remains local sample mode until an authorized identity integration supplies a session-bound API.

## Identity session registry (migration 004)
Requires signed EdDSA JWT with verified allowlisted subject, exp, iat, stable non-reused sid and actual auth_time; access JWT max age 15 minutes. Do not invent these claims in the mobile client or derive auth_time from refresh iat. Verify the approved identity provider's claim semantics before deployment; fail closed if unsupported. Enroll POST /v1/session/enroll with platform WEB/ANDROID/IOS/OTHER after fresh authentication (within five minutes). GET /v1/session and /v1/sessions require an active enrolled session. POST /v1/sessions/:id/revoke with confirmed:true revokes an owned session, requiring fresh auth for another device. Revoked issuer sessions cannot reopen; a replacement login must use a new issuer sid. Application sessions expire after 24 hours from authentication. No issuer sid or token is returned in device-list responses; only platform labels and session metadata. Private workspace routes enforce the session registry on each request. Public sample checkout remains intentionally unauthenticated and cannot execute a provider outcome. Revocation blocks later requests, not already accepted in-flight actions. It does not revoke the underlying identity-provider session, SIM or provider accounts. The Flutter gate is for an injected verified sandbox API, not a login implementation. No actual identity provider connection, durable recovery or device attestation yet. Verify 004_verify.sql in disposable sandbox CI before any approved database migration.

## Retained managed Neon Auth integration — supersedes JWT sid/auth_time assumption
Reviewed existing V1 auth_service.dart, auth-proxy.routes.ts and auth middleware. Reuse the existing provider and JWT issuer/audience verification convention; no personal wallet provisioning. The provider-session adapter requests the pinned same-branch get-session endpoint with disableCookieCache=true and disableRefresh=true. The server compares the returned user and session owner with the verified allowlisted JWT subject, requires verified email and an unexpired provider session, hashes the provider session ID, and uses its original createdAt for migration 004 freshness. JWT iat is not a substitute for login freshness. The browser holds a dedicated Secure HttpOnly host-only SameSite=Strict cookie scoped to the sandbox origin; API requests require both the JWT and a live provider session. No raw upstream session response is sent to the client. Browser routes /auth/sign-in/email, /auth/token and /auth/sign-out are disabled unless OPS_BROWSER_AUTH_ENABLED=true. Configure the approved preview origin as trusted and route app/API on the same dedicated origin; provide external login abuse/rate controls before enabling. The actual managed provider cookie name and response contract must be verified against the approved test identity; mocks are not live authentication verification. The web login is opt-in via OPS_CONNECTED_ORIGIN. The default preview remains local. Native login/secure storage, public registration, password recovery, KYC and durable recovery are still pending. No new Neon project or changes to existing Auth configuration. Documentation: https://better-auth.com/docs/concepts/session-management .
