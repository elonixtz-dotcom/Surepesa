CREATE TYPE "CircleDisputeStatus" AS ENUM ('OPEN', 'WITHDRAWN', 'RESOLVED');
CREATE TABLE "circle_goal_disputes" (
  "id" UUID NOT NULL,
  "goal_id" UUID NOT NULL,
  "raised_by_id" UUID NOT NULL,
  "reason" TEXT NOT NULL,
  "status" "CircleDisputeStatus" NOT NULL DEFAULT 'OPEN',
  "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "resolved_at" TIMESTAMP(3),
  CONSTRAINT "circle_goal_disputes_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "circle_goal_disputes_goal_id_fkey" FOREIGN KEY ("goal_id") REFERENCES "circle_goals"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE INDEX "circle_goal_disputes_goal_id_status_idx" ON "circle_goal_disputes"("goal_id", "status");
CREATE UNIQUE INDEX "circle_goal_disputes_one_open_per_member" ON "circle_goal_disputes"("goal_id", "raised_by_id") WHERE "status" = 'OPEN';
