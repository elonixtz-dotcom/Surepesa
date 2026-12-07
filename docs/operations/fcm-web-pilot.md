# SUREPESA FCM web pilot

The registered Firebase project is `surepesa`. The client uses public Firebase web options and a VAPID public key. Review Firebase API key restrictions before release. No server secrets belong in the client, repository, logs or chat.

## Secure server configuration
Set `FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, and `FIREBASE_PRIVATE_KEY` directly in the API's protected environment. Prefer a narrowly scoped service account authorized to send FCM messages. Do not share or commit its JSON file. Keep staging credentials separate where possible. Review dedicated `PUSH_TOKEN_ENCRYPTION_KEY` configuration; do not rotate existing encryption keys without a migration.

## Release order
1. Review and test the PR (Flutter web build, backend typecheck/tests, native regression).
2. Confirm target database and apply only the additive WEB enum migration.
3. Configure API FCM credentials and deploy compatible API before the web client.
4. Deploy web client with HTTPS. In a signed-in test account, open Notifications and click the notification icon, then allow browser permission.
5. Use a second authorized test account to create Standard and Live PushBill requests. Verify foreground, background, permission denial, logout, account switching, expired request and unsupported-browser behaviour. Confirm no message exposes financial details or authorizes payments.
6. Check browser service worker scope, registration and server outbox metrics. Never print tokens or credentials in logs.

## Delivery
The existing long-lived API worker processes queued FCM deliveries. The Vercel serverless entrypoint does not run that worker; this pilot attempts a bounded dispatch for up to two devices when a PushBill is created. The authenticated cron endpoint /api/cron/deliver can retry queued deliveries, but a reliable scheduler/worker with an appropriate cadence still needs to be provisioned and tested for time-critical retries. FCM is best-effort; payment state must be queried from the shared API, not inferred from notifications. Browser clicks open the official production web app; foreground navigation is guarded by the authenticated app. No native packaging or merchant POS notification feature is enabled by this pilot.
