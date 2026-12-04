-- CreateEnum
CREATE TYPE "PushBillMode" AS ENUM ('LIVE', 'STANDARD');

-- CreateEnum
CREATE TYPE "PushBillCallPolicy" AS ENUM ('OPTIONAL', 'REQUIRED');

-- CreateEnum
CREATE TYPE "BillerCategory" AS ENUM ('ELECTRICITY', 'GOVERNMENT', 'TV', 'WATER', 'SCHOOL', 'OTHER');

-- CreateEnum
CREATE TYPE "BillAmountType" AS ENUM ('FIXED', 'VARIABLE');

-- CreateEnum
CREATE TYPE "BillInquiryStatus" AS ENUM ('VERIFIED', 'REJECTED', 'EXPIRED');

-- CreateEnum
CREATE TYPE "CircleGoalFunding" AS ENUM ('TRACKING_ONLY', 'FUNDED');

-- CreateEnum
CREATE TYPE "CircleReleasePolicy" AS ENUM ('INDIVIDUAL_ALLOCATION', 'JOINT_APPROVAL', 'MAJORITY_APPROVAL', 'DIRECT_PAYMENT');

-- CreateEnum
CREATE TYPE "CircleWithdrawalStatus" AS ENUM ('PENDING_APPROVAL', 'APPROVED', 'REJECTED', 'EXECUTED', 'FAILED', 'CANCELLED');

-- CreateEnum
CREATE TYPE "CircleWithdrawalDestination" AS ENUM ('MEMBER_WALLET', 'MERCHANT');

-- CreateEnum
CREATE TYPE "CircleApprovalDecision" AS ENUM ('APPROVE', 'REJECT');

-- CreateEnum
CREATE TYPE "MerchantRole" AS ENUM ('OWNER', 'FINANCE', 'CASHIER', 'DEVELOPER');

-- CreateEnum
CREATE TYPE "PosDeviceKind" AS ENUM ('TERMINAL', 'SMARTPHONE', 'PRINTED_QR');

-- CreateEnum
CREATE TYPE "PosDeviceStatus" AS ENUM ('ACTIVE', 'SUSPENDED', 'RETIRED');

-- CreateEnum
CREATE TYPE "PaymentIntentStatus" AS ENUM ('CREATED', 'PENDING', 'SUCCEEDED', 'FAILED', 'EXPIRED', 'CANCELLED');

-- CreateEnum
CREATE TYPE "PaymentIntentChannel" AS ENUM ('API', 'DASHBOARD', 'PAYMENT_LINK', 'POS');

-- CreateEnum
CREATE TYPE "PaymentAttemptMethod" AS ENUM ('WALLET', 'MOBILE_MONEY');

-- CreateEnum
CREATE TYPE "PaymentAttemptStatus" AS ENUM ('PENDING', 'SUCCEEDED', 'FAILED');

-- CreateEnum
CREATE TYPE "WebhookDeliveryStatus" AS ENUM ('PENDING', 'SUCCEEDED', 'DEAD');

-- AlterEnum
ALTER TYPE "WalletKind" ADD VALUE 'CIRCLE_GOAL';

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "TransactionType" ADD VALUE 'MERCHANT_COLLECTION';
ALTER TYPE "TransactionType" ADD VALUE 'CIRCLE_CONTRIBUTION';
ALTER TYPE "TransactionType" ADD VALUE 'CIRCLE_RELEASE';

-- AlterEnum
ALTER TYPE "PushBillDestinationKind" ADD VALUE 'CONTROL_NUMBER';

-- AlterTable
ALTER TABLE "pushbill_sessions" ADD COLUMN     "bill_inquiry_id" UUID,
ADD COLUMN     "call_policy" "PushBillCallPolicy" NOT NULL DEFAULT 'REQUIRED',
ADD COLUMN     "mode" "PushBillMode" NOT NULL DEFAULT 'LIVE';

-- AlterTable
ALTER TABLE "circle_goals" ADD COLUMN     "funding" "CircleGoalFunding" NOT NULL DEFAULT 'TRACKING_ONLY',
ADD COLUMN     "policy_version" INTEGER NOT NULL DEFAULT 1,
ADD COLUMN     "release_policy" "CircleReleasePolicy",
ADD COLUMN     "wallet_id" UUID;

