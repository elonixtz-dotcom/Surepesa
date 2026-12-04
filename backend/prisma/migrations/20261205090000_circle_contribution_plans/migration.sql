CREATE TYPE "CircleContributionModel" AS ENUM ('EQUAL', 'CUSTOM', 'GROUP_LUMP_SUM');
ALTER TABLE "circle_goals"
  ADD COLUMN "contribution_model" "CircleContributionModel" NOT NULL DEFAULT 'EQUAL',
  ADD COLUMN "plan_periods" INTEGER,
  ADD CONSTRAINT "circle_goal_plan_periods_valid" CHECK ("plan_periods" IS NULL OR "plan_periods" BETWEEN 1 AND 24);
CREATE TABLE "circle_goal_commitments" (
  "goal_id" UUID NOT NULL,
  "user_id" UUID NOT NULL,
  "amount" BIGINT NOT NULL CHECK ("amount" >= 0),
  CONSTRAINT "circle_goal_commitments_pkey" PRIMARY KEY ("goal_id", "user_id"),
  CONSTRAINT "circle_goal_commitments_goal_id_fkey" FOREIGN KEY ("goal_id") REFERENCES "circle_goals"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
