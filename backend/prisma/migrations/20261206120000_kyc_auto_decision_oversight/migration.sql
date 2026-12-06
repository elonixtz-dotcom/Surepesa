-- Automatic KYC decisions with admin oversight.
-- Only this feature's changes; unrelated schema drift reported by `migrate diff` is left out.

-- Lifting a suspension needs a second officer (maker-checker).
ALTER TYPE "ApprovalType" ADD VALUE 'USER_REACTIVATION';

ALTER TABLE "approval_requests" ADD COLUMN "user_id" UUID;
CREATE INDEX "approval_requests_user_id_idx" ON "approval_requests"("user_id");
ALTER TABLE "approval_requests" ADD CONSTRAINT "approval_requests_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- The decision engine's verdict: outcome, reasons, thresholds, evidence references.
ALTER TABLE "kyc_submissions" ADD COLUMN "auto_decision" JSONB;

-- When the account was suspended (the reason is in the audit log).
ALTER TABLE "users" ADD COLUMN "suspended_at" TIMESTAMP(3);
