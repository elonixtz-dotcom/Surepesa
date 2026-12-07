# SurePesa POS · dedicated terminal (0.3)

Flutter web terminal for the SurePesa **test environment**. It connects to the existing shared API, merchant workspace and ledger after merchant-issued enrollment. No real provider is contacted and no real money is moved. Unpaired preview mode remains available and is clearly marked: its payments never appear in a merchant account.

## Run and verify

```sh
cd pos
flutter pub get
flutter test
flutter build web --release --no-web-resources-cdn
```

The dedicated Vercel project root is `pos/`. Its `/v1/*` rewrite points to the same `surepesa-api.vercel.app` service as the merchant portal. For local development with a different API, pass `--dart-define=POS_API_BASE_URL=https://your-test-api.example` to `flutter run` or `flutter build`. This value is a public API origin, never a token. Local cross-origin requests require the API's existing CORS allowlist to include the development origin.

## Merchant connection and test payment

Use a merchant business already marked **Approved** in Merchant → Business verification. The verified merchant sandbox uses that existing business approval; the owner and cashier do not repeat Personal App identity verification for POS eligibility. Account access, assigned roles, outlet and device status, and terminal sessions are still checked. If business approval is removed, the terminal shows Business verification guidance and stops new payment actions while retaining its enrollment and payment history.

1. In Merchant → Enterprise → POS devices, register/select an active terminal and generate a short-lived pairing code. Its business, outlet and cashier are assigned on the server.
2. On the terminal, choose **Connect merchant**, enter that code and set a six-digit test PIN. Repeat digits and counting sequences are rejected by the API.
3. Enter a whole-TZS amount, choose a method/provider, and continue. The shared API creates one pending test payment with a stable idempotency key.
4. Choose **Simulate approval** or **Simulate decline**. The terminal waits for the server result. Approved collections use the shared ledger and appear in the merchant's activity and totals; pending/failed outcomes do not count as revenue.
5. Merchant and terminal refresh status automatically. Terminal polling is every four seconds while its session is unlocked. A merchant suspension, revoked enrollment, expired session or authorization failure stops new terminal actions.

Only the enrolled device credential and terminal label are remembered in this browser's site storage. The PIN is never stored by the client; the daily session token exists only in memory. Reloading requires a PIN unlock. Merchant revocation/re-pairing invalidates an old device. **Forget this terminal on this browser** removes its local enrollment; it does not delete merchant payment history. Production native deployment requires OS-backed credential storage and device controls.

## Bill quick menu

**Pay bills** opens a bottom sheet above Collect without losing the entered amount. The menu has an automatic control-number lookup and the actual server biller catalogue. Government/GePG, TANESCO LUKU, and DAWASA water are in the existing sandbox catalogue; no NWASA integration is claimed.

Reference entry and verified bill details stay in the sheet. The amount and beneficiary come from the shared inquiry API. Fixed amounts are read-only; variable prepaid amounts must be within the returned limits. Continue opens the existing guided payment flow with that verified inquiry. The backend credits the biller destination, and merchant sales totals exclude biller collections. Unpaired preview can show the menu, but a merchant connection is required to look up and pay a bill.

The sandbox provider accepts synthetic references according to its existing documented fixtures. For example, automatic control-number lookup uses `990123456789` for a government test bill; the biller's returned amount is authoritative. References ending `000` reject and `999` expire. These are test conventions, not real institution routing rules.

## Interface and startup

The approved pearl/graphite design and provider artwork remain. Text and outlines have stronger contrast; the sheet supports compact displays and keyboard scrolling. Guided amount/method/provider/details steps and reduced-motion behavior are preserved. Mobile numbers remain synthetic `0700000001`–`0700000009`; card/account/PIN details are never collected for external rails. QR codes and receipts remain explicitly non-payable/test-only.

The build serves Flutter's CanvasKit rendering files from this same deployment with `--no-web-resources-cdn`. A startup recovery panel appears if the first Flutter frame has not arrived after 15 seconds, with reload and direct-opening actions. Framing protection remains enabled. An iframe-based simulator cannot embed this terminal; open its direct URL in the simulator's browser. The reported black screen has not been reproduced on the user's simulator, so these measures are not a claim of a confirmed simulator-specific fix.

Provider artwork is identification only, not a claim of commercial acceptance. Card network vectors are versioned; `fetch-brand-assets.sh` fetches and bundles reviewed raster logos, with a readable provider-name fallback. See `assets/brands/ATTRIBUTION.md`.

## Scope limits

Physical Android packaging, certified card-reader/printer integrations, production hardware enrollment, real TANQR, live mobile money/bank authorization and NBC custody remain separate work. This version deliberately uses the existing shared backend and ledger instead of a second financial engine.
