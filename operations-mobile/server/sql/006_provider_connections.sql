-- Durable simulated provider connection attempts, NOT real carrier credentials.
BEGIN;
DO $$ BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
END $$;
CREATE TABLE ops.provider_connection_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL REFERENCES ops.workspaces(id),
  provider text NOT NULL CHECK(provider IN ('M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom')),
  sample_ref text NOT NULL CHECK(sample_ref ~ '^SAMPLE-[A-Za-z0-9-]{1,30}$'),
  request_key text NOT NULL CHECK(request_key ~ '^[A-Za-z0-9_-]{16,128}$'),
  state text NOT NULL CHECK(state IN ('SAMPLE_PENDING','SAMPLE_DENIED','SAMPLE_UNAVAILABLE','SAMPLE_VERIFIED')),
  account_id uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(workspace_id,request_key),
  FOREIGN KEY(workspace_id,account_id) REFERENCES ops.accounts(workspace_id,id),
  CHECK((state='SAMPLE_VERIFIED')=(account_id IS NOT NULL))
);
CREATE INDEX provider_attempts_by_workspace ON ops.provider_connection_attempts(workspace_id,created_at DESC);
CREATE INDEX provider_attempts_by_account ON ops.provider_connection_attempts(workspace_id,account_id,created_at DESC)
  WHERE state='SAMPLE_VERIFIED';

-- The API supplies an explicit SIMULATED decision. Ownership comes from the
-- verified identity, never a client owner field. Each attempt key is immutable.
-- Existing financial account/float tables are retained; importing identity
-- cannot create cash, float, revenue or transaction events.
CREATE FUNCTION ops.record_sample_provider_attempt(
  p_owner text,p_workspace uuid,p_provider text,p_ref text,p_state text,p_key text
) RETURNS ops.provider_connection_attempts LANGUAGE plpgsql AS $$
DECLARE w ops.workspaces; DECLARE r ops.provider_connection_attempts; DECLARE a ops.accounts;
BEGIN
  SELECT * INTO w FROM ops.workspaces WHERE id=p_workspace AND owner_sub=p_owner FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workspace unavailable' USING ERRCODE='P0002'; END IF;
  IF p_provider IS NULL OR p_provider NOT IN ('M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom') OR
     (w.kind='WAKALA' AND p_provider='Selcom') OR p_ref IS NULL OR p_ref !~ '^SAMPLE-[A-Za-z0-9-]{1,30}$' OR
     p_state IS NULL OR p_state NOT IN ('SAMPLE_PENDING','SAMPLE_DENIED','SAMPLE_UNAVAILABLE','SAMPLE_VERIFIED') OR
     p_key IS NULL OR p_key !~ '^[A-Za-z0-9_-]{16,128}$' THEN
    RAISE EXCEPTION 'Invalid sample connection' USING ERRCODE='23514';
  END IF;
  SELECT * INTO r FROM ops.provider_connection_attempts WHERE workspace_id=p_workspace AND request_key=p_key;
  IF FOUND THEN
    IF r.provider IS DISTINCT FROM p_provider OR r.sample_ref IS DISTINCT FROM p_ref OR r.state IS DISTINCT FROM p_state THEN
      RAISE EXCEPTION 'Connection attempt key conflict' USING ERRCODE='P0003';
    END IF;
    RETURN r;
  END IF;
  IF p_state='SAMPLE_VERIFIED' THEN
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(p_workspace,p_provider,p_ref)
      ON CONFLICT(workspace_id,provider,sample_ref) DO NOTHING;
    SELECT * INTO STRICT a FROM ops.accounts WHERE workspace_id=p_workspace AND provider=p_provider AND sample_ref=p_ref FOR UPDATE;
    IF a.state<>'SAMPLE_ACTIVE' THEN RAISE EXCEPTION 'Account not active' USING ERRCODE='P0003'; END IF;
  END IF;
  INSERT INTO ops.provider_connection_attempts(workspace_id,provider,sample_ref,request_key,state,account_id)
    VALUES(p_workspace,p_provider,p_ref,p_key,p_state,a.id) RETURNING * INTO r;
  RETURN r;
END $$;
REVOKE ALL ON ops.provider_connection_attempts FROM PUBLIC;
REVOKE ALL ON FUNCTION ops.record_sample_provider_attempt(text,uuid,text,text,text,text) FROM PUBLIC;
COMMIT;
