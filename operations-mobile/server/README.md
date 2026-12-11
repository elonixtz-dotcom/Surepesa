# Operations mobile sandbox API

This is independent of Personal wallet, Merchant, POS and their API clients. No live financial rails or real account credentials. The service is a local development server, not yet deployed on Vercel or wired to Flutter.

## Database

Neon project surepesa; dev-mvp-v2; database operations_mobile_sandbox. Apply sql/001_init.sql only there. sql/001_verify.sql tests scope isolation, replay, method selection and simulated terminal outcomes; synthetic fixtures roll back. Monetary values are integer minor-unit strings. Never use a production database. Schema owner is for migrations; configure a least-privilege runtime role before deploying.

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

Bearer auth for /v1/workspaces, then scoped /v1/workspaces/:id/accounts and /requests. POST /v1/workspaces with kind BUSINESS or WAKALA and displayName. POST accounts with provider and synthetic sampleRef (SAMPLE-...). POST requests with kind LINK/PUSHBILL, accountId, amountMinor, description and an Idempotency-Key header. Each request returns a signed sandbox checkout URL. GET /checkout/:token returns minimal JSON and supported methods. POST the same URL with method selects a sample customer method. Only an authenticated workspace owner may POST /v1/workspaces/:id/requests/:requestId/simulate with success true/false. No real provider callbacks or payouts. Duplicate successful outcomes cannot create multiple confirmation events.

Public checkout HTML, Flutter HTTP integration, real provider authorization, PIN security, notification transport, live settlement, agent operations endpoints, account verification, reconciliation and reporting are subsequent implementation. An approved customer-facing preview must explicitly show SANDBOX and never request a provider PIN.
