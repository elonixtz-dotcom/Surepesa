# SUREPESA — Extended MVP V2.0
## Product and engineering briefing for Elonix, Codex and Claude
Owner: SURECOM LIMITED | Target: integrated simulated MVP | Work allocation: to be agreed jointly

## 1. Mission and scope
Preserve the original merchant payment gateway while extending it to ordinary personal users. Build one integrated product with three payment channels: Online Payment Gateway, Physical POS Gateway and Local Payments. PushBill and Circles belong within Local Payments, not separate payment rails. USSD is an alternative access channel. No live money during MVP testing.

| Area | Required capabilities |
|---|---|
| Online gateway | Merchant onboarding, payment intents, hosted checkout, payment links, API keys/scopes, developer documentation, signed webhooks and retries, external payers without SUREPESA accounts |
| Physical POS | Dedicated terminals, smartphone POS, printed/dynamic QR, outlets, devices and cashier permissions; simulated acceptance first |
| Local payments | P2P, merchant payments, bill inquiry/payment, saved/subscribed bills, PushBill and Circles |
| Wallet | Add money, withdraw, send, pay, available/reserved balances, transaction history and receipts |
| Merchant operations | Dashboard, transactions, CSV reports, reconciliation, refunds workflow, settlement tracking, team permissions |
| Access | Personal and Business workspaces, developer portal, platform administration, simulated USSD |

External customers may use supported card, bank or mobile money methods without opening a SUREPESA account. Live availability depends on approved partners. No raw card credentials stored. International transfers, FX, lending, interest, crypto and virtual cards are outside scope. Automated bill debits require separate mandates and approval.

## 2. Architecture reference
```mermaid
flowchart TD
 A[Personal mobile / Business / Checkout / Developer / Admin / USSD] --> B[Identity, API access and role enforcement]
 B --> C[Online Gateway]
 B --> D[Physical POS Gateway]
 B --> E[Local Payments]
 E --> F[PushBill and Circles]
 C --> G[Shared payment orchestration]
 D --> G
 E --> G
 F --> G
 G --> H[Wallet, double-entry ledger, risk and reconciliation]
 G --> I[Provider adapter layer]
 I --> J[Independent NBC and provider simulators]
 I -. Approved later .-> K[NBC and certified live providers]
 H --> L[PostgreSQL / audit / outbox]
 L --> M[Workers / notifications / webhooks]
```
NBC Bank is the intended custodian of customer funds in the live model, subject to formal bank agreement and regulatory validation. SUREPESA presents balances and transactions, not independent custody. Account ownership, safeguarding, settlement, liabilities and authority to transfer must be resolved before launch. Simulated balances never migrate to production.

## 3. PushBill — locked functional design
A requester asks another person to pay a verified merchant or biller directly. Funds do not pass through the requester wallet. Standard requests are asynchronous with a default 24-hour validity. Live requests are time-critical with a short configurable expiry (approximately 4–5 minutes proposed). Both share secure authorization and payment orchestration.

### Automatic bill inquiry
Enter control number, scan QR, select biller, enter merchant number or select saved bill. Retrieve institution, reference, beneficiary, description, amount and validity automatically where supported by the provider. Do not let requester overwrite verified fields. If amount is variable, validate permitted amount. Reject invalid references and revalidate changed or stale bills before payment. Simulate inquiry initially.

```mermaid
flowchart TD
 A[Choose Standard or Live] --> B[Enter control number / scan QR / select bill]
 B --> C[Provider inquiry and verification]
 C --> D[Review verified destination and amount]
 D --> E[Select payer by ID / phone / Circle]
 E --> F[Send secure request]
 F --> G[Payer reviews verified details]
 G --> H{Authorize?}
 H -->|Decline or expire| I[Close request]
 H -->|PIN or biometric-backed authorization| J[Shared payment engine]
 J --> K[Confirmed direct payment to biller]
 J --> L[Pending verification or confirmed failure]
 K --> M[Receipts and status to both parties]
```

### Reconstructed locked screen references (illustrative)
```text
+----------------------------------+
| STANDARD PUSHBILL       23h 15m  |
| From: Daniel                     |
| Verified: Example Secondary Sch. |
| Control no: 991234567890         |
| School fees                      |
| TZS 350,000                      |
| Pay directly to the school       |
| [Decline]        [Review & pay]  |
+----------------------------------+

+----------------------------------+
| LIVE PUSHBILL            04:32   |
| Daniel requests your payment     |
| Verified: Mlimani Restaurant     |
| Lunch             TZS 25,000     |
| [Call requester]*                |
| [Decline]        [Review & pay]  |
+----------------------------------+
```
*Live call-like incoming experience is a design intent, not a settled implementation. Test urgent push and genuine voice-call alternatives on real Android/iOS devices; do not misuse call-only OS APIs. No guaranteed full-screen alert. Standard PushBill does not require a call. Never authorize by voice, SMS or notification alone. PIN/OTP must not be disclosed on calls. Live status visible to both participants; timeout does not prove payment failure. Request lifecycle is separate from payment lifecycle; prevent repeat authorization and duplicate charges.

