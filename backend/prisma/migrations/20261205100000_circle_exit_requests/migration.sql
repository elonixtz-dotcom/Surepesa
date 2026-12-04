CREATE TYPE "CircleExitStatus" AS ENUM ('PENDING_SETTLEMENT', 'COMPLETED', 'CANCELLED');
CREATE TABLE "circle_exit_requests" (
  "id" UUID NOT NULL,
  "circle_id" UUID NOT NULL,
  "user_id" UUID NOT NULL,
  "status" "CircleExitStatus" NOT NULL DEFAULT 'PENDING_SETTLEMENT',
  "reason" TEXT NOT NULL,
  "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "resolved_at" TIMESTAMP(3),
  CONSTRAINT "circle_exit_requests_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "circle_exit_requests_circle_id_fkey" FOREIGN KEY ("circle_id") REFERENCES "circles"("id") ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE INDEX "circle_exit_requests_circle_id_user_id_status_idx" ON "circle_exit_requests"("circle_id", "user_id", "status");
CREATE UNIQUE INDEX "circle_exit_requests_one_pending" ON "circle_exit_requests"("circle_id", "user_id") WHERE "status" = 'PENDING_SETTLEMENT';
