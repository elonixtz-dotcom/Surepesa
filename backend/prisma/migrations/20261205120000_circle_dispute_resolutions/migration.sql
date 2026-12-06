CREATE TABLE "circle_dispute_resolutions" (
  "id" UUID NOT NULL PRIMARY KEY,
  "dispute_id" UUID NOT NULL REFERENCES "circle_goal_disputes"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  "proposed_by" UUID NOT NULL,
  "terms" TEXT NOT NULL,
  "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "cancelled_at" TIMESTAMP(3),
  "accepted_at" TIMESTAMP(3)
);
CREATE INDEX "circle_dispute_resolutions_dispute_id_idx" ON "circle_dispute_resolutions"("dispute_id");
CREATE UNIQUE INDEX "circle_dispute_resolutions_one_pending" ON "circle_dispute_resolutions"("dispute_id") WHERE "cancelled_at" IS NULL AND "accepted_at" IS NULL;
CREATE TABLE "circle_dispute_consents" (
  "resolution_id" UUID NOT NULL REFERENCES "circle_dispute_resolutions"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  "user_id" UUID NOT NULL,
  "accepted_at" TIMESTAMP(3),
  PRIMARY KEY ("resolution_id", "user_id")
);
