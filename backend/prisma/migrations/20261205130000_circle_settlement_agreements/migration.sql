CREATE TYPE "CircleSettlementStatus" AS ENUM ('PROPOSED', 'AGREED', 'CANCELLED', 'COMPLETED');

CREATE TABLE "circle_settlement_agreements" (
  "id" UUID NOT NULL PRIMARY KEY,
  "goal_id" UUID NOT NULL,
  "proposed_by_id" UUID NOT NULL,
  "status" "CircleSettlementStatus" NOT NULL DEFAULT 'PROPOSED',
  "balance" BIGINT NOT NULL CHECK ("balance" > 0),
  "currency_code" TEXT NOT NULL,
  "policy_version" INTEGER NOT NULL CHECK ("policy_version" > 0),
  "release_policy" "CircleReleasePolicy" NOT NULL,
  "reason" TEXT NOT NULL,
  "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "agreed_at" TIMESTAMP(3),
  "completed_at" TIMESTAMP(3),
  "cancelled_at" TIMESTAMP(3),
  CONSTRAINT "circle_settlement_agreements_goal_id_fkey" FOREIGN KEY ("goal_id") REFERENCES "circle_goals"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX "circle_settlement_agreements_goal_id_status_idx" ON "circle_settlement_agreements"("goal_id", "status");
CREATE UNIQUE INDEX "circle_settlement_agreements_one_active" ON "circle_settlement_agreements"("goal_id") WHERE "status" IN ('PROPOSED', 'AGREED');

CREATE TABLE "circle_settlement_allocations" (
  "agreement_id" UUID NOT NULL,
  "user_id" UUID NOT NULL,
  "amount" BIGINT NOT NULL CHECK ("amount" >= 0),
  "accepted_at" TIMESTAMP(3),
  "withdrawal_id" UUID UNIQUE,
  PRIMARY KEY ("agreement_id", "user_id"),
  CONSTRAINT "circle_settlement_allocations_agreement_id_fkey" FOREIGN KEY ("agreement_id") REFERENCES "circle_settlement_agreements"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT "circle_settlement_allocations_withdrawal_id_fkey" FOREIGN KEY ("withdrawal_id") REFERENCES "circle_withdrawals"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT "circle_settlement_allocations_positive_release" CHECK ("withdrawal_id" IS NULL OR "amount" > 0)
);
