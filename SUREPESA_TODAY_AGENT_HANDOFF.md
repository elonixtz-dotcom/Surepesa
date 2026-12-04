# SUREPESA MVP V2.0 — Today's agent handoff

Session: 5 December 2026 (Tanzania)
Target: integrated Personal application and Local Payments in simulation only.

## Agreed ownership
Claude: splash, welcome, language, onboarding, registration, login, simulated OTP/KYC, PIN setup, optional biometric UX, Personal home, navigation, shared design system, authorized workspace switching, wallet funding/withdrawal, P2P, merchant payments, ordinary bills, saved bills, transaction history and receipts. Own shared bill inquiry: automatically retrieve verified institution, amount, reference, beneficiary and available provider fields; simulate invalid, expired, unavailable and paid bills. Provide PushBill and Circles entry points, not duplicate implementations.

Codex: PushBill and Circles end-to-end, including UI, APIs, domain logic, coordinated migrations, notifications, security and tests.

## PushBill
Standard: asynchronous request, default 24-hour validity, secure inbox, review, authorize/decline, expiry and cancellation. Live: immediate alert, live status and configurable short expiry (proposed five minutes); validate Android/iOS notification behavior; calling mechanism remains open. Requester selects verified destination, confirms amount and provider details, adds purpose, selects payer and sends. Payer sees identical verified details and authorizes securely. Direct merchant/biller payment, not requester wallet. Changes require fresh authorization. Separate request and payment lifecycles; handle duplicate requests, expiry races, pending outcomes and receipts.

## Circles
Family, Student, Friends, Vikoba/community and custom groups; invitations, acceptance, member directory, privacy and roles. Groups can exist without goals. Member shortcuts Send Money, PushBill, Invite. Multiple goals, confirmed contributions, targets, progress, duration, equal/custom schedules and group lump sums. Whole-TZS allocations. Members accept withdrawal/exit rules before contributing; configurable approvals, transparent records, reminders, extensions, closure, exit, disputes and creator replacement. No arbitrary withdrawals. Ledger-backed contributions and approved disbursements.

## Shared UX
Personal home: balance, Add Money, Withdraw, Send, Scan & Pay, Pay Bills, prominent PushBill/Circles, recent activity. Coordinate navigation. PushBill: type, verified destination, payer, review, send, track; incoming request shows requester, amount, recipient, purpose, expiry and approve/decline. Family Circle: member avatars, Send Money, PushBill, New Goal, Invite, goal cards and progress. Goal planner: target, duration, members, allocations. Functional references, not final branding.

## Collaboration
Read existing AGENTS.md, CLAUDE.md and architecture first. Preserve merchant functionality and three payment channels. PushBill/Circles belong within Local Payments; no second financial engine. Claude continues feature/mvp-v2-core; Codex uses separate branch from agreed commit. Agree shared identity/workspace, wallet, bill inquiry, payment intent, authorization, history, notifications, navigation and design contracts. Publish actual paths and mock fixtures. Coordinate shared files, migrations, dependencies and generated clients. Reviewed PRs and human approval; no force pushes or direct main changes. This session allocation does not replace repository-wide instructions.

## Safeguards
Simulation only. No real money, credentials or customer data. NBC intended future custodian subject to agreements and regulatory approval. No simulated balances migrate to live funds. Shared double-entry ledger, integer TZS, atomic postings, idempotency, reservations, authorization, audit and reconciliation. Pending is not success; no blind retries. No secrets in Git or prompts. Repository is public at publication; user explicitly approved this handoff. Do not publish secrets or additional sensitive specifications.

## Acceptance and response
Demonstrate onboarding through Personal home, ordinary verified bill payment, Standard PushBill direct biller payment, Live request/status, Circle creation/invitation/goal/contribution/controlled withdrawal. Test invalid references, insufficient funds, unauthorized access, duplicates, pending/failure and expiry. Report tests and blockers; session target is not a completion guarantee.
Claude: acknowledge allocation, report branch/head, existing implementation, planned paths, shared contracts and dependencies; flag overlaps before editing. Human team retains release authority.
