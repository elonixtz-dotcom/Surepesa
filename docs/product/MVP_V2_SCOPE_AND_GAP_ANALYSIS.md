# SurePesa MVP V2.0: scope change and gap analysis

**Date:** 2026-12-04
**Sources:** [SUREPESA_MVP_V2_BRIEF.md](SUREPESA_MVP_V2_BRIEF.md) and [SUREPESA_Revised_MVP_V2.pdf](SUREPESA_Revised_MVP_V2.pdf), the V2 product baseline dated 04 Dec 2026. Formal sign-off is still pending.
**Compared against:** branch `feature/surepesa-sandbox-integrations` at commit `0978fcc`.
**Status:** this is a working analysis only. V2 says no implementation or GitHub changes should come from the briefing until ownership, contracts and ADRs are agreed (brief §12).

---

## 1. What changes in V2

| Topic | Before (Nov 2026 blueprint) | V2.0 baseline |
|---|---|---|
| Product structure | Six pillars: Local, PushBill, Borderless, Circles, Virtual Cards and Online, Escrow | **Three channels**: Online Payment Gateway, Physical POS Gateway and Local Payments. PushBill and Circles are part of Local Payments. USSD is an access channel, not a rail. |
| Who the users are | Mainly consumers, with a merchant portal on the side | Merchants keep the original vision. Individuals become first-class users. External payers can pay without a SurePesa account. |
| Out of scope | None | International transfers, FX, virtual cards, lending, interest, crypto and split payments. Automatic debits and live cash-in/out need separate approval. |
| PushBill call | A GSM voice call is **mandatory** before authorisation | The call is **optional or risk-based**. Voice is a trust aid, never proof of authorisation. |
| PushBill modes | One flow | **Live**: short expiry (about 4–5 min in the brief, 5–10 min in the PDF; to be tuned in testing). **Standard**: secure inbox, 24 h by default, up to 48 h if approved. |
| Bill inquiry | Not present | **Automatic bill inquiry** from a control number, QR, biller, merchant number or saved bill. Verified fields can't be overwritten, and stale bills are revalidated. |
| Circles | Tracking and coordination only, with no pooled funds | Adds **simulated funded goals** with release policies: individual allocation, joint approval, majority approval or direct payment. A commitment is not a deposit. |
| Merchant | Onboarding, dashboard and QR | Adds hosted checkout, payment links, scoped API keys, signed outbound webhooks, outlets, devices, cashiers, team roles, settlements, refunds and reconciliation. |
| Roles | Admin roles, plus maker-checker | One identity holding several server-enforced roles: 12 product roles plus contextual PushBill and Circle roles (brief §5A). |
| Recommended stack | Flutter, Express 5, Prisma, Neon | TypeScript/**NestJS**, **React Native/Expo**, Next.js, pnpm/Turborepo, Redis/BullMQ. Confirm through ADRs before implementation. |

## 2. Gap matrix (V2 requirement vs current code)

Legend: ✅ exists (may need changes) · 🟡 partial · ❌ missing · ⛔ now out of scope

### Foundation and financial core
| Requirement | Status | Evidence / note |
|---|---|---|
| Double-entry ledger, integer amounts | ✅ | `LedgerEntry`, `ledger.service.ts`, `BigInt` minor units |
| Available = confirmed − reserved; reservations | 🟡 | No explicit reservation model (one reference found). Needed for concurrent overspend and PushBill holds. |
| Payment state machine, idempotency | ✅ | `TransactionStatus`, idempotency used in 28 files. Check the states against V2: CREATED→PENDING→SUCCEEDED/FAILED/EXPIRED/CANCELLED. |
| Unknown outcome stays pending; no blind retry | 🟡 | `rail-sync.service.ts` exists. Confirm it never blind-retries. |
| Transactional outbox | ❌ | No outbox table. V2 requires atomic ledger/status/outbox writes. |
| Provider adapters plus independent simulators | 🟡 | `simulated.provider.ts`, `payin.provider.ts`, `simulator-policy.ts`. V2 wants simulator records kept **separate** from the ledger, so reconciliation means something. |
| Append-only audit log | ✅ | `AuditLog`, `admin/audit.ts` |

### Online gateway
| Requirement | Status | Note |
|---|---|---|
| Merchant onboarding plus approval | ✅ | `merchant/` Onboarding page, `Business`, KYC |
| Payment intents and attempts | 🟡 | `Transaction` and `TransactionEvent`. There is no separate intent/attempt model. |
| Hosted checkout for external payers | ❌ | No checkout app or route |
| Payment links | ❌ | None |
| Merchant API keys with scopes | ❌ | Only provider keys in `env.ts` |
| Signed outbound webhooks with retries | ❌ | Inbound provider webhooks exist. Merchant-facing outbound webhooks don't. |
| Developer portal and OpenAPI | ❌ | |

### Physical POS
| Requirement | Status | Note |
|---|---|---|
| Static/dynamic QR (TANQR) | 🟡 | `QrCode`, `qr.routes.ts` |
| Outlets, devices, cashier permissions | ❌ | `Business` has no outlets, devices or team members |
| Terminal / smartphone POS simulation | ❌ | |

### Local payments
| Requirement | Status | Note |
|---|---|---|
| Wallet: add, withdraw, send, pay, history, receipts | ✅ | `wallet.service.ts`, `receipt.service.ts`, mobile screens |
| Mobile money send and airtime | ✅ | Recent commits `f7c1bde`, `20928b7` |
| Bills catalogue (LUKU/GePG/TV) | 🟡 | `bills_screen.dart`. **Automatic bill inquiry, saved/subscribed bills and reminders are missing.** |
| PushBill Standard and Live | 🟡 | `modules/pushbill` and its state machine exist, but are **built around a mandatory voice call** (`CALL_REQUESTED → CALL_CONNECTED → BOTH_PARTIES_CONFIRMED`). They need rework: make calling optional, add the Live/Standard mode, separate expiries, a payer inbox, and a request lifecycle kept apart from the payment lifecycle. |
| Circles: connections, invites, goals | ✅ | `modules/circles`. Types match (FAMILY/STUDENT/VIKOBA/FRIENDS/CUSTOM). |
| Circles: funded goals, withdrawal policies, approvals | ❌ | Needs policy, acceptance, withdrawal-request and approval models, plus simulated goal ledger accounts. |

### Access, roles and operations
| Requirement | Status | Note |
|---|---|---|
| Personal and Business workspace switching | ❌ | `AccountType` exists, but there's no switching tied to roles |
| Merchant roles (owner, finance, cashier, developer) | ❌ | |
| Platform roles (super admin, ops, finance, risk, sandbox tester) | 🟡 | `AdminRole` and `permissions.ts`. Map these to the V2 roles. |
| Maker-checker approvals | ✅ | `ApprovalRequest` |
| Reconciliation (CSV import; matched/missing/mismatch/duplicate) | 🟡 | Reconciliation is referenced in 13 files. Check the categories against V2. |
| Settlements and refunds workflow | 🟡 | `ProviderSettlement`, refunds referenced |
| Simulated USSD menu | 🟡 | Only USSD handoff inside PushBill. No menu service. |
| English/Kiswahili readiness | ❓ | Not checked |

### Now out of scope (⛔): keep, hide or remove?
| Existing code | V2 position |
|---|---|
| `modules/borderless`, `FxQuote`, `PaymentCorridor`, `CrossBorderTransfer`, `ExchangeRate`, `fx.service.ts`, `mobile/screens/borderless` | International transfers and FX are excluded |
| `VirtualCard`, `CardEvent`, `card.service.ts`, `cards.routes.ts`, `mobile/screens/cards` | Virtual cards are excluded |
| `modules/escrow` (7 models), `mobile/screens/escrow` | Not mentioned in V2. Needs a product decision. |

**Recommendation:** don't delete these. Put them behind feature flags that are off by default, and drop them from navigation, so V2 demos and acceptance tests stay inside scope. Delete them only after a decision is recorded.

## 3. Decisions needed before coding (owner: SURECOM and the Elonix lead)

1. **Stack ADR.** V2 recommends NestJS, React Native/Expo and Turborepo, but the repo uses Express 5, Flutter and separate Vite apps. Choose between (a) keeping the current stack and recording an ADR that departs from V2, or (b) planning a migration. *This analysis recommends (a): the ledger, PushBill and Circles work already exists, and V2 says "confirm ADRs before implementation".*
2. **Fate of Borderless, Virtual Cards and Escrow** (see the table above).
3. **Live PushBill expiry**: 4–5 min (brief) or 5–10 min (PDF).
4. **The voice-call experiment**: how the call-like incoming request is tested on real Android and iOS devices.
5. **Circle release rules**, member exit, and the dispute policy for funded goals.
6. **Monorepo layout** in brief §9 (apps/personal-mobile, business-portal, hosted-checkout, …) compared with the current `backend/ mobile/ merchant/ admin/`.
7. **AGENTS.md** as the canonical file, with CLAUDE.md referring to it (brief §9). Neither exists yet.
8. **Detailed ERD, OpenAPI contracts and acceptance thresholds** (brief §6, §7, §10).

## 4. Proposed delivery order, following V2 §10

1. **Foundation**: ADRs, AGENTS.md/CLAUDE.md, OpenAPI contract, outbox, reservations, the intent/attempt split, separated simulators.
2. **Identity and roles**: workspace switching, merchant team roles, V2 platform roles, object- and tenant-level authorisation tests.
3. **Online gateway**: payment intents, hosted checkout, payment links, API keys and scopes, signed webhooks, developer portal.
4. **Physical POS**: outlets, devices, cashiers, dynamic QR, POS simulator.
5. **Local payments**: bill inquiry simulator, saved bills, the PushBill Live/Standard rework, Circles funded goals and withdrawal approvals.
6. **USSD and operations**: USSD menu simulator, settlements, refunds workflow, reconciliation categories, reports.
7. **Hardening**: duplicate-callback, concurrency, tenant-isolation and expiry tests; recovery drill; UAT.

Each step becomes GitHub issues on feature branches, reviewed through PRs (SURECOM SOP).

## 5. Production gates (unchanged, not asserted)

These are required before any live money: an NBC custody agreement, a Bank of Tanzania assessment, PDPC obligations, partner certification, a penetration test, and settlement and dispute responsibilities. Simulated balances never move to production.
