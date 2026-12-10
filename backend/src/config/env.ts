import 'dotenv/config';
import { z } from 'zod';

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(4000),
  DATABASE_URL: z.string().url(),
  NEON_AUTH_BASE_URL: z.string().url(),
  NEON_AUTH_JWKS_URL: z.string().url(),
  AWS_ENDPOINT_URL_S3: z.string().url(),
  AWS_ACCESS_KEY_ID: z.string().min(1),
  AWS_SECRET_ACCESS_KEY: z.string().min(1),
  AWS_REGION: z.string().min(1),
  ADMIN_JWT_SECRET: z.string().min(32),
  // Dedicated AES key for registered FCM device tokens; defaults to the admin key during rollout.
  PUSH_TOKEN_ENCRYPTION_KEY: z.string().min(32).optional(),
  KYC_BUCKET: z.string().min(1).default('kyc-documents'),
  CORS_ORIGINS: z
    .string()
    .default('')
    .transform((v) => v.split(',').map((s) => s.trim()).filter(Boolean)),
  // Signs callbacks from the simulated rail. The default is only acceptable outside production.
  SIMULATED_WEBHOOK_SECRET: z.string().min(32).default('dev-only-simulated-webhook-secret-change-me'),
  // How often the API asks rails about unresolved deposits/withdrawals. 0 disables the loop
  // (run `npm run rail-sync` from a scheduler instead).
  RAIL_SYNC_INTERVAL_MS: z.coerce.number().int().min(0).default(60_000),
  // Vercel Cron sends `Authorization: Bearer <CRON_SECRET>`; unset = the cron route is disabled.
  CRON_SECRET: z.string().min(16).optional(),
  // Who may move money through the simulated rail (which approves every deposit):
  //   open      anyone (local development)
  //   verified  only customers whose identity staff approved
  //   off       nobody (production default until real rails are configured)
  SIMULATED_RAILS: z.enum(['open', 'verified', 'off']).optional(),
  // Dedicated paired-terminal sandbox. Opting in does not enable personal deposit simulators.
  POS_SIMULATED_RAILS: z.enum(['open', 'verified', 'off']).optional(),
  // Prototype convenience: route provider names with no configured adapter (MPESA_TZ,
  // AIRTEL_TZ, ...) to SimulatedProvider. Blueprint §4.3 requires production to fail closed
  // with PROVIDER_UNAVAILABLE instead, so the fallback is never applied in production,
  // regardless of this setting. Default: on in development/test, off in production.
  SIMULATE_UNCONFIGURED_PROVIDERS: z.enum(['true', 'false']).optional(),
  PAYMENT_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PAYMENT_PROVIDER: z.string().default('SIMULATED'),
  // Explicit adapter selection; no live bill settlement provider is enabled by default.
  BILLER_PROVIDER: z.string().default('SIMULATED_BILLER'),
  BILL_PAYMENT_PROVIDER: z.string().default('UNCONFIGURED'),
  PAYIN_BASE_URL: z.string().url().default('https://api.sandbox.payin.co.tz/api/v1'),
  PAYIN_API_KEY: z.string().optional(), PAYIN_API_SECRET: z.string().optional(), PAYIN_WEBHOOK_SECRET: z.string().optional(),
  RELOADLY_AUTH_URL: z.string().url().default('https://auth.reloadly.com/oauth/token'),
  RELOADLY_AIRTIME_BASE_URL: z.string().url().default('https://topups-sandbox.reloadly.com'),
  RELOADLY_CLIENT_ID: z.string().optional(), RELOADLY_CLIENT_SECRET: z.string().optional(),
  FASTLIPA_BASE_URL: z.string().url().optional(), FASTLIPA_API_TOKEN: z.string().optional(), FASTLIPA_WEBHOOK_SECRET: z.string().optional(),
  SNIPPE_BASE_URL: z.string().url().default('https://api.snippe.sh'), SNIPPE_API_KEY: z.string().optional(), SNIPPE_API_SECRET: z.string().optional(), SNIPPE_WEBHOOK_SECRET: z.string().optional(),
  SWALASMS_BASE_URL: z.string().url().optional(), SWALASMS_API_KEY: z.string().optional(), SWALASMS_SENDER_ID: z.string().optional(),
  FIREBASE_PROJECT_ID: z.string().optional(), FIREBASE_CLIENT_EMAIL: z.string().optional(), FIREBASE_PRIVATE_KEY: z.string().optional(),
  // Play Integrity (docs/play-integrity-design.md). Inert unless ENFORCED is 'true' AND the
  // service-account credentials are set; then login and payments require a passing device verdict.
  PLAY_INTEGRITY_ENFORCED: z.enum(['true', 'false']).default('false'),
  PLAY_INTEGRITY_PACKAGE_NAME: z.string().default('tz.surepesa.surepesa'),
  // Google Cloud project number linked to Play (used by the app; kept here for reference/parity).
  PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER: z.string().optional(),
  // Service account with Play Integrity access, used to call decodeIntegrityToken. Never commit.
  PLAY_INTEGRITY_CLIENT_EMAIL: z.string().optional(), PLAY_INTEGRITY_PRIVATE_KEY: z.string().optional(),
  // How long a passing device verdict lets a user's login calls through before re-checking.
  PLAY_INTEGRITY_PASS_TTL_SECONDS: z.coerce.number().int().min(60).max(3600).default(600),
  KYC_ENV: z.enum(['mock', 'sandbox', 'production']).default('mock'), KYC_PROVIDER: z.string().default('MOCK'),
  // Automatic KYC approval: 'true' approves a case only when NIDA, liveness and face match all
  // clearly pass; anything else goes to a compliance officer. 'false' sends every case to a person.
  KYC_AUTO_APPROVE: z.enum(['true', 'false']).default('true'),
  // Pass marks (0-100) for automatic approval. They can only be raised above the built-in floors.
  KYC_LIVENESS_PASS: z.coerce.number().int().min(80).max(100).default(80),
  KYC_FACE_MATCH_PASS: z.coerce.number().int().min(85).max(100).default(85),
  SETTLEMENT_ENV: z.enum(['mock', 'production']).default('mock'),
  // MVP V2.0 puts FX/international, virtual cards (and, pending a decision, escrow) out of
  // scope. Their code stays, but the routes are only mounted when explicitly switched on.
  FEATURE_BORDERLESS: z.enum(['true', 'false']).default('false'),
  FEATURE_CARDS: z.enum(['true', 'false']).default('false'),
  FEATURE_ESCROW: z.enum(['true', 'false']).default('false'),
  // PushBill V2 (docs/product): Live requests are time-critical, Standard ones wait in an inbox.
  PUSHBILL_LIVE_TTL_SECONDS: z.coerce.number().int().min(60).max(1800).default(300),
  PUSHBILL_STANDARD_TTL_HOURS: z.coerce.number().int().min(1).max(48).default(24),
  // A first-time requester/payer pair at or above this amount (major TZS) must talk on a call first.
  PUSHBILL_CALL_THRESHOLD_TZS: z.coerce.number().int().min(0).default(100_000),
  // Hosted checkout links shown to external payers and in API responses.
  CHECKOUT_BASE_URL: z.string().url().default('http://localhost:4000/checkout'),
});

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  console.error('Invalid environment configuration:', parsed.error.flatten().fieldErrors);
  process.exit(1);
}
if (parsed.data.NODE_ENV === 'production' && parsed.data.SIMULATED_WEBHOOK_SECRET.startsWith('dev-only')) {
  console.error('Invalid environment configuration: set SIMULATED_WEBHOOK_SECRET in production');
  process.exit(1);
}
export const env = {
  ...parsed.data,
  // A missing real payment rail must never prevent unrelated routes (such as sign-in) from
  // starting. Keep production fail-closed at the payment boundary by disabling the simulator
  // unless an operator explicitly opts in after configuring an approved rail.
  SIMULATED_RAILS: parsed.data.SIMULATED_RAILS ?? (parsed.data.NODE_ENV === 'production' ? 'off' : 'open'),
  // Fail closed in production no matter what the variable says (blueprint §4.3).
  SIMULATE_UNCONFIGURED_PROVIDERS:
    parsed.data.NODE_ENV !== 'production' &&
    (parsed.data.SIMULATE_UNCONFIGURED_PROVIDERS ?? 'true') === 'true',
} as const;
