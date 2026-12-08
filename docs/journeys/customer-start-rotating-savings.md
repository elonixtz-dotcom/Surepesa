# Customer: start rotating savings (vikoba) in a Circle

_Traced 2026-12-08 at `ec06d0f`. Channel: mobile app._

## In one paragraph

A Circle owner or admin opens their Circle and sets up a rotation: how much everyone pays each round, weekly or monthly, the first due date, and the payout order. Sending it creates the rotation in `PENDING_ACCEPTANCE`, with the organiser already counted as agreeing. Each other member in the order has to open the rotation and tap "I agree". The rotation starts when the last one agrees. No money moves in this journey; contributions and automatic payouts happen later, in the pay journey.

## Flow

```mermaid
flowchart TD
  A([Organiser opens their Circle]) --> B[Circle screen: 'Start rotating savings' card]
  B -->|taps| C[New rotation screen]
  C -->|enters amount, weekly/monthly, first due date, drags order, unticks| C
  C -->|'From contacts'| I{{POST /v1/circles/:id/invitations}}
  I --> C
  C -->|'Ask members to agree'| V{Client check: amount > 0 and ≥ 2 members}
  V -->|no| C
  V -->|yes| P{{POST /v1/circles/:id/rotations}}
  P --> S{Server: owner/admin, Circle active, no open rotation, order = active members, date ≥ today}
  S -->|fails| E[Error shown on New rotation screen]
  S -->|ok| D[(CircleRotation PENDING_ACCEPTANCE + slots + rounds + CIRCLE_ROTATION wallet + ROTATION_CREATED event)]
  D --> R[Rotation screen: 'Waiting for N' + organiser already agreed]
  R -.->|other members find it by opening the Circle| M([Member opens the rotation])
  M -->|'I agree: amount every week/month'| A2{{POST /v1/circles/rotations/:rid/accept}}
  A2 --> D2[(slot.acceptedAt + ROTATION_ACCEPTED event)]
  D2 --> Q{Everyone agreed?}
  Q -->|no| R
  Q -->|yes| G[(Rotation ACTIVE, round 1 COLLECTING, ROTATION_STARTED event)]
```

## Steps

| # | Person does / sees | Code | System does | Data / money | Controls |
|---|---|---|---|---|---|
| 1 | Opens a Circle and sees the rotating savings card: the open rotation, or "Start rotating savings" | `mobile/lib/screens/circles/circle_detail_screen.dart:517` | Loads rotations with `GET /v1/circles/:id/rotations` | read only | auth (circlesRouter) |
| 2 | Taps start, lands on "New rotation" | `circle_detail_screen.dart:120` → `rotation_setup_screen.dart:14` | Order starts with the organiser first | none | none |
| 3 | Enters "Each member pays", picks weekly or monthly, picks the first due date (today to +365 days) | `rotation_setup_screen.dart:48`, `:73` | Amount is turned into minor units by adding `00` | none | client validation |
| 4 | Drags the payout order, unticks people not taking part, can invite from contacts | `rotation_setup_screen.dart:171`, `:56` | Invite calls the Circle invite API. Invitees can't be in the order until they join | invitation row | the screen warns about pending invitees |
| 5 | Sees a summary: pot per round, number of rounds, "each pays N times and receives once" | `rotation_setup_screen.dart:221` | none | none | none |
| 6 | Taps "Ask members to agree" | `rotation_setup_screen.dart:85` → `mobile/lib/services/circles_api.dart:220` | `POST /v1/circles/:id/rotations` with amount, frequency, startDate, order | none | zod body validation, `backend/src/modules/circles/circles-rotation.routes.ts:59` |
| 7 | waits | `backend/src/modules/circles/circles-rotation.service.ts:125` | One transaction: locks the Circle, checks role (owner/admin), Circle active, no open rotation, order valid (2–30 unique active members), amount a whole number, start ≥ today (UTC) | creates `CircleRotation`, one slot and one round per member, a `CIRCLE_ROTATION` wallet with an 8-digit pay number | row lock, `circleEvent ROTATION_CREATED` |
| 8 | Is taken straight to the Rotation screen: "Starts when everyone has agreed. Waiting for N" | `circle_detail_screen.dart:123-125`, `rotation_screen.dart:160` | Organiser's slot already counts as agreed | none | none |
| 9 | Each other member opens the Circle, then the rotation, and taps "I agree: amount every week/month" | `rotation_screen.dart:56`, `:172` | `POST /rotations/:rid/accept` → `circles-rotation.service.ts:184`: must be active member and in the order; agreeing twice does nothing | `slot.acceptedAt` | row lock, `ROTATION_ACCEPTED` event |
| 10 | When the last member agrees, the rotation starts | `circles-rotation.service.ts:173` | Round 1 set to `COLLECTING`, rotation `ACTIVE`, `currentRound = 1` | ready to take contributions into the rotation wallet | `ROTATION_STARTED` event |
| (alt) | Before it starts, the organiser can cancel | `circles-rotation.service.ts:204` | Only the organiser, only before start | status `CANCELLED` | none |

## Where it can go wrong

| Step | What fails | What the person sees | Handled? |
|---|---|---|---|
| 6 | Amount empty or fewer than 2 people ticked | "Enter how much each member pays per round" / "Choose at least two members" | yes, on the client |
| 7 | A plain member (not owner/admin) tries to start one | 403 "Only the Circle owner or an admin can start a rotation" | yes, on both sides: the app hides the start card from plain members |
| 7 | The Circle already has an open rotation | 409 "This Circle already has a rotation…" | yes |
| 7 | An invitee in the order hasn't joined yet | can't happen: the list only shows active members | yes |
| 7 | Someone left the Circle between loading and sending | 400 "Everyone in the order must be an active member" | yes |
| 7 | Pay-number collision | 503 "Could not assign a pay number. Try again." | yes |
| 9 | A member taps agree after it was cancelled | 409 "This rotation is no longer waiting for members" | yes |
| 9 | One member never agrees | the rotation waits forever; only the organiser can cancel | **no timeout or reminder** |

## Gaps and questions

1. **Members aren't told.** Nothing in `circles-rotation.service.ts` sends a notification (push, SMS or in-app) when a rotation is proposed, started or a round falls due. Members only find out by opening the Circle. This is the main thing that would make the journey stall.
2. **No end date for agreeing.** A rotation can sit in `PENDING_ACCEPTANCE` forever, and it blocks a new rotation in that Circle (`ROTATION_ALREADY_OPEN`). Add an expiry, or show the organiser who is holding it up and let them nudge.
3. ~~Plain members can open the setup screen.~~ Checked: not a gap. The card only offers "Start rotating savings" when `isOrganiser` (owner or admin) and the Circle is active (`circle_detail_screen.dart:345`, `mobile/lib/state/circle_models.dart:30`), which matches the server rule.
4. **Start date is past by the time the last member agrees.** `startDate` is only checked when the rotation is created. If agreeing takes longer than that, round 1's due date is already in the past when collection opens. Check how the pay journey treats a late round.
5. **No due-date jobs.** `backend/src/routes/cron.routes.ts` has nothing for rotations: no reminders and no handling of missed contributions when a round's due date passes. Trace the pay journey to see whether `ROTATION_REVIEW_REQUIRED` covers it.
6. **Amount conversion.** The app turns the amount into minor units by adding `00` (`rotation_setup_screen.dart:51`), and the server requires a multiple of 100. That works for TZS, but breaks for any Circle currency that doesn't use 2 decimal places.
