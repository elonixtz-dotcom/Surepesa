-- CreateEnum
CREATE TYPE "KycTier" AS ENUM ('TIER_0', 'TIER_1', 'TIER_2');

-- CreateEnum
CREATE TYPE "KycStage" AS ENUM ('DETAILS', 'AWAITING_SELFIE', 'IN_REVIEW', 'DECIDED');

-- CreateEnum
CREATE TYPE "KycCheckKind" AS ENUM ('NIDA_LOOKUP', 'LIVENESS', 'FACE_MATCH', 'DUPLICATE_IDENTITY');

-- CreateEnum
CREATE TYPE "KycCheckStatus" AS ENUM ('PASSED', 'FAILED', 'REVIEW', 'ERROR');

-- CreateEnum
CREATE TYPE "KycDecisionSource" AS ENUM ('AUTOMATED', 'MANUAL');

-- AlterTable
ALTER TABLE "users" ADD COLUMN     "kyc_tier" "KycTier" NOT NULL DEFAULT 'TIER_0',
ADD COLUMN     "national_id_hash" TEXT;

-- AlterTable
ALTER TABLE "kyc_submissions" ADD COLUMN     "decision_source" "KycDecisionSource",
ADD COLUMN     "liveness_nonce" TEXT,
ADD COLUMN     "liveness_nonce_expires_at" TIMESTAMP(3),
ADD COLUMN     "selfie_attempts" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN     "stage" "KycStage" NOT NULL DEFAULT 'DETAILS';

-- CreateTable
CREATE TABLE "kyc_checks" (
    "id" UUID NOT NULL,
    "submission_id" UUID NOT NULL,
    "kind" "KycCheckKind" NOT NULL,
    "provider" TEXT NOT NULL,
    "status" "KycCheckStatus" NOT NULL,
    "score" INTEGER,
    "reason_code" TEXT,
    "details" JSONB,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "kyc_checks_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "kyc_checks_submission_id_kind_idx" ON "kyc_checks"("submission_id", "kind");

-- CreateIndex
CREATE UNIQUE INDEX "users_national_id_hash_key" ON "users"("national_id_hash");

-- AddForeignKey
ALTER TABLE "kyc_checks" ADD CONSTRAINT "kyc_checks_submission_id_fkey" FOREIGN KEY ("submission_id") REFERENCES "kyc_submissions"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Backfill: customers already approved by staff keep sending under TIER_1 limits.
UPDATE "users" SET "kyc_tier" = 'TIER_1' WHERE "kyc_status" = 'APPROVED';
-- Submissions already decided are closed; pending ones stay with staff.
UPDATE "kyc_submissions" SET "stage" = 'DECIDED', "decision_source" = 'MANUAL' WHERE "status" IN ('APPROVED', 'REJECTED');
UPDATE "kyc_submissions" SET "stage" = 'IN_REVIEW' WHERE "status" = 'PENDING';
