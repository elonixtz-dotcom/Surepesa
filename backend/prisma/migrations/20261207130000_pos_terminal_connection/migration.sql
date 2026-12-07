-- Additive enrollment/session storage. Secret hashes are deliberately not on pos_devices.
CREATE TABLE "pos_terminal_credentials" (
  "device_id" UUID NOT NULL,
  "device_token_hash" TEXT,
  "pin_hash" TEXT,
  "pin_attempts" INTEGER NOT NULL DEFAULT 0,
  "pin_locked_until" TIMESTAMP(3),
  "session_token_hash" TEXT,
  "session_expires_at" TIMESTAMP(3),
  "cashier_user_id" UUID,
  "paired_at" TIMESTAMP(3),
  "pairing_code_hash" TEXT,
  "pairing_expires_at" TIMESTAMP(3),
  "pairing_cashier_id" UUID,
  "updated_at" TIMESTAMP(3) NOT NULL,
  CONSTRAINT "pos_terminal_credentials_pkey" PRIMARY KEY ("device_id"),
  CONSTRAINT "pos_terminal_credentials_device_id_fkey" FOREIGN KEY ("device_id") REFERENCES "pos_devices"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "pos_terminal_credentials_cashier_user_id_fkey" FOREIGN KEY ("cashier_user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT "pos_terminal_credentials_pairing_cashier_id_fkey" FOREIGN KEY ("pairing_cashier_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE
);
CREATE UNIQUE INDEX "pos_terminal_credentials_device_token_hash_key" ON "pos_terminal_credentials"("device_token_hash");
CREATE UNIQUE INDEX "pos_terminal_credentials_session_token_hash_key" ON "pos_terminal_credentials"("session_token_hash");
CREATE UNIQUE INDEX "pos_terminal_credentials_pairing_code_hash_key" ON "pos_terminal_credentials"("pairing_code_hash");
ALTER TABLE "bill_inquiries" ADD COLUMN "pos_device_id" UUID;
ALTER TABLE "bill_inquiries" ADD CONSTRAINT "bill_inquiries_pos_device_id_fkey" FOREIGN KEY ("pos_device_id") REFERENCES "pos_devices"("id") ON DELETE SET NULL ON UPDATE CASCADE;