## 4. Circles — locked functional design
Permanent financial connections plus multiple shared goals. Types: Family, Student, Vikoba, Friends, Custom. Invite and accept membership, known member shortcuts, role-based access and privacy. Members cannot access other members' wallets. Tap a member to Send Money or PushBill. Goal planning supports target, duration, equal/custom contributions, group lump sum, schedules and milestones. Confirmed contributions alone increase progress.

```text
+--------------------------------------+
| MY FAMILY CIRCLE                     |
|  (Dad)   (Mum)   (Brother)  (Sister)  |
| [Send Money] [PushBill] [Invite]      |
| [New Goal]                           |
| Total goal funds: TZS 2,450,000      |
| Vacation                             |
| 1,500,000 / 2,000,000  [=======---]75%|
| School fees                          |
|   750,000 / 1,000,000  [=======---]75%|
| Emergency                            |
|   200,000 /   500,000  [====------]40%|
+--------------------------------------+

+--------------------------------------+
| CIRCLE GOAL PLANNER                  |
| Goal: Zanzibar vacation              |
| Target: TZS 2,000,000                 |
| Members: 5     Duration: 4 months    |
| Equal / Custom contribution          |
| Per member/month: TZS 100,000         |
| Group/month: TZS 500,000              |
| [Customize allocations]              |
| [Review withdrawal rules]            |
| [Create goal]                        |
+--------------------------------------+
```
```mermaid
flowchart TD
 A[Create Circle / invite members] --> B[Create goal and contribution plan]
 B --> C[Members accept withdrawal policy]
 C --> D[Contribute through payment engine]
 D --> E[Confirmed ledger posting and progress]
 E --> F[Withdrawal request]
 F --> G{Policy approvals satisfied?}
 G -->|No| H[Await / decline / dispute]
 G -->|Yes| I[Authorized destination and payment engine]
 I --> J[Confirmed payout and audit record]
```
Commitment must be meaningful: no arbitrary withdrawal by creator or member. Agree rules before contributions, including designated approvers, majority or direct merchant payment as applicable. Policy changes require member agreement. Handle missed contributions with reminders, not automatic penalties; exits, cancellation, expiry, disputes, creator departure and emergencies follow agreed rules. Real pooled funds and withdrawal restrictions require NBC and regulatory approval. Simulate first.

## 5. User experience and access
One React Native mobile app, Android-first testing with iOS compatibility; authorized Personal/Business switching. Responsive web merchant dashboard, checkout, developer and admin portals. Personal home: balance visibility, add/withdraw, send, scan/pay, bills, PushBill, Circles, activity and profile. Business: overview, transactions, online payments, POS, settlements, reports, team, integrations and settings. Checkout: merchant identity, amount, supported methods, confirmed/pending/failed status. USSD simulated menu: balance, send, merchant pay, bills, PushBill, Circles, history, account and exit. English/Kiswahili readiness, accessible low-bandwidth UX, light/dark design system. Official branding pending. Illustrations are functional references, not final styling.

## 5A. Roles, permissions and accountability
Use one identity with explicitly granted, server-enforced roles. Workspace switching changes context, not privileges. The following is the proposed permission baseline; exact permission keys and approval thresholds require technical review.

| Product role | Permitted responsibilities | Restrictions |
|---|---|---|
| Personal customer | Own wallet, send/pay, saved bills, PushBill, Circles, own history | No access to other wallets or merchant/admin data |
| External payer | Pay through scoped hosted checkout or supported POS methods; receive own receipt | No account required; no wallet or dashboard access |
| Merchant applicant | Submit business profile and verification documents | No live acceptance until approved |
| Merchant owner | Manage own business, outlets, team, integrations and reports | Tenant-scoped; sensitive actions require authorization |
| Merchant finance | Review transactions, settlements, reconciliation and reports; initiate permitted refunds | No unrestricted balance changes or role grants |
| Merchant operator/cashier | Create payment requests, accept POS/QR payments, view assigned outlet transactions | No settlement settings, API secrets or unrestricted refunds |
| Merchant developer | Manage authorized sandbox integrations, scoped API keys and webhooks | No unrelated financial or customer data |
| Platform super admin | Govern platform configuration and privileged role assignments | MFA, audit, least privilege; no direct ledger edits |
| Platform operations/support | Review merchant applications, investigate cases and transaction status within assigned scope | Mask sensitive data; no unilateral fund movement |
| Platform finance/reconciliation | Investigate mismatches and initiate controlled corrections/refunds | Independent approval for sensitive adjustments; no direct balance edits |
| Platform risk/compliance | Review verification, risk flags, restrictions and audit evidence | No unrestricted payment authorization |
| Sandbox tester | Configure simulated outcomes and execute test scenarios | Non-production only; no live credentials or funds |

