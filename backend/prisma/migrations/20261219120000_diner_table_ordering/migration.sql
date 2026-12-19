-- CreateEnum
CREATE TYPE "DinerOrderStatus" AS ENUM ('PLACED', 'CONFIRMED', 'SERVED', 'PAID', 'CANCELLED');

-- AlterEnum
ALTER TYPE "PaymentIntentChannel" ADD VALUE 'DINER';

-- CreateTable
CREATE TABLE "diner_menu_items" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "description" TEXT,
    "category" TEXT NOT NULL,
    "price" BIGINT NOT NULL,
    "currency_code" CHAR(3) NOT NULL DEFAULT 'TZS',
    "image_url" TEXT,
    "is_available" BOOLEAN NOT NULL DEFAULT true,
    "sort_order" INTEGER NOT NULL DEFAULT 0,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "diner_menu_items_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "diner_tables" (
    "id" UUID NOT NULL,
    "business_id" UUID NOT NULL,
    "label" TEXT NOT NULL,
    "qr_token" TEXT NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "diner_tables_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "diner_orders" (
    "id" UUID NOT NULL,
    "reference" TEXT NOT NULL,
    "business_id" UUID NOT NULL,
    "table_id" UUID NOT NULL,
    "status" "DinerOrderStatus" NOT NULL DEFAULT 'PLACED',
    "guest_token" TEXT NOT NULL,
    "note" TEXT,
    "total" BIGINT NOT NULL,
    "currency_code" CHAR(3) NOT NULL DEFAULT 'TZS',
    "estimate_minutes" INTEGER,
    "confirmed_at" TIMESTAMP(3),
    "served_at" TIMESTAMP(3),
    "paid_at" TIMESTAMP(3),
    "cancelled_at" TIMESTAMP(3),
    "cancel_reason" TEXT,
    "bill_attempt" INTEGER NOT NULL DEFAULT 0,
    "payment_intent_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "diner_orders_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "diner_order_items" (
    "id" UUID NOT NULL,
    "order_id" UUID NOT NULL,
    "menu_item_id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "unit_price" BIGINT NOT NULL,
    "quantity" INTEGER NOT NULL,
    "line_total" BIGINT NOT NULL,

    CONSTRAINT "diner_order_items_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "diner_menu_items_business_id_category_sort_order_idx" ON "diner_menu_items"("business_id", "category", "sort_order");

-- CreateIndex
CREATE UNIQUE INDEX "diner_tables_qr_token_key" ON "diner_tables"("qr_token");

-- CreateIndex
CREATE UNIQUE INDEX "diner_tables_business_id_label_key" ON "diner_tables"("business_id", "label");

-- CreateIndex
CREATE UNIQUE INDEX "diner_orders_reference_key" ON "diner_orders"("reference");

-- CreateIndex
CREATE UNIQUE INDEX "diner_orders_guest_token_key" ON "diner_orders"("guest_token");

-- CreateIndex
CREATE UNIQUE INDEX "diner_orders_payment_intent_id_key" ON "diner_orders"("payment_intent_id");

-- CreateIndex
CREATE INDEX "diner_orders_business_id_status_created_at_idx" ON "diner_orders"("business_id", "status", "created_at");

-- CreateIndex
CREATE INDEX "diner_order_items_order_id_idx" ON "diner_order_items"("order_id");

-- AddForeignKey
ALTER TABLE "diner_menu_items" ADD CONSTRAINT "diner_menu_items_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "diner_tables" ADD CONSTRAINT "diner_tables_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "diner_orders" ADD CONSTRAINT "diner_orders_business_id_fkey" FOREIGN KEY ("business_id") REFERENCES "businesses"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "diner_orders" ADD CONSTRAINT "diner_orders_table_id_fkey" FOREIGN KEY ("table_id") REFERENCES "diner_tables"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "diner_orders" ADD CONSTRAINT "diner_orders_payment_intent_id_fkey" FOREIGN KEY ("payment_intent_id") REFERENCES "payment_intents"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "diner_order_items" ADD CONSTRAINT "diner_order_items_order_id_fkey" FOREIGN KEY ("order_id") REFERENCES "diner_orders"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "diner_order_items" ADD CONSTRAINT "diner_order_items_menu_item_id_fkey" FOREIGN KEY ("menu_item_id") REFERENCES "diner_menu_items"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

