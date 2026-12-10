# SurePesa — Google Play listing & submission pack

Everything needed to fill in the Play Console for **`tz.surepesa.surepesa`**. Copy the text blocks
as-is; the Data safety and Financial features sections are derived from what the app code actually
collects and sends, so keep them in sync if the data flows change.

> Status note: push notifications are present in the code but **off** until a Firebase
> `google-services.json` is added, and several modules (Cards, Escrow, Borderless) ship behind
> feature flags that are off by default. Describe only what is live.

---

## Store listing

### App name
SurePesa

### Short description (≤ 80 chars)
> Send money, pay bills and QR merchants, and save in groups — a Tanzanian wallet.

(79 characters.)

### Full description (≤ 4000 chars)

```
SurePesa is a Tanzanian digital wallet from SureCom. Hold money, send it to any phone,
pay merchants by QR, buy airtime, settle bills, and save together in Circles — all in one
app built for Tanzania and the shilling (TSh).

SEND AND RECEIVE
• Send money to any Tanzanian phone number in seconds.
• Show your QR code to get paid, or scan a merchant's QR to pay.
• Every payment ends in a clear receipt you can keep or share.

PAY FOR EVERYDAY THINGS
• Buy airtime and data for yourself or someone else.
• Pay bills from one place.
• Review your full history, with searchable receipts and references.

SAVE TOGETHER WITH CIRCLES
• Start a savings Circle with family, friends or colleagues.
• Rotating Circles (kibati/upato) and funded goal Circles, with clear rules everyone sees.
• Track contributions, rotations and settlements transparently.

BUILT FOR TRUST
• Sign in securely; unlock with your fingerprint, face or a PIN.
• Confirm every payment with your PIN.
• Identity verification (NIDA) keeps the network safe and compliant.
• For your safety, SurePesa does not run on a phone with Developer options or USB
  debugging switched on — this protects your money from tampering.

SurePesa is operated by SureCom. Money movement is subject to verification and applicable
Tanzanian regulations.

Need help? Contact SureCom support from inside the app.
```

### Category
Finance

### Tags / highlights
Digital wallet, money transfer, payments, savings groups, QR payments.

