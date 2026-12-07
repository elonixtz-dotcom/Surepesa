# POS and Merchant integration — test environment

The dedicated Flutter POS, existing Merchant workspace, and Express API share the same payment intents, transaction records, and double-entry ledger. There is no separate POS balance store. An unpaired terminal can still show an explicitly labelled offline preview; preview payments do not reach the Merchant workspace.

## First connected test

1. Sign in to the Merchant workspace as the owner of the business you intend to test. Its **Business verification** must be approved when the terminal simulator uses verified mode. POS uses this existing merchant approval; the owner's separate Personal App identity status is not the merchant-terminal eligibility check. Switch to **Enterprise → Preview Enterprise workspace**, then open **Outlets**. Reuse an active outlet or create one if none exists. Even a single-location business needs one outlet record, such as "Main shop"; this is a location label, not a separate business or wallet.
2. Open **POS devices**, register an active terminal for that outlet, and choose **Connect**. The one-time pairing code expires after ten minutes.
3. Open the dedicated POS in a normal browser tab. Choose **Connect merchant**, enter the code, and choose a six-digit terminal PIN. Confirm that the terminal shows the correct business and outlet.
4. Enter a whole-shilling test amount, choose a payment method and provider, and continue. Mobile-money test numbers are `0700000001` through `0700000009`.
5. Keep **Merchant → Daily activity** open. The new request appears automatically. Choose **Simulate approval** on the terminal; both views should show the same payment reference and confirmed outcome. Merchant sales and the business wallet increase only after the shared API confirms the ledger posting.
6. Repeat with **Simulate decline**, then leave a third request awaiting approval. Neither should increase revenue. Suspend the terminal in Merchant and verify that it cannot start or approve another payment until reactivated and unlocked.

The terminal and open Merchant views refresh about every four seconds after each response. Merchant polling pauses when the page is hidden and refreshes on return. This is automatic polling, not a WebSocket push connection. A network failure leaves the last known status visible and cannot turn a pending payment into a success.

## Bill selection

**Pay bills** opens a bottom sheet over Collect and preserves the amount already entered. Choose automatic control-number lookup or a configured biller, enter the reference, and inspect the returned beneficiary, institution, amount, and validity. These fields come from the shared bill-inquiry service.

Fixed bill amounts cannot be edited. LUKU prepaid amounts must fit the limits returned by the inquiry. The guided checkout begins only after that review. Bill collections credit the biller's collection account and are labelled separately in Merchant activity; they are excluded from the operator merchant's sales total.

The configured sandbox catalogue includes GePG, TANESCO LUKU, DAWASA, and the example school. NWASA is not configured. The existing simulator uses synthetic government control numbers such as `990123456789`; references ending `000` reject and `999` expire. These are test fixtures, not valid production references. Use a fresh reference for each new fixed bill test; retrying the same payment request is idempotent.

## Authorization and recovery

- Only a merchant owner can issue or revoke pairing codes. The server binds the code to the registered business, outlet, device, and permitted cashier. The default cashier is the owner issuing the code.
- Pairing codes are random, hashed, expire after ten minutes, and can be consumed once. Re-pairing invalidates the previous device credential and session.
- Only the device credential and display identity persist in browser storage. The PIN is hashed on the server and is never stored by the client. The twelve-hour session token stays in memory; a reload requires a PIN unlock.
- Five incorrect PIN attempts lock unlocking for thirty minutes. Suspension invalidates the active session and outstanding pairing code. Every terminal request rechecks the assigned user's access, business, outlet, and device status. Verified-mode terminal eligibility also rechecks the selected business's current approval, so a revoked approval blocks further terminal use.
- Create requests use stable idempotency keys. A durable test decision is applied through the shared, row-locked ledger. A timeout can be recovered without another posting or a contradictory outcome.
- Terminal test payments cannot be settled through the general hosted checkout or unrelated provider callbacks. Brand selection records the test method; it does not call a real M-Pesa, Airtel, card, bank, or NBC service.
- Pairing and terminal responses use `Cache-Control: no-store`. The credential table is never serialized through Merchant device lists.

