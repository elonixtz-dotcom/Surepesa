# Sandbox API setup

## Current state

The existing payment engine remains the authority for payment state and ledger posting. The `PAYIN` adapter is implemented against PayIn's documented v1 collection, disbursement, status, idempotency and signed callback contract. It stays unavailable unless all three PayIn credentials are configured. Unknown provider names still follow the existing dev-only simulator fallback; production never silently falls back.

The PayIn API base URL documented for sandbox is `https://api.sandbox.payin.co.tz/api/v1`. Register at [PayIn sandbox](https://sandbox.payin.co.tz/) and create API credentials and a webhook secret in its dashboard. Set `PAYIN_API_KEY`, `PAYIN_API_SECRET`, `PAYIN_WEBHOOK_SECRET`, and keep `PAYIN_BASE_URL` at the sandbox URL. Callbacks use `POST /v1/providers/PAYIN/callbacks` and must be configured to that externally reachable HTTPS address. The adapter verifies the documented HMAC-SHA256 over `timestamp + "." + raw body` and rejects timestamps older than five minutes. A callback is only an input to the existing idempotent rail outcome path; successful state still comes from a verified provider result, never from an HTTP 200 alone.

The app's **Send to mobile money** flow uses PayIn's documented `POST /v1/disbursement` endpoint. PayIn detects the operator from the Tanzanian recipient number. The backend moves wallet funds into the PAYIN float while the payout is pending, then confirms or reverses ledger entries from a signed callback or status query. The PayIn sandbox account must have disbursement funds for successful sandbox payouts.

### Airtime

Airtime uses Reloadly's Airtime sandbox because PayIn's published contract does not document airtime top-ups. Create an Airtime app in the Reloadly dashboard and set `RELOADLY_CLIENT_ID` and `RELOADLY_CLIENT_SECRET`. The default URLs in `.env.example` use Reloadly's sandbox. The API detects the Tanzanian operator from the recipient number, creates an asynchronous top-up, and polls the provider status through the existing rail-sync job. Unresolved top-ups stay PROCESSING with funds held; a confirmed failure creates a ledger reversal. Do not switch the base URL to production until the Reloadly account is approved and funded.

PayIn endpoints currently used (all documented): `POST /collection`, `POST /disbursement`, `GET /status/{ref}`. Collection and payout requests send `X-API-Key`, `X-API-Secret`, and `X-Idempotency-Key`. This adapter does not support PayIn account-name lookup because the documented API does not establish a lookup contract.

## Provider readiness

| Provider | State | Environment endpoint |
| --- | --- | --- |
| PayIn | Adapter implemented; sandbox URL and operations documented | `https://api.sandbox.payin.co.tz/api/v1` |
| FastLipa | Not activated; official docs page did not expose readable API contract in this inspection. Obtain sandbox URL, auth, payloads, statuses, webhook signature specification and test credentials from FastLipa support before implementing calls. | Unconfirmed; do not set production URL as sandbox |
| Snippe | Official docs describe API operations, but no sandbox base URL was confirmed. Do not send credentials or transactions to production. Adapter remains unconfigured. | Unconfirmed |

Snippe's current docs describe bearer API-key authentication, `POST /v1/payments`, payout endpoints, status queries, idempotency and HMAC webhook signatures. Before enabling, ask Snippe for a test account and explicit sandbox host; then implement/verify its adapter against that environment. Never infer a sandbox host from the production host.

## Environment variables

Copy `backend/.env.example` to `backend/.env` and retain the existing database, Neon Auth, object-storage and admin values. Relevant new variables:

| Variable | Use |
| --- | --- |
| `PAYMENT_ENV`, `PAYMENT_PROVIDER` | Environment intent and preferred rail label; the existing payment-method selection still routes calls. |
| `PAYIN_BASE_URL`, `PAYIN_API_KEY`, `PAYIN_API_SECRET`, `PAYIN_WEBHOOK_SECRET` | PayIn sandbox connection. |
| `RELOADLY_AUTH_URL`, `RELOADLY_AIRTIME_BASE_URL`, `RELOADLY_CLIENT_ID`, `RELOADLY_CLIENT_SECRET` | Reloadly Airtime sandbox connection. |
| `FASTLIPA_BASE_URL`, `FASTLIPA_API_TOKEN`, `FASTLIPA_WEBHOOK_SECRET` | Reserved until provider confirms a sandbox contract. |
| `SNIPPE_BASE_URL`, `SNIPPE_API_KEY`, `SNIPPE_API_SECRET`, `SNIPPE_WEBHOOK_SECRET` | Reserved; do not point at production for sandbox testing. |
| `SWALASMS_BASE_URL`, `SWALASMS_API_KEY`, `SWALASMS_SENDER_ID` | Reserved until SwalaSMS shares API/test credentials. |
| `FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY` | Backend-only Firebase service account settings. Do not commit values or put them in Flutter. |
| `KYC_ENV`, `KYC_PROVIDER` | Keep `mock` / `MOCK` until NIDA or another authorised provider grants API access. |
| `SETTLEMENT_ENV` | Keep `mock`; no live bank settlement is implemented. |

Production startup fails if `PAYMENT_ENV` is not explicitly production, the provider is still `SIMULATED`, or settlement is mock. This is a safety gate, not approval to enable live payments. Existing production configuration should only change after partner, contractual and regulatory readiness.

## Running the existing simulator

From `backend/`:

```powershell
npm install
npx prisma generate
npm run dev
```

The current test suite includes database integration tests and needs the configured Neon database reachable. Run `npm test`; use test account numbers ending `0000` for decline, `1111` for pending then success, `2222` for ambiguous then success, `3333` for timeout then eventual success, `4444` for eventual failure, and `5555` for unresolved pending. Keep `SIMULATED_RAILS` confined to development/test. These are simulator scenarios, not provider sandbox evidence.

## Credentials and remaining setup

1. Create PayIn sandbox account, obtain API key, API secret and webhook signing secret, then put them only in `backend/.env` or a secret manager.
2. Ask FastLipa for a dedicated sandbox URL, credentials, status/payout endpoint contracts and webhook signature/replay rules.
3. Ask Snippe support to confirm whether test mode is available and its exact base URL, credentials and whether any payout test funds are required.
4. Ask SwalaSMS for test API credentials, base URL, sender ID, delivery receipt contract and opt-in requirements.
5. For Firebase, create a Firebase project, register Android/iOS apps, install `google-services.json` / `GoogleService-Info.plist` in the generated Flutter platform folders and provision a backend service account through a secret manager. Push delivery code/device-token persistence is not yet wired in this repository.
6. Request NIDA or an authorised identity partner's written API access, test environment, data-processing terms and verification workflow. Until then, identity remains manual and must not be auto-approved.
7. Use a mock bank settlement provider until the partner bank approves the architecture and supplies an integration specification. SurePesa must not hold merchant funds in an ordinary operating account.

## Limitations

This implementation does not complete the requested merchant API-key product, hosted checkout, merchant signed webhook delivery, settlement reporting, SMS sending, Firebase push sending/device registration, or provider-backed KYC. The repository already has merchant onboarding, QR payments, transaction history, refund/ledger services, customer KYC submissions, and signed/deduplicated rail callbacks; those are the existing foundations. No database migration is required for the PayIn adapter. Do not represent mock KYC, SMS, push, settlement, or provider callbacks as real provider confirmation.