### Contact details
- **Email:** a monitored SureCom support address (the Play listing requires a public contact email).
- **Website / Privacy policy URL:** required — must be live before submission (see "Still to
  provide" at the end). Google requires a privacy policy for any app that collects personal or
  financial data; SurePesa does.

### Graphics checklist (produce separately)
- App icon 512×512 (the SurePesa mark — `mobile/assets/branding/icon.png` at 512 is the source).
- Feature graphic 1024×500.
- Phone screenshots (min 2, 1080p+): sign-in, home/balance, send money, QR pay, receipt, Circles.
- Optional: 7-inch / 10-inch tablet screenshots if you declare tablet support.

---

## Data safety form

Answers below reflect the code: Neon Auth for sign-in, the SurePesa API over HTTPS, KYC
(NIDA + selfie/document), payments, and FCM push (token only, when enabled). The app contains
**no advertising ID** permission and no third-party ad/analytics SDKs.

### Overview answers
- **Does your app collect or share user data?** Yes.
- **Is all user data encrypted in transit?** Yes (HTTPS/TLS to the SurePesa API and Neon Auth;
  the release build disables cleartext traffic).
- **Do you provide a way for users to request data deletion?** Yes — via SureCom support (account
  closure). State this and give the support channel.

### Data types collected

| Category | Data type | Collected | Shared | Purpose | Linked to identity | Optional? |
|---|---|---|---|---|---|---|
| Personal info | Name | Yes | No | Account, KYC | Yes | Required |
| Personal info | Email address | Yes | No | Account management (Neon Auth) | Yes | Required |
| Personal info | Phone number | Yes | Yes¹ | Account, send/receive money | Yes | Required |
| Personal info | Date of birth | Yes | No | Identity verification (KYC) | Yes | Required |
| Personal info | Other info (National ID / NIDA number, other gov ID number & type) | Yes | Yes² | Identity verification, fraud prevention, legal compliance | Yes | Required |
| Photos | Photos (selfie for liveness/face-match; ID document photo) | Yes | Yes² | Identity verification | Yes | Required |
| Financial info | User payment info (mobile-money provider + phone used as a payment method) | Yes | Yes¹ | Process transactions | Yes | Required |
| Financial info | Purchase/transaction history | Yes | Yes¹ | Process and show transactions | Yes | Required |
| Financial info | Other financial info (wallet balance, Circle contributions) | Yes | No | Core app function | Yes | Required |
| App info & performance | (none beyond crash — see note) | — | — | — | — | — |
| Device/other IDs | Push token (FCM registration token) | Yes³ | Yes³ | Send transaction/push notifications | Yes | Optional |

¹ Shared with payment providers / mobile-money rails strictly to execute a transaction the user
initiated.
² Shared with the identity-verification path (NIDA and SureCom's KYC review) for legal/compliance
and fraud-prevention purposes.
³ Only when push is enabled (requires `google-services.json`; currently off). The token is shared
with Google (FCM) as the delivery transport. Remove this row if you submit before enabling push.

### Data NOT collected (confirm these stay false)
- **Location** — not collected (no location permission).
- **Contacts** — not uploaded. A recipient's phone number is entered or picked by the user; the
  contact list is not sent to the server.
- **Advertising ID** — not used (no `AD_ID` permission; no ad SDKs).
- **Biometrics** — fingerprint/face unlock is handled by the OS on-device; the app never receives
  or stores biometric data.

### Security practices
- Data encrypted in transit: **Yes**.
- Users can request data deletion: **Yes** (via support).
- Committed to Play Families policy: N/A (not a children's app; 18+ financial service).
- Independent security review: declare only if one has actually been done.

---

## Financial features declaration

New for finance apps: the Play Console **Financial features** form must be completed.

- **Does your app provide financial features?** Yes.
- **Which features apply?**
  - **Facilitates personal / peer-to-peer money transfers or payments** — Yes (send money, QR pay,
    bill pay, airtime).
  - **E-money / digital wallet (stored value)** — Yes (users hold a shilling balance).
  - Banking / deposit-taking, lending/credit, investments/securities, crypto — **No** (unless a
    specific module is later enabled; today none of these are live).
- **Regulatory / licensing:** Tanzanian money-transfer and e-money services are regulated. Play
  will likely require proof that SureCom is licensed or authorised to provide these services (e.g.
  Bank of Tanzania authorisation / partnership with a licensed PSP). **Have this documentation
  ready** — this is the most common reason a finance app is rejected or held.
- **Country of operation:** Tanzania.

> Action: confirm with SureCom's compliance owner which licence/authorisation evidence to upload,
> before submitting the financial-features form.

---

## App content & other declarations

- **Target audience & content:** 18+ (financial service). Do not target children.
- **Ads:** No ads. Declare "No, my app does not contain ads".
- **Content rating questionnaire:** complete it; expect a rating of Everyone/PEGI 3 for content but
  keep the 18+ target audience (financial).
- **Government apps:** No.
- **Data deletion:** provide the in-app/support route and, if you add a web page, a deletion-request
  URL.
- **Permissions:** The app declares `INTERNET` and `CAMERA`. Dependencies add `ACCESS_NETWORK_STATE`
  (networking), `USE_BIOMETRIC`/`USE_FINGERPRINT` (unlock), and `POST_NOTIFICATIONS` + `WAKE_LOCK` +
  C2DM receive (push, when enabled). None are sensitive permissions requiring the permissions
  declaration form; there is no background location, SMS or call-log access.

---

## Reviewer notes (paste into "Instructions for the reviewer")

```
Thank you for reviewing SurePesa.

IMPORTANT — DEVELOPER MODE BLOCK
SurePesa is a payments app. For the user's financial safety, RELEASE builds refuse to run while
the phone has Developer options ON or USB debugging ON, and show a screen titled
"SurePesa can't run on this phone right now" explaining how to fix it. This is intentional
anti-tampering behaviour, not a bug.

To review the app normally, please test on a device or emulator with Developer options and USB
debugging turned OFF. The app then starts normally and reaches the live API.

SIGN-IN / TEST ACCOUNT
Sign-in uses email + password. Please use the test account below (synthetic data only):
  email: <provide a reviewer test account>
  password: <provide>
This account is pre-verified so you can reach the full signed-in experience without completing
NIDA identity verification.

WHAT TO EXPECT
- After sign-in you reach the wallet home (balance, quick actions, activity).
- Send money, QR pay, airtime, bills, history and Circles are reachable. Some provider rails are
  simulated in the review environment; no real money moves.
- Camera permission is used only for scanning payment QR codes and taking a verification selfie.

CONTACT
<support email> for any questions during review.
```

> Before submitting: create the synthetic reviewer test account and fill in the three
> `<…>` placeholders above.

---

## Still to provide (blocking submission)
1. **Privacy policy URL** (live page).
2. **Support email** (public).
3. **Licensing/authorisation evidence** for the Financial features form.
4. **Reviewer test account** (synthetic, pre-verified).
5. **Graphics:** 512 icon, 1024×500 feature graphic, screenshots.
6. Decide whether push is enabled before launch (affects the FCM row in Data safety).
