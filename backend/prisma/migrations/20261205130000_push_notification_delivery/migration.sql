CREATE TYPE "PushDevicePlatform" AS ENUM ('ANDROID', 'IOS');
CREATE TYPE "PushDeliveryStatus" AS ENUM ('PENDING', 'SENDING', 'RETRY', 'SENT', 'DEAD');

CREATE TABLE "push_devices" (
  "id" UUID NOT NULL,
  "user_id" UUID NOT NULL,
  "token_hash" TEXT NOT NULL,
  "encrypted_token" TEXT NOT NULL,
  "platform" "PushDevicePlatform" NOT NULL,
  "device_id" TEXT,
  "active" BOOLEAN NOT NULL DEFAULT true,
  "last_seen_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updated_at" TIMESTAMP(3) NOT NULL,
  CONSTRAINT "push_devices_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "push_notification_deliveries" (
  "id" UUID NOT NULL,
  "notification_id" UUID NOT NULL,
  "device_id" UUID NOT NULL,
  "status" "PushDeliveryStatus" NOT NULL DEFAULT 'PENDING',
  "attempts" INTEGER NOT NULL DEFAULT 0,
  "next_attempt_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "sent_at" TIMESTAMP(3),
  "last_error" TEXT,
  "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updated_at" TIMESTAMP(3) NOT NULL,
  CONSTRAINT "push_notification_deliveries_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "push_devices_token_hash_key" ON "push_devices"("token_hash");
CREATE INDEX "push_devices_user_id_active_idx" ON "push_devices"("user_id", "active");
CREATE UNIQUE INDEX "push_notification_deliveries_notification_id_device_id_key" ON "push_notification_deliveries"("notification_id", "device_id");
CREATE INDEX "push_notification_deliveries_status_next_attempt_at_idx" ON "push_notification_deliveries"("status", "next_attempt_at");

ALTER TABLE "push_devices" ADD CONSTRAINT "push_devices_user_id_fkey"
  FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "push_notification_deliveries" ADD CONSTRAINT "push_notification_deliveries_notification_id_fkey"
  FOREIGN KEY ("notification_id") REFERENCES "notifications"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "push_notification_deliveries" ADD CONSTRAINT "push_notification_deliveries_device_id_fkey"
  FOREIGN KEY ("device_id") REFERENCES "push_devices"("id") ON DELETE CASCADE ON UPDATE CASCADE;
