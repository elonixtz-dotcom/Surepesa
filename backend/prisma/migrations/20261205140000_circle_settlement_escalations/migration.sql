CREATE TABLE "circle_settlement_escalations" (
    "id" UUID NOT NULL,
    "agreement_id" UUID NOT NULL,
    "requested_by_id" UUID NOT NULL,
    "reason" TEXT NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "circle_settlement_escalations_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "circle_settlement_escalations_agreement_id_requested_by_id_key" ON "circle_settlement_escalations"("agreement_id", "requested_by_id");
CREATE INDEX "circle_settlement_escalations_created_at_idx" ON "circle_settlement_escalations"("created_at");
ALTER TABLE "circle_settlement_escalations" ADD CONSTRAINT "circle_settlement_escalations_agreement_id_fkey" FOREIGN KEY ("agreement_id") REFERENCES "circle_settlement_agreements"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