### PushBill and Circle contextual roles
- PushBill requester creates, tracks and cancels eligible requests; cannot authorize on behalf of the payer or alter verified destination details. Payer reviews, authorizes or declines using their own credentials. Merchant/biller receives confirmed payment directly.
- Circle creator/administrator manages invitations and goal configuration within agreed rules; has no automatic right to withdraw pooled funds. Members accept policies, contribute, view permitted group information and request actions allowed by policy. Designated approvers vote or approve withdrawals according to the accepted policy; approval does not itself bypass payment authorization. Invitees have no group access until acceptance. No member can access another member's personal wallet.
- Service identities and merchant API keys are scoped to specific operations and tenants; they cannot inherit human administrative privileges. USSD uses the same authorization rules as mobile/web.
- Enforce object-level and tenant-level authorization on every API; test denied access, cross-tenant requests, revoked roles, expired sessions and unauthorized withdrawals. Record role changes and sensitive actions in audit logs. Separate request, approval and execution where required by financial controls.

### Development and governance roles (agent-neutral)
| Role | Accountability |
|---|---|
| SURECOM product owner | Scope, product decisions, acceptance and release authorization |
| Elonix technical lead | Architecture, contracts, technical decisions, integration and engineering review |
| Engineering contributors (seven-person team) | Assigned implementation, tests, documentation and handoffs |
| QA/security/release responsibilities | Independent verification, CI gates, security review and controlled deployment |
| Codex and Claude | Implement assigned issues, review code, document assumptions and test evidence; follow shared AGENTS.md |
| GitHub repository administrators and human CODEOWNERS | Access control, branch protection and required human reviews |
| Bank/partner and compliance stakeholders | Validate custody, integration, certification and regulatory readiness before live activation |

Specific human assignments, Codex/Claude module ownership and staffing remain subject to joint agreement. AI agents have no independent release authority or unrestricted production access.

## 6. Financial core and database
Recommended modular monolith: TypeScript, NestJS, PostgreSQL, Prisma with explicit transactions, Redis/BullMQ workers, OpenAPI, React Native/Expo, Next.js, pnpm/Turborepo, Docker. Confirm ADRs before implementation. PostgreSQL is authoritative; Redis is not a financial source of truth. Integer TZS amounts, UTC timestamps displayed in Africa/Dar_es_Salaam. Double-entry journals, balanced postings, reservations, available = confirmed minus reserved, pending incoming excluded. Atomic ledger/status/outbox writes; compensating entries, never direct balance edits. Prevent concurrent overspend and duplicates.

Domains: identity/users/roles/permissions/sessions/devices/KYC; merchants/members/outlets/devices/API keys; wallets/accounts/journals/entries/reservations; payment intents/attempts/events/provider events/refunds/receipts; PushBill requests/sessions/authorizations/events; Circles/members/invitations/goals/contribution plans/contributions/policies/acceptances/withdrawal approvals; billers/inquiries/saved bills/reminders; webhooks/deliveries/reconciliation/exceptions/outbox/audit/support/risk/limits/notifications/USSD sessions. Detailed ERD, constraints and migrations require review.

Payment states: CREATED -> PENDING -> SUCCEEDED/FAILED/EXPIRED/CANCELLED; CREATED can also expire/cancel. Success only from trusted confirmation; unknown provider outcome remains pending until resolved. No blind retry. Refund separate lifecycle. Define late-confirmation and expiry handling before implementation. Idempotency keys and unique provider event IDs; append-only audit. Reconciliation: matched, missing internally, missing at provider, amount mismatch, duplicate.

## 7. API and simulation contracts
Versioned REST /v1 and OpenAPI as shared contract. Domains: auth, me, wallets/balance/funding/withdrawals/transfers/transactions; payment-intents and checkout attempts; pushbill requests/incoming/sent/authorize/decline/cancel; circles/invitations/goals/contributions/withdrawals/approvals; billers/inquiries/payments/saved bills; merchants/POS/QR/payment links/refunds/webhooks/reconciliation. Final paths, payloads, error codes and authorization scopes to be agreed before coding. Generated clients and contract tests prevent drift.

