# Merchant setup and payment-source reports

## Product behavior

The public `Business.merchantCode` is labelled **Merchant payment ID**. It identifies a
business in SurePesa payment requests and QR codes; it is not an account tier or proof
that an external mobile-money till has been activated.

Business details and business verification remain required setup steps. First payment
is an optional suggestion, with **Skip for now**. Dismissal is a display preference
stored for that business in the current browser; it never changes payment history or
eligibility. The required setup panel disappears when its required steps are complete.

There is no business payout-account linking API in this milestone. The owner’s personal
payment methods do not establish a business payout destination. Payout artwork remains
a separately labelled **Not connected** preview and does not block the available setup
steps. Customer payment-method artwork describes payment sources, not payout accounts.

Reports owns the detailed provider breakdown. The dashboard shows a compact overview
and a link to Reports. Provider cards with no history are display placeholders with no
contribution to totals. NBC and NMB placeholders do not activate those integrations.

## Recorded source

`paymentSource` is an additive field on receipts, payment intents, activity and
reconciliation items. It separates:

- `method`: mobile money, card, bank, SurePesa wallet, or unknown.
- `brandCode` and `brandName`: a provider or card network only when recorded.
- `channel`: POS, API, dashboard, payment link or direct payment.
- `entryMethod`: QR or PushBill when known.
- `execution`: simulated, internal wallet, recorded provider, or unknown.
- `processor`: the processing adapter, distinct from a selected test brand.

A selected M-Pesa test brand is displayed as a test source. `SIMULATED` is not a mobile
network. A QR or PushBill entry without a funding provider does not become an M-Pesa,
bank or card payment. Unknown sources stay **Not recorded**. Phone prefixes, merchant
descriptions, earlier wallet top-ups and the planned custody bank are not used to infer
a payment’s funding provider. Merchant-supplied API metadata is not terminal provenance.

## Financial report

`GET /v1/business/:businessId/reports/payment-sources?from=YYYY-MM-DD&to=YYYY-MM-DD`

The existing `viewFinance` permission applies (owner or finance member). The range uses
inclusive Tanzania civil days, defaults to the last 30 days, and is bounded to 366 days.

The response includes the period, current wallet balance, aggregate totals, source
groups and daily totals for that same period. Source groups combine a funding method,
recorded brand, execution type and processor across checkout channels; `channels` and
`entryMethods` remain separate lists.

Each aggregate exposes:

| Field | Meaning |
| --- | --- |
| `settledCount` | Distinct completed receipt transactions with positive collection postings |
| `gross` | Principal received from qualifying merchant sales |
| `refundCount`, `refunds` | Refund transactions and principal returned |
| `reversalCount`, `reversals` | Reversal transactions and reversed collection amounts |
| `net` | Gross less refunds and reversals during the selected period |

Totals use ledger posting dates and all qualifying postings, not a capped display list.
Pending and failed requests are not receipts. POS bill collections are excluded from
merchant sales. Refunds and reversals follow the original collection source, including
when the original sale occurred in an earlier period. An original collection remains
part of its historical period even if a later reversal changes its transaction status.
The current wallet balance is distinct from the period’s net collection flow.

## CSV and compatibility

Reports exports `reports/transactions.csv` with `basis=posted` and its selected `from`
and `to` dates. This uses the same collection posting selection as the source report,
includes posting timestamps and signed amounts, and can reconcile to period net.
Omitting `basis` preserves the existing transaction activity export behavior.

Older frontend clients may ignore the additive source fields. The updated frontend
treats missing source fields as unrecorded while API and frontend deploy independently.
No database migration, payment-provider activation, payout linkage, custody change or
global simulator-policy change is part of this release. Real operation retains the
planned NBC custody arrangement, subject to bank agreement and the live rollout.
