-- CreateEnum
CREATE TYPE "CircleRotationStatus" AS ENUM ('PENDING_ACCEPTANCE', 'ACTIVE', 'COMPLETED', 'CANCELLED');

-- CreateEnum
CREATE TYPE "CircleRoundStatus" AS ENUM ('UPCOMING', 'COLLECTING', 'PAID_OUT');

-- AlterEnum
ALTER TYPE "WalletKind" ADD VALUE 'CIRCLE_ROTATION';

-- CreateTable
CREATE TABLE "circle_rotations" (
    "id" UUID NOT NULL,
    "circle_id" UUID NOT NULL,
    "pay_number" TEXT NOT NULL,
    "created_by_id" UUID NOT NULL,
    "contribution_amount" BIGINT NOT NULL,
    "currency_code" TEXT NOT NULL DEFAULT 'TZS',
    "frequency" "ContributionFrequency" NOT NULL,
    "start_date" DATE NOT NULL,
    "status" "CircleRotationStatus" NOT NULL DEFAULT 'PENDING_ACCEPTANCE',
    "current_round" INTEGER NOT NULL DEFAULT 0,
    "wallet_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "started_at" TIMESTAMP(3),
    "completed_at" TIMESTAMP(3),

    CONSTRAINT "circle_rotations_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_rotation_slots" (
    "id" UUID NOT NULL,
    "rotation_id" UUID NOT NULL,
    "position" INTEGER NOT NULL,
    "user_id" UUID NOT NULL,
    "accepted_at" TIMESTAMP(3),

    CONSTRAINT "circle_rotation_slots_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_rotation_rounds" (
    "id" UUID NOT NULL,
    "rotation_id" UUID NOT NULL,
    "number" INTEGER NOT NULL,
    "recipient_user_id" UUID NOT NULL,
    "due_date" DATE NOT NULL,
    "status" "CircleRoundStatus" NOT NULL DEFAULT 'UPCOMING',
    "payout_transaction_id" UUID,
    "paid_out_at" TIMESTAMP(3),

    CONSTRAINT "circle_rotation_rounds_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "circle_rotation_payments" (
    "id" UUID NOT NULL,
    "round_id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "amount" BIGINT NOT NULL,
    "transaction_id" UUID NOT NULL,
    "paid_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "circle_rotation_payments_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotations_pay_number_key" ON "circle_rotations"("pay_number");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotations_wallet_id_key" ON "circle_rotations"("wallet_id");

-- CreateIndex
CREATE INDEX "circle_rotations_circle_id_status_idx" ON "circle_rotations"("circle_id", "status");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotation_slots_rotation_id_position_key" ON "circle_rotation_slots"("rotation_id", "position");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotation_slots_rotation_id_user_id_key" ON "circle_rotation_slots"("rotation_id", "user_id");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotation_rounds_payout_transaction_id_key" ON "circle_rotation_rounds"("payout_transaction_id");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotation_rounds_rotation_id_number_key" ON "circle_rotation_rounds"("rotation_id", "number");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotation_payments_transaction_id_key" ON "circle_rotation_payments"("transaction_id");

-- CreateIndex
CREATE UNIQUE INDEX "circle_rotation_payments_round_id_user_id_key" ON "circle_rotation_payments"("round_id", "user_id");

-- AddForeignKey
ALTER TABLE "circle_rotations" ADD CONSTRAINT "circle_rotations_circle_id_fkey" FOREIGN KEY ("circle_id") REFERENCES "circles"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotations" ADD CONSTRAINT "circle_rotations_created_by_id_fkey" FOREIGN KEY ("created_by_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotations" ADD CONSTRAINT "circle_rotations_wallet_id_fkey" FOREIGN KEY ("wallet_id") REFERENCES "wallets"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_slots" ADD CONSTRAINT "circle_rotation_slots_rotation_id_fkey" FOREIGN KEY ("rotation_id") REFERENCES "circle_rotations"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_slots" ADD CONSTRAINT "circle_rotation_slots_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_rounds" ADD CONSTRAINT "circle_rotation_rounds_rotation_id_fkey" FOREIGN KEY ("rotation_id") REFERENCES "circle_rotations"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_rounds" ADD CONSTRAINT "circle_rotation_rounds_recipient_user_id_fkey" FOREIGN KEY ("recipient_user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_rounds" ADD CONSTRAINT "circle_rotation_rounds_payout_transaction_id_fkey" FOREIGN KEY ("payout_transaction_id") REFERENCES "transactions"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_payments" ADD CONSTRAINT "circle_rotation_payments_round_id_fkey" FOREIGN KEY ("round_id") REFERENCES "circle_rotation_rounds"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_payments" ADD CONSTRAINT "circle_rotation_payments_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "circle_rotation_payments" ADD CONSTRAINT "circle_rotation_payments_transaction_id_fkey" FOREIGN KEY ("transaction_id") REFERENCES "transactions"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

