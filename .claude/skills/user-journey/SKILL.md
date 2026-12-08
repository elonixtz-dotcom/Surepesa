---
name: user-journey
description: Trace how a person moves through SurePesa for one goal (e.g. "customer creates a Circle", "merchant takes a POS payment", "admin approves KYC") — screen by screen, tap by tap, down to the API route, service, database writes and money movement — and write it up as a journey map with a flow diagram, file:line references and the gaps found. Use when analysing a feature, reviewing a flow before a PR, onboarding someone to an area, or asking "what happens when a user does X?". Also maps all journeys for one actor or app when asked for an overview.
argument-hint: "<actor> <goal>  |  --map <app|actor>"
---

# /user-journey

Follow one person through one goal, from the first thing they see to the last thing that changes. The output answers: **where do they start, what do they tap, what does the system do, what do they see next, and where can it go wrong.**

Idea and the domain → flow → step hierarchy adapted from the MIT-licensed Understand Anything plugin (`domain-analyzer` agent). This version needs no install, no build and no generated graph: it reads the code directly.

## Arguments

- `<actor> <goal>` — e.g. `customer "create a savings Circle"`, `merchant "refund a POS sale"`, `admin "approve a KYC case"`, `ussd-user "check balance"`.
- `--map <app|actor>` — overview mode: list every journey for one app (`mobile`, `merchant`, `admin`, `pos`, `ussd`) or actor, one line each, without deep tracing. Use it to pick what to trace next.
- No arguments: ask which actor and goal, offering the overview as an option.

## SurePesa map (where to look)

| Channel / actor | Code | Entry points |
|---|---|---|
| Customer app (Flutter) | `mobile/lib/` | `screens/**` (UI), `state/**` (state + models), `services/*_api.dart` (HTTP calls), `widgets/**` |
| POS app (Flutter) | `pos/lib/` | same layout as mobile |
| Merchant portal (Vite + React) | `merchant/src/` | pages/routes → API client |
| Admin console (Vite + React) | `admin/src/` | pages/routes → API client → `backend/src/admin/**` |
| USSD | `backend/src/modules/ussd/` | `ussd.routes.ts` → `ussd.service.ts` menu tree |
| Backend API (Express + Prisma) | `backend/src/` | `modules/<area>/*.routes.ts` → `*.service.ts` → Prisma (`backend/prisma/schema.prisma`); `routes/*.routes.ts`; `admin/routes/*.routes.ts` |
| External rails | webhooks (`routes/card-webhooks.routes.ts`, `modules/gateway/**`), cron (`routes/cron.routes.ts`) | callbacks and scheduled steps that continue a journey without the user |

Verify these paths before relying on them; the layout changes.

## How to trace (one journey)

1. **Find the starting point.** Grep the client for the screen/page the actor opens for this goal (titles, button labels, route names). Note the file:line of the entry widget/page.
2. **Walk the UI.** For each screen: what is shown, what the person can tap/type, which validation runs client-side, and which screen/sheet comes next (`Navigator.push`, `go_router`, `showModalBottomSheet`, React router `navigate`). Record back/cancel paths.
3. **Cross to the API.** At every action that calls the network, find the call in `services/*_api.dart` (or the web API client) and match the method + path to the Express route. Record the request fields that matter.
4. **Follow the backend.** Route → middleware (auth, KYC tier, idempotency, rate limit) → service function → Prisma writes (which models/fields change) → side effects (ledger entries, escrow holds, payment-rail calls, notifications, audit log rows, maker-checker approval requests).
5. **Follow the money.** For any step that moves funds: source, destination, amount rule, fees, which rail, whether it is held/escrowed, and what makes it final or reversible.
6. **Follow the async tail.** Webhooks, cron jobs and callbacks that finish the journey later. What does the person see while waiting, and how are they told the result?
7. **Back to the person.** What the response renders: success screen, error message, pending state, and where they land afterwards.
8. **Branches.** For each step, list the realistic failures (validation, insufficient balance, KYC limit, rail timeout, duplicate submit, network loss, approval rejected) and what the person sees for each. Mark any branch with no handling.

Read the code; do not guess. If a step cannot be confirmed, write it as **unverified** with what is missing. Do not invent flows that are not in the code. Use only synthetic data in examples (SOP).

## Output

Write `docs/journeys/<actor>-<goal-kebab>.md` (create the folder if needed) and add a line for it to `docs/journeys/README.md`. Structure:

```markdown
# <Actor>: <goal>
_Traced <YYYY-MM-DD> at <short commit hash>. Channels: <mobile | pos | merchant | admin | ussd>_

## In one paragraph
Who, why, where they start, where they end, and whether money moves.

## Flow
```mermaid
flowchart TD
  A([Person opens …]) --> B[Screen: …]
  B -->|taps …| C{{POST /api/…}}
  C --> D[(DB: Model.field)]
  C -->|error| E[Screen shows …]
  …
```
Shapes: `([ ])` person, `[ ]` screen, `{{ }}` API call, `[( )]` database write, `[/ /]` external rail or webhook, `{ }` decision.

## Steps
| # | Person does / sees | Code | System does | Data / money | Controls |
|---|---|---|---|---|---|
| 1 | … | `mobile/lib/…:42` | … | … | auth, audit, maker-checker… |

## Where it can go wrong
| Step | What fails | What the person sees | Handled? |

## Gaps and questions
Dead ends, missing error states, steps with no audit row, money moves without a confirm screen, mismatches between client and API, unverified steps.
```

Keep it tight: 5–15 steps for one journey. Link every code reference as `path:line`.

## Overview mode (`--map`)

List journeys as `Domain → Flow (entry point) → one-line outcome`, grouped by domain (e.g. Wallet, Pay, Circles, Escrow, Cards, Bills, PushBill, Borderless, KYC, Merchant gateway, Admin ops). Aim for 2–6 domains and 2–5 flows each. Write it to `docs/journeys/README.md` under a `## Map` heading, keeping any existing traced-journey links. Mark which flows already have a traced journey file.

## When done

Tell the user in a few lines: the path walked, how many steps, the most important gaps, and the file written.