Adapter interfaces: createPayment, queryPayment, verifyWebhook, normalizeWebhook, healthCheck; specialized bank, bill inquiry, refund and statement adapters. Independent simulated NBC, mobile money, billers, card/POS, USSD and notification services. Simulate success, failure, delay, timeout, duplicate callback, invalid signature, unknown outcome and reconciliation mismatch. Separate simulator records from internal ledger so reconciliation is meaningful. No hardcoded success.

## 8. Security and operations
Phone OTP and personal/business verification simulated initially; NIDA and business documents where applicable in approved live flows. Separate login and transaction PIN; secure credential hashing, MFA for privileged users, device/session controls, recovery, server-side RBAC and tenant isolation. Encrypt data, use secret manager, rate limits, input validation, CSRF/XSS/SQLi/SSRF protections. Signed HMAC SHA256 webhooks over timestamp and raw body, replay prevention, deduplication, HTTPS endpoint validation and retries with backoff. No secrets or real customer records in AI prompts. Configurable limits and fees (commercial values deferred), risk flags, auditable restrictions/refunds. No arbitrary admin balance edits. Support cases linked to transactions; notifications for payment, security, requests and Circle events. Backup/restore, monitoring, incident response and privacy controls.

## 9. GitHub and AI collaboration — agent neutral
SURECOM-controlled private repository, individual authorized access for developers and agents. Proposed monorepo: apps/personal-mobile, business-portal, hosted-checkout, platform-admin, developer-portal, sandbox-console, backend-api, background-worker; packages/api-contracts, api-client, shared-types, design-system; database, simulators, infrastructure, tests, docs. Keep AGENTS.md canonical and CLAUDE.md referencing it. Store product specifications, ADRs, UI references, OpenAPI, handoffs and acceptance evidence in GitHub. Protect main/develop; issue-based feature branches, isolated worktrees, reviewed PRs, human CODEOWNERS, CI lint/type/unit/integration/security scans. One primary owner per issue; coordinate shared files, serialize migrations, approve contract changes before dependent work. Never silently alter agreed scope. Cross-agent reviews supplement human review. No agent-specific module assignment yet. Agents do not automatically communicate; GitHub issues, PRs and handoffs are the shared coordination mechanism.

### Proposed AGENTS.md baseline
Read this briefing and approved repository specifications before work. Simulation only. Follow assigned issue and ownership boundaries. Use shared contracts and financial core. Never bypass authorization or ledger, introduce live credentials, fake successful transactions or silently change business rules. Add tests and documentation with every change. Report blockers and assumptions in PRs. Require CI and human approval. CLAUDE.md should reference these same rules; task division is a separate joint decision.

## 10. Implementation and acceptance
Sequence: foundation and shared contracts; identity and merchant onboarding; ledger/wallet/payment core; three channels; PushBill/Circles; USSD and operations; integration/hardening. Parallelize independent tasks against reviewed contracts and mocks. Seven Elonix developers supervise, review and release; allocation and timeline to be agreed, not inherited automatically from the original eight-week estimate.

Acceptance requires working personal and independent merchant journeys, external payer checkout, POS/QR, automatic bill inquiry, Standard and Live PushBill, Circle contribution and approved withdrawal, USSD, signed webhooks, transaction history, reports and reconciliation. Test duplicate callbacks, concurrent spending, insufficient funds, pending/timeout, invalid signatures, expired requests, unauthorized withdrawals, tenant isolation and role boundaries. Confirm no duplicate charges, balanced journals and accurate receipts. Measure latency, completion rate, pending ageing, reconciliation matches and webhook delivery. Test mobile accessibility and weak connectivity. Human QA, technical lead and SURECOM sign-off required. Detailed measurable acceptance thresholds and load targets remain to be finalized.

## 11. Production transition
Local/dev/staging/UAT simulation -> partner test API integration -> certification/security/regulatory review -> controlled pilot -> approved production. NBC custody agreement, Bank of Tanzania assessment, PDPC obligations, merchant terms, disputes, fees, settlement and operational readiness must be resolved. Real card/POS and telecom integration require approved partners. Never migrate test balances or enable live adapters by default. Test APIs are not production authorization.

## 12. Joint discussion agenda
Review this complete product baseline before assigning work. Agree exact module ownership, repository access, engineering lead, shared contracts, dependency sequencing, CI, infrastructure and review gates. Resolve Live PushBill technical experiment and final branding. Commercial fees remain deferred. Produce detailed ERD/OpenAPI, acceptance suite, actual AGENTS.md/CLAUDE.md and task backlog after alignment. No implementation or GitHub changes are represented by this briefing.

Reference basis: SUREPESA MVP Development Package v1; Revised MVP V2; agreed product and architecture discussions, including locked PushBill/Circles functional references. Diagrams and text wireframes here reconstruct the agreed concepts; they are not copies of original image assets.