## API contract

All terminal routes are under `/v1/pos`. Enrollment uses no personal login token; subsequent unlocks use the enrolled device token, and terminal actions use the short-lived session token.

| Method and path | Authorization | Result |
| --- | --- | --- |
| `POST /v1/business/:businessId/devices/:deviceId/pairing` | Merchant owner | One-time code, expiry, assigned device/outlet/cashier |
| `DELETE /v1/business/:businessId/devices/:deviceId/pairing` | Merchant owner | Revokes enrollment and session |
| `POST /v1/pos/pair` | One-time code and six-digit PIN | Device token, session token, expiry, terminal identity |
| `POST /v1/pos/unlock` | Device bearer token and PIN | New session token and terminal identity |
| `GET /v1/pos/me` | Session bearer token | Validated terminal identity |
| `POST /v1/pos/lock` | Session bearer token | Invalidates the session |
| `GET /v1/pos/billers` | Session bearer token | Configured government, electricity, water, and school billers |
| `POST /v1/pos/bill-inquiries` | Session bearer token | Verified or rejected inquiry, bound to the device |
| `POST /v1/pos/payments` | Session bearer token and `Idempotency-Key` | Server-created payment intent |
| `GET /v1/pos/payments` | Session bearer token | Recent device activity and Tanzania-day summary |
| `GET /v1/pos/payments/:id` | Session bearer token | Authoritative payment status and transaction reference |
| `POST /v1/pos/payments/:id/simulate` | Session bearer token | Applies `APPROVE` or `DECLINE` in the test ledger |

Terminal amounts are decimal strings in major TZS, for example `"2500.00"`. Internally, the shared engine retains integer minor units. Terminal statuses are `CREATED`, `PENDING`, `SUCCEEDED`, `FAILED`, `EXPIRED`, and `CANCELLED`; only `SUCCEEDED` counts as paid.

## Deployment

Apply these additive migrations before the new API serves traffic:

- `20261207130000_pos_terminal_connection`: separate terminal credentials and the inquiry-to-device binding.
- `20261207130100_pos_simulated_attempt`: a distinct `POS_SIMULATED` attempt method.

The deployed API currently uses the Neon branch named **staging**. Confirm the target and take a backup branch before applying schema changes. The migration files and Prisma checksums are the source of truth; never alter a migration after it has been applied.

The terminal test gate is `POS_SIMULATED_RAILS`, with `off`, `verified`, and `open` modes. If omitted, it follows the existing `SIMULATED_RAILS` setting. This rollout uses only `POS_SIMULATED_RAILS=verified`; the existing API-wide payment settings remain unchanged. In verified mode, the terminal's merchant business must have approved business verification (`Business.kycStatus=APPROVED`). Approval already recorded through Merchant submission and Admin review is reused. The assigned cashier or owner must retain active, permitted access to that business and outlet; their separate Personal App identity-verification status is not substituted for the business approval. Personal wallet verification rules remain independent. The global simulator can remain off. Terminal simulation additionally requires the existing `PAYMENT_ENV` to be non-production and `PAYMENT_PROVIDER` to be `SIMULATED`; their existing defaults are `development` and `SIMULATED`. A live payment environment or a non-simulated provider disables terminal simulation.

The POS Vercel project uses root `pos/` and a same-origin `/v1/*` rewrite to the existing API. Merchant keeps its existing rewrite. No new API credential belongs in a frontend build.

CI verifies the Merchant refresh coordinator, Flutter terminal and bottom-sheet flows, TypeScript builds, and POS API/ledger integration against an isolated PostgreSQL service. API integration tests exercise authorization, concurrency, idempotency, bill destinations, and status recovery.

## Simulator display

The Flutter web build hosts its CanvasKit resources on the same deployment, and the HTML shell offers recovery guidance if startup stalls. Framing protection remains enabled: a simulator implemented as an iframe cannot embed the POS. Open the direct terminal URL in its browser. The user's exact black-screen report remains unconfirmed until reproduced in that simulator.
