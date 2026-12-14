# SUREPESA V2 integration readiness
Scope: Wakala and Business. Existing Elonix infrastructure only. MVP simulation; live provider connectivity and real money are disabled.

## 1. Retain the existing foundation
- GitHub: elonixtz-dotcom/Surepesa, feature/operations-mobile.
- Neon: surepesa development branch, operations_mobile_sandbox, migrations 001–005 verified on isolated sandbox. Migration 006 must pass checks and be applied there before its API routes can start.
- Managed Neon Auth: existing managed identity service. Real sign-in/session semantics and least-privilege runtime access must be verified before enabling connected mode.
- Vercel: existing project-k35bi, preview only. Project access remains unresolved. No duplicate project and no modification of other SurePesa deployments.
- Existing scoped agency/collection engine, device session registry and atomic recovery receipts remain the single transaction foundation. Do not create a carrier-specific duplicate financial ledger.

## 2. Infrastructure and partner access to obtain
| Priority | Required item | Ask for / verify | Foundation prepared |
|---|---|---|---|
| P0 | Existing Vercel project access | Authorize the exact Elonix project, Git source and Flutter preview configuration | Tested Flutter Web build |
| P0 | HTTPS backend runtime and secrets | Dedicated approved Node runtime/reverse proxy or reviewed serverless adaptation; TLS, secret store, limited DB role and network access. The current Node server listens on loopback; it is not itself a Vercel Function | Existing API, identity guard and sandbox SQL |
| P0 | Approved test identity | Verified Elonix Neon Auth test subject, trusted preview origin, confirmed issuer/audience/session behavior; no credentials in chat or Git | Cookie/JWT and device-session adapters |
| P1 | Mobile-money/agency partner access | Approved agency integration (M-Pesa, Airtel Money, Mixx by Yas, HaloPesa as candidates) or authorized aggregator; sandbox documentation and scoped credentials; explicit permission to link existing agents, read float/history and initiate eligible operations | Provider capability/authorization interface, durable sample attempts, local sample linking wizard |
| P1 | Business collections and banking rails | Approved mobile money/bank/card acquiring, merchant verification, settlement/refund/reconciliation APIs; establish who holds funds and who is responsible for each flow | Existing Business collection/settlement sandbox |
| P1 | No-bundle connectivity | Operator-approved zero-rating or sponsored HTTPS for required auth/API domains and associated network dependencies, coverage and commercial terms | Shared channel policy and four-environment simulator |
| P1 | USSD fallback | Approved operator/aggregator USSD service, shortcode allocation, callback authentication, verified subscriber-to-workspace authorization, session limits, supported services and charging model | Channel-neutral original-key/recovery foundation; live USSD gateway not implemented |
| P1 | Authoritative identity and compliance | Provider-controlled consent and KYC/AML requirements, applicable approvals/agreements and security assessment before real operations | Separate scoped workspaces and explicit sample authorization; actual KYC not connected |
| P2 | Callback and reconciliation infrastructure | Approved provider callback signing/mTLS/IP requirements where applicable, delivery IDs, polling/status API, timeouts, retry policy and dispute support | Scope-safe status and original-key receipt lookup; real callback verifier/worker not implemented |
| P2 | Reliability and notifications | Reviewed monitoring/alerts, audit logs with redaction, backups/restore, abuse limits, supported messaging/push channel where needed | Existing sandbox isolation and test suite; operational service not provisioned |

These are acquisition requirements, not claims that each provider exposes the listed APIs. Obtain official partner documentation and permissions; do not buy an unrelated consumer API merely because it has payment initiation. Tariffs, commissions, costs and SLAs must come from the partner. No real provider PIN/password collection. Keep secrets in the approved runtime configuration, not mobile builds or source control.

## 3. Adapter contract before plugging in a partner
- Authorization: partner-owned challenge/consent; verified agency or merchant identity and scope; explicit pending/denied/unavailable outcomes; immutable audit reference. One existing provider account must not be linked to an unauthorized owner.
- Synchronization: provider identity, permissions, balance observations, supported services, transactions, tariffs/commission records where actually available, each with source and freshness. Missing data remains unavailable, not invented or zero.
- Submit: original idempotency key persisted before sending; exact amount in integer minor units; authorized provider/operation; never retry ambiguous writes automatically on another channel.
- Status: original key and provider reference lookup; pending, definitive failure/success, unknown; distinguish approval from cash handover or settlement. Never infer a real success from a local receipt.
- Callback: verify partner-defined signature or authenticated channel, deduplicate event ID, scope and validate amount/currency/reference, enforce allowed transitions; quarantine mismatches for review.
- Reconcile: compare authoritative provider records with scoped internal instructions and outcomes; preserve source evidence. Imported history is not a new transaction or balance credit. The existing sandbox registry is NOT a live provider authorization store.
- Live readiness: partner-specific adapter, production configuration, reviewed permission model, encrypted credential handling, least-privilege DB role, durable external dispatch/reconciliation and explicit release approval. Do not flip the sandbox mode to live.

## 4. Current implementation milestone
Migration 006 and the sample provider adapter support explicit sample authorization attempts with approved/pending/denied/unavailable outcomes, account-level profiles sourced only from the existing synthetic ledger, scoped status lookup and original-key reconciliation receipt retrieval. The connected client exposes transport methods for these endpoints; its existing account UI has not yet been rewired to them. The local preview remains independently simulated. Upstream balances, history, tariff and commission fields are unavailable until a provider is authorized. No live callback, dispatch, shortcode, zero-rating or real provider request is made.

## 5. Acceptance before actual field trial
Test approved, pending, denied and unavailable provider responses, account ownership and duplicate attempts, real provider data freshness and missing fields, authorization revocation, lost-phone recovery, ambiguous response/reconciliation, with-bundle/no-bundle/data-unavailable/no-network conditions and real supported service coverage. Measure first app open to verified usable workspace (target 5–10 minutes), then first successful eligible transaction separately. Do not claim the competitive advantage as proven until measured with authorized real agents.
