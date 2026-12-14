-- Durable receipts for committed simulated financial actions only.
-- No credentials, checkout tokens, raw request bodies or real money.
BEGIN;
DO $$ BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
END $$;
CREATE TABLE ops.recovery_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_sub text NOT NULL CHECK(length(owner_sub) BETWEEN 1 AND 256),
  workspace_id uuid NOT NULL REFERENCES ops.workspaces(id),
  request_key text NOT NULL CHECK(request_key ~ '^[A-Za-z0-9_-]{16,128}$'),
  fingerprint text NOT NULL CHECK(fingerprint ~ '^[0-9a-f]{64}$'),
  action_name text NOT NULL CHECK(action_name IN ('AGENCY_CREATE','AGENCY_SIMULATE','AGENCY_HANDOVER','CASH_COUNT','COLLECTION_CREATE','COLLECTION_SIMULATE','COLLECTION_OUTCOME')),
  record_id uuid NOT NULL,
  record_state text NOT NULL CHECK(record_state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER','SIMULATED_COMPLETED','SIMULATED_FAILED','CREATED','EXPIRED','SIMULATED_CONFIRMED','SIMULATED_SETTLED','SIMULATED_REFUNDED','COUNT_RECORDED')),
  amount_minor bigint CHECK(amount_minor>=0),
  committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  acknowledged_at timestamptz,
  UNIQUE(owner_sub,request_key)
);
CREATE UNIQUE INDEX recovery_one_unreviewed_per_owner ON ops.recovery_receipts(owner_sub) WHERE acknowledged_at IS NULL;

-- The calling transaction holds this same owner lock until BOTH the mutation
-- and its receipt commit. An old key can never create another financial action.
CREATE FUNCTION ops.lookup_recovery(p_owner text,p_workspace uuid,p_key text,p_fingerprint text,p_action text)
RETURNS SETOF ops.recovery_receipts LANGUAGE plpgsql AS $$
DECLARE r ops.recovery_receipts;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_owner,0));
  IF NOT EXISTS(SELECT 1 FROM ops.workspaces WHERE id=p_workspace AND owner_sub=p_owner) THEN
    RAISE EXCEPTION 'Workspace unavailable' USING ERRCODE='P0002';
  END IF;
  SELECT * INTO r FROM ops.recovery_receipts WHERE owner_sub=p_owner AND request_key=p_key;
  IF FOUND THEN
    IF r.workspace_id IS DISTINCT FROM p_workspace OR r.fingerprint IS DISTINCT FROM p_fingerprint OR r.action_name IS DISTINCT FROM p_action THEN
      RAISE EXCEPTION 'Recovery key conflict' USING ERRCODE='P0003';
    END IF;
    RETURN NEXT r; RETURN;
  END IF;
  IF EXISTS(SELECT 1 FROM ops.recovery_receipts WHERE owner_sub=p_owner AND acknowledged_at IS NULL) THEN
    RAISE EXCEPTION 'Review committed sample action first' USING ERRCODE='P0005';
  END IF;
  RETURN;
END $$;
CREATE FUNCTION ops.record_recovery(p_owner text,p_workspace uuid,p_key text,p_fingerprint text,p_action text,p_record uuid,p_state text,p_amount bigint)
RETURNS ops.recovery_receipts LANGUAGE plpgsql AS $$
DECLARE r ops.recovery_receipts;
BEGIN
  SELECT * INTO r FROM ops.lookup_recovery(p_owner,p_workspace,p_key,p_fingerprint,p_action);
  IF FOUND THEN RETURN r; END IF;
  INSERT INTO ops.recovery_receipts(owner_sub,workspace_id,request_key,fingerprint,action_name,record_id,record_state,amount_minor)
    VALUES(p_owner,p_workspace,p_key,p_fingerprint,p_action,p_record,p_state,p_amount) RETURNING * INTO r;
  RETURN r;
END $$;
CREATE FUNCTION ops.acknowledge_recovery(p_owner text,p_id uuid)
RETURNS ops.recovery_receipts LANGUAGE plpgsql AS $$
DECLARE r ops.recovery_receipts;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_owner,0));
  UPDATE ops.recovery_receipts SET acknowledged_at=COALESCE(acknowledged_at,clock_timestamp())
    WHERE id=p_id AND owner_sub=p_owner RETURNING * INTO r;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receipt unavailable' USING ERRCODE='P0002'; END IF;
  RETURN r;
END $$;
REVOKE ALL ON ops.recovery_receipts FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ops FROM PUBLIC;
COMMIT;
