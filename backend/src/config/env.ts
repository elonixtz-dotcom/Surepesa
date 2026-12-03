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
  //   verified  only customers whose identity staff approved (default in production, so a public
  //             deployment cannot be used to create balances just by signing up)
  //   off       nobody (real rails connected)
  SIMULATED_RAILS: z.enum(['open', 'verified', 'off']).optional(),
  // Prototype convenience: route provider names with no configured adapter (MPESA_TZ,
  // AIRTEL_TZ, ...) to SimulatedProvider. Blueprint §4.3 requires production to fail closed
  // with PROVIDER_UNAVAILABLE instead, so the fallback is never applied in production,
  // regardless of this setting. Default: on in development/test, off in production.
  SIMULATE_UNCONFIGURED_PROVIDERS: z.enum(['true', 'false']).optional(),
  PAYMENT_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PAYMENT_PROVIDER: z.string().default('SIMULATED'),
  PAYIN_BASE_URL: z.string().url().default('https://api.sandbox.payin.co.tz/api/v1'),
  PAYIN_API_KEY: z.string().optional(), PAYIN_API_SECRET: z.string().optional(), PAYIN_WEBHOOK_SECRET: z.string().optional(),
  RELOADLY_AUTH_URL: z.string().url().default('https://auth.reloadly.com/oauth/token'),
  RELOADLY_AIRTIME_BASE_URL: z.string().url().default('https://topups-sandbox.reloadly.com'),
  RELOADLY_CLIENT_ID: z.string().optional(), RELOADLY_CLIENT_SECRET: z.string().optional(),
  FASTLIPA_BASE_URL: z.string().url().optional(), FASTLIPA_API_TOKEN: z.string().optional(), FASTLIPA_WEBHOOK_SECRET: z.string().optional(),
  SNIPPE_BASE_URL: z.string().url().default('https://api.snippe.sh'), SNIPPE_API_KEY: z.string().optional(), SNIPPE_API_SECRET: z.string().optional(), SNIPPE_WEBHOOK_SECRET: z.string().optional(),
  SWALASMS_BASE_URL: z.string().url().optional(), SWALASMS_API_KEY: z.string().optional(), SWALASMS_SENDER_ID: z.string().optional(),
  FIREBASE_PROJECT_ID: z.string().optional(), FIREBASE_CLIENT_EMAIL: z.string().optional(), FIREBASE_PRIVATE_KEY: z.string().optional(),
  KYC_ENV: z.enum(['mock', 'sandbox', 'production']).default('mock'), KYC_PROVIDER: z.string().default('MOCK'),
  SETTLEMENT_ENV: z.enum(['mock', 'production']).default('mock'),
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
if (parsed.data.NODE_ENV === 'production' && (parsed.data.PAYMENT_ENV !== 'production' || parsed.data.PAYMENT_PROVIDER === 'SIMULATED' || parsed.data.SETTLEMENT_ENV === 'mock')) {
  console.error('Invalid environment configuration: production requires an explicitly approved payment provider and non-mock settlement configuration');
  process.exit(1);
}

export const env = {
  ...parsed.data,
  SIMULATED_RAILS: parsed.data.SIMULATED_RAILS ?? (parsed.data.NODE_ENV === 'production' ? 'verified' : 'open'),
  // Fail closed in production no matter what the variable says (blueprint §4.3).
  SIMULATE_UNCONFIGURED_PROVIDERS:
    parsed.data.NODE_ENV !== 'production' &&
    (parsed.data.SIMULATE_UNCONFIGURED_PROVIDERS ?? 'true') === 'true',
} as const;