-- CreateTable
CREATE TABLE "billers" (
    "id" UUID NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "category" "BillerCategory" NOT NULL,
    "reference_label" TEXT NOT NULL,
    "reference_pattern" TEXT NOT NULL,
    "business_id" UUID NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "billers_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "bill_inquiries" (
    "id" UUID NOT NULL,
    "biller_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "reference" TEXT NOT NULL,
    "status" "BillInquiryStatus" NOT NULL,
    "beneficiary_name" TEXT,
    "description" TEXT,
    "amount_type" "BillAmountType" NOT NULL,
    "amount" BIGINT,
    "min_amount" BIGINT,
    "max_amount" BIGINT,
    "currency_code" TEXT NOT NULL DEFAULT 'TZS',
    "valid_until" TIMESTAMP(3),
    "provider_ref" TEXT,
    "failure_reason" TEXT,
    "fingerprint" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "bill_inquiries_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "saved_bills" (
    "id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "biller_id" UUID NOT NULL,
    "reference" TEXT NOT NULL,
    "nickname" TEXT,
    "reminder_day" INTEGER,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "saved_bills_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "bill_payments" (
    "id" UUID NOT NULL,
    "inquiry_id" UUID NOT NULL,
    "biller_id" UUID NOT NULL,
    "payer_id" UUID NOT NULL,
    "reference" TEXT NOT NULL,
    "amount" BIGINT NOT NULL,
    "transaction_id" UUID NOT NULL,
    "pushbill_session_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "bill_payments_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_goal_approvers" (
    "id" UUID NOT NULL,
    "goal_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,

    CONSTRAINT "circle_goal_approvers_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_goal_policy_acceptances" (
    "id" UUID NOT NULL,
    "goal_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "policy_version" INTEGER NOT NULL,
    "accepted_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "circle_goal_policy_acceptances_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_withdrawals" (
    "id" UUID NOT NULL,
    "goal_id" UUID NOT NULL,
    "requester_id" UUID NOT NULL,
    "amount" BIGINT NOT NULL,
    "currency_code" TEXT NOT NULL DEFAULT 'TZS',
    "destination" "CircleWithdrawalDestination" NOT NULL,
    "business_id" UUID,
    "reason" TEXT,
    "status" "CircleWithdrawalStatus" NOT NULL DEFAULT 'PENDING_APPROVAL',
    "policy" "CircleReleasePolicy" NOT NULL,
    "approvals_required" INTEGER NOT NULL,
    "transaction_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "decided_at" TIMESTAMP(3),
    "executed_at" TIMESTAMP(3),

    CONSTRAINT "circle_withdrawals_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_withdrawal_approvals" (
    "id" UUID NOT NULL,
    "withdrawal_id" UUID NOT NULL,
    "approver_id" UUID NOT NULL,
    "decision" "CircleApprovalDecision" NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "circle_withdrawal_approvals_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "merchant_members" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "role" "MerchantRole" NOT NULL,
    "outlet_id" UUID,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "created_by_id" UUID,

    CONSTRAINT "merchant_members_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "outlets" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "region" TEXT,
    "address" TEXT,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "outlets_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "pos_devices" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "outlet_id" UUID NOT NULL,
    "kind" "PosDeviceKind" NOT NULL,
    "label" TEXT NOT NULL,
    "serial" TEXT NOT NULL,
    "status" "PosDeviceStatus" NOT NULL DEFAULT 'ACTIVE',
    "last_seen_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "pos_devices_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "payment_intents" (
    "id" UUID NOT NULL,
    "reference" TEXT NOT NULL,
    "business_id" UUID NOT NULL,
    "outlet_id" UUID,
    "pos_device_id" UUID,
    "payment_link_id" UUID,
    "api_key_id" UUID,
    "created_by_user_id" UUID,
    "channel" "PaymentIntentChannel" NOT NULL,
    "amount" BIGINT NOT NULL,
    "currency_code" TEXT NOT NULL DEFAULT 'TZS',
    "description" TEXT,
    "merchant_reference" TEXT,
    "status" "PaymentIntentStatus" NOT NULL DEFAULT 'CREATED',
    "checkout_token" TEXT NOT NULL,
    "idempotency_key" TEXT,
    "transaction_id" UUID,
    "expires_at" TIMESTAMP(3) NOT NULL,
    "succeeded_at" TIMESTAMP(3),
    "metadata" JSONB,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "payment_intents_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "payment_attempts" (
    "id" UUID NOT NULL,
    "intent_id" UUID NOT NULL,
    "method" "PaymentAttemptMethod" NOT NULL,
    "payer_user_id" UUID,
    "payer_phone" TEXT,
    "transaction_id" UUID,
    "status" "PaymentAttemptStatus" NOT NULL DEFAULT 'PENDING',
    "failure_code" TEXT,
    "failure_reason" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "payment_attempts_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "payment_links" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "token" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "amount" BIGINT,
    "currency_code" TEXT NOT NULL DEFAULT 'TZS',
    "single_use" BOOLEAN NOT NULL DEFAULT false,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "expires_at" TIMESTAMP(3),
    "created_by_user_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "payment_links_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "merchant_api_keys" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "prefix" TEXT NOT NULL,
    "secret_hash" TEXT NOT NULL,
    "scopes" TEXT[],
    "environment" TEXT NOT NULL DEFAULT 'SANDBOX',
    "last_used_at" TIMESTAMP(3),
    "revoked_at" TIMESTAMP(3),
    "created_by_user_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "merchant_api_keys_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "webhook_endpoints" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "url" TEXT NOT NULL,
    "secret_ciphertext" TEXT NOT NULL,
    "events" TEXT[],
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "webhook_endpoints_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "webhook_deliveries" (
    "id" UUID NOT NULL,
    "endpoint_id" UUID NOT NULL,
    "event_id" TEXT NOT NULL,
    "event_type" TEXT NOT NULL,
    "payload" JSONB NOT NULL,
    "status" "WebhookDeliveryStatus" NOT NULL DEFAULT 'PENDING',
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "next_attempt_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "last_status_code" INTEGER,
    "last_error" TEXT,
    "delivered_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "webhook_deliveries_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ussd_sessions" (
    "id" UUID NOT NULL,
    "session_id" TEXT NOT NULL,
    "phone_number" TEXT NOT NULL,
    "user_id" UUID,
    "last_input" TEXT,
    "ended_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ussd_sessions_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "billers_code_key" ON "billers"("code");

-- CreateIndex
CREATE UNIQUE INDEX "billers_business_id_key" ON "billers"("business_id");

-- CreateIndex
CREATE INDEX "bill_inquiries_user_id_created_at_idx" ON "bill_inquiries"("user_id", "created_at");

-- CreateIndex
CREATE INDEX "bill_inquiries_biller_id_reference_idx" ON "bill_inquiries"("biller_id", "reference");

-- CreateIndex
CREATE UNIQUE INDEX "saved_bills_user_id_biller_id_reference_key" ON "saved_bills"("user_id", "biller_id", "reference");

-- CreateIndex
CREATE UNIQUE INDEX "bill_payments_transaction_id_key" ON "bill_payments"("transaction_id");

-- CreateIndex
CREATE UNIQUE INDEX "bill_payments_pushbill_session_id_key" ON "bill_payments"("pushbill_session_id");

-- CreateIndex
CREATE INDEX "bill_payments_payer_id_created_at_idx" ON "bill_payments"("payer_id", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "circle_goal_approvers_goal_id_user_id_key" ON "circle_goal_approvers"("goal_id", "user_id");

-- CreateIndex
CREATE UNIQUE INDEX "circle_goal_policy_acceptances_goal_id_user_id_policy_versi_key" ON "circle_goal_policy_acceptances"("goal_id", "user_id", "policy_version");

-- CreateIndex
CREATE UNIQUE INDEX "circle_withdrawals_transaction_id_key" ON "circle_withdrawals"("transaction_id");

-- CreateIndex
CREATE INDEX "circle_withdrawals_goal_id_created_at_idx" ON "circle_withdrawals"("goal_id", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "circle_withdrawal_approvals_withdrawal_id_approver_id_key" ON "circle_withdrawal_approvals"("withdrawal_id", "approver_id");

-- CreateIndex
CREATE INDEX "merchant_members_user_id_idx" ON "merchant_members"("user_id");

-- CreateIndex
CREATE UNIQUE INDEX "merchant_members_business_id_user_id_key" ON "merchant_members"("business_id", "user_id");

-- CreateIndex
CREATE INDEX "outlets_business_id_idx" ON "outlets"("business_id");

-- CreateIndex
CREATE UNIQUE INDEX "pos_devices_serial_key" ON "pos_devices"("serial");

-- CreateIndex
CREATE INDEX "pos_devices_business_id_idx" ON "pos_devices"("business_id");

-- CreateIndex
CREATE UNIQUE INDEX "payment_intents_reference_key" ON "payment_intents"("reference");

-- CreateIndex
CREATE UNIQUE INDEX "payment_intents_checkout_token_key" ON "payment_intents"("checkout_token");

-- CreateIndex
CREATE UNIQUE INDEX "payment_intents_transaction_id_key" ON "payment_intents"("transaction_id");

-- CreateIndex
CREATE INDEX "payment_intents_business_id_created_at_idx" ON "payment_intents"("business_id", "created_at");

-- CreateIndex
CREATE INDEX "payment_intents_status_expires_at_idx" ON "payment_intents"("status", "expires_at");

-- CreateIndex
CREATE UNIQUE INDEX "payment_intents_business_id_idempotency_key_key" ON "payment_intents"("business_id", "idempotency_key");

-- CreateIndex
CREATE UNIQUE INDEX "payment_attempts_transaction_id_key" ON "payment_attempts"("transaction_id");

-- CreateIndex
CREATE INDEX "payment_attempts_intent_id_created_at_idx" ON "payment_attempts"("intent_id", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "payment_links_token_key" ON "payment_links"("token");

-- CreateIndex
CREATE INDEX "payment_links_business_id_created_at_idx" ON "payment_links"("business_id", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "merchant_api_keys_prefix_key" ON "merchant_api_keys"("prefix");

-- CreateIndex
CREATE INDEX "merchant_api_keys_business_id_idx" ON "merchant_api_keys"("business_id");

-- CreateIndex
CREATE INDEX "webhook_endpoints_business_id_idx" ON "webhook_endpoints"("business_id");

-- CreateIndex
CREATE INDEX "webhook_deliveries_status_next_attempt_at_idx" ON "webhook_deliveries"("status", "next_attempt_at");

-- CreateIndex
CREATE UNIQUE INDEX "webhook_deliveries_endpoint_id_event_id_key" ON "webhook_deliveries"("endpoint_id", "event_id");

-- CreateIndex
CREATE UNIQUE INDEX "ussd_sessions_session_id_key" ON "ussd_sessions"("session_id");

-- CreateIndex
CREATE INDEX "ussd_sessions_phone_number_created_at_idx" ON "ussd_sessions"("phone_number", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "circle_goals_wallet_id_key" ON "circle_goals"("wallet_id");

-- AddForeignKey
ALTER TABLE "pushbill_sessions" ADD CONSTRAINT "pushbill_sessions_bill_inquiry_id_fkey" FOREIGN KEY ("bill_inquiry_id") REFERENCES "bill_inquiries"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_goals" ADD CONSTRAINT "circle_goals_wallet_id_fkey" FOREIGN KEY ("wallet_id") REFERENCES "wallets"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "billers" ADD CONSTRAINT "billers_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_inquiries" ADD CONSTRAINT "bill_inquiries_biller_id_fkey" FOREIGN KEY ("biller_id") REFERENCES "billers"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_inquiries" ADD CONSTRAINT "bill_inquiries_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "saved_bills" ADD CONSTRAINT "saved_bills_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "saved_bills" ADD CONSTRAINT "saved_bills_biller_id_fkey" FOREIGN KEY ("biller_id") REFERENCES "billers"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_payments" ADD CONSTRAINT "bill_payments_inquiry_id_fkey" FOREIGN KEY ("inquiry_id") REFERENCES "bill_inquiries"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_payments" ADD CONSTRAINT "bill_payments_biller_id_fkey" FOREIGN KEY ("biller_id") REFERENCES "billers"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_payments" ADD CONSTRAINT "bill_payments_payer_id_fkey" FOREIGN KEY ("payer_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_payments" ADD CONSTRAINT "bill_payments_transaction_id_fkey" FOREIGN KEY ("transaction_id") REFERENCES "transactions"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "bill_payments" ADD CONSTRAINT "bill_payments_pushbill_session_id_fkey" FOREIGN KEY ("pushbill_session_id") REFERENCES "pushbill_sessions"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_goal_approvers" ADD CONSTRAINT "circle_goal_approvers_goal_id_fkey" FOREIGN KEY ("goal_id") REFERENCES "circle_goals"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_goal_approvers" ADD CONSTRAINT "circle_goal_approvers_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_goal_policy_acceptances" ADD CONSTRAINT "circle_goal_policy_acceptances_goal_id_fkey" FOREIGN KEY ("goal_id") REFERENCES "circle_goals"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_goal_policy_acceptances" ADD CONSTRAINT "circle_goal_policy_acceptances_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_withdrawals" ADD CONSTRAINT "circle_withdrawals_goal_id_fkey" FOREIGN KEY ("goal_id") REFERENCES "circle_goals"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_withdrawals" ADD CONSTRAINT "circle_withdrawals_requester_id_fkey" FOREIGN KEY ("requester_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_withdrawals" ADD CONSTRAINT "circle_withdrawals_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_withdrawals" ADD CONSTRAINT "circle_withdrawals_transaction_id_fkey" FOREIGN KEY ("transaction_id") REFERENCES "transactions"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_withdrawal_approvals" ADD CONSTRAINT "circle_withdrawal_approvals_withdrawal_id_fkey" FOREIGN KEY ("withdrawal_id") REFERENCES "circle_withdrawals"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_withdrawal_approvals" ADD CONSTRAINT "circle_withdrawal_approvals_approver_id_fkey" FOREIGN KEY ("approver_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "merchant_members" ADD CONSTRAINT "merchant_members_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "merchant_members" ADD CONSTRAINT "merchant_members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "merchant_members" ADD CONSTRAINT "merchant_members_outlet_id_fkey" FOREIGN KEY ("outlet_id") REFERENCES "outlets"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "outlets" ADD CONSTRAINT "outlets_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "pos_devices" ADD CONSTRAINT "pos_devices_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "pos_devices" ADD CONSTRAINT "pos_devices_outlet_id_fkey" FOREIGN KEY ("outlet_id") REFERENCES "outlets"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_intents" ADD CONSTRAINT "payment_intents_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_intents" ADD CONSTRAINT "payment_intents_outlet_id_fkey" FOREIGN KEY ("outlet_id") REFERENCES "outlets"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_intents" ADD CONSTRAINT "payment_intents_pos_device_id_fkey" FOREIGN KEY ("pos_device_id") REFERENCES "pos_devices"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_intents" ADD CONSTRAINT "payment_intents_payment_link_id_fkey" FOREIGN KEY ("payment_link_id") REFERENCES "payment_links"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_intents" ADD CONSTRAINT "payment_intents_api_key_id_fkey" FOREIGN KEY ("api_key_id") REFERENCES "merchant_api_keys"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_intents" ADD CONSTRAINT "payment_intents_transaction_id_fkey" FOREIGN KEY ("transaction_id") REFERENCES "transactions"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_attempts" ADD CONSTRAINT "payment_attempts_intent_id_fkey" FOREIGN KEY ("intent_id") REFERENCES "payment_intents"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_attempts" ADD CONSTRAINT "payment_attempts_payer_user_id_fkey" FOREIGN KEY ("payer_user_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_attempts" ADD CONSTRAINT "payment_attempts_transaction_id_fkey" FOREIGN KEY ("transaction_id") REFERENCES "transactions"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "payment_links" ADD CONSTRAINT "payment_links_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "merchant_api_keys" ADD CONSTRAINT "merchant_api_keys_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "webhook_endpoints" ADD CONSTRAINT "webhook_endpoints_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "webhook_deliveries" ADD CONSTRAINT "webhook_deliveries_endpoint_id_fkey" FOREIGN KEY ("endpoint_id") REFERENCES "webhook_endpoints"("id") ON DELETE CASCADE ON UPDATE CASCADE;

