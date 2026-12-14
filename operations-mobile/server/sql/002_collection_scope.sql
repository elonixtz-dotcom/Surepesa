-- Additive scope alignment. No production database or provider operations.
BEGIN;
DO $$ BEGIN
  IF current_database() <> 'operations_mobile_sandbox' THEN
    RAISE EXCEPTION 'Wrong database for operations sandbox';
  END IF;
END $$;
-- Retain historical sandbox rows; new operations accept COLLECTION or QR only.
ALTER TABLE ops.payment_requests DROP CONSTRAINT payment_requests_kind_check;
ALTER TABLE ops.payment_requests ADD CONSTRAINT payment_requests_kind_check
  CHECK (kind IN ('LINK','PUSHBILL','COLLECTION','QR'));
CREATE OR REPLACE FUNCTION ops.create_request(p_owner text,p_workspace uuid,p_account uuid,p_kind text,p_amount bigint,p_description text,p_key text)
RETURNS ops.payment_requests LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests;
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN ('COLLECTION','QR') THEN RAISE EXCEPTION 'Unsupported collection kind' USING ERRCODE='23514'; END IF;
  PERFORM 1 FROM ops.workspaces w JOIN ops.accounts a ON a.workspace_id=w.id
    WHERE w.id=p_workspace AND w.owner_sub=p_owner AND w.kind='BUSINESS'
    AND a.id=p_account AND a.state='SAMPLE_ACTIVE' FOR UPDATE OF a;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unavailable scoped account' USING ERRCODE='P0002'; END IF;
  INSERT INTO ops.payment_requests(workspace_id,account_id,kind,amount_minor,description,idempotency_key)
    VALUES(p_workspace,p_account,p_kind,p_amount,p_description,p_key)
    ON CONFLICT(workspace_id,idempotency_key) DO NOTHING RETURNING * INTO r;
  IF FOUND THEN
    INSERT INTO ops.request_events(workspace_id,request_id,event_type) VALUES(r.workspace_id,r.id,'CREATED');
  ELSE
    SELECT * INTO STRICT r FROM ops.payment_requests WHERE workspace_id=p_workspace AND idempotency_key=p_key;
    IF r.account_id<>p_account OR r.kind<>p_kind OR r.amount_minor<>p_amount OR r.description<>p_description THEN
      RAISE EXCEPTION 'Idempotency key conflict' USING ERRCODE='P0003';
    END IF;
  END IF;
  RETURN r;
END $$;

-- Public checkout can select a method only. The API must first validate its signed link.
CREATE OR REPLACE FUNCTION ops.choose_method(p_request uuid,p_method text)
RETURNS ops.payment_requests LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests;
BEGIN
  SELECT * INTO r FROM ops.payment_requests WHERE id=p_request AND kind IN ('COLLECTION','QR') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Request unavailable' USING ERRCODE='P0002'; END IF;
  IF r.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Request expired' USING ERRCODE='P0003'; END IF;
  IF r.state='AWAITING_PROVIDER' AND r.payer_method=p_method THEN RETURN r; END IF;
  IF r.state<>'CREATED' THEN RAISE EXCEPTION 'Request already started' USING ERRCODE='P0003'; END IF;
  PERFORM 1 FROM ops.accounts WHERE workspace_id=r.workspace_id AND id=r.account_id AND state='SAMPLE_ACTIVE' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receiving account unavailable' USING ERRCODE='P0002'; END IF;
  UPDATE ops.payment_requests SET payer_method=p_method,state='AWAITING_PROVIDER' WHERE id=r.id RETURNING * INTO r;
  INSERT INTO ops.request_events(workspace_id,request_id,event_type) VALUES(r.workspace_id,r.id,'AWAITING_PROVIDER');
  RETURN r;
END $$;

-- Only an authenticated sandbox owner may simulate an outcome; never a real provider event.
CREATE OR REPLACE FUNCTION ops.simulate_result(p_owner text,p_workspace uuid,p_request uuid,p_success boolean)
RETURNS ops.payment_requests LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests;
DECLARE target text := CASE WHEN p_success THEN 'SIMULATED_CONFIRMED' ELSE 'SIMULATED_FAILED' END;
BEGIN
  SELECT pr.* INTO r FROM ops.payment_requests pr JOIN ops.workspaces w ON w.id=pr.workspace_id
    WHERE pr.id=p_request AND w.id=p_workspace AND w.owner_sub=p_owner AND w.kind='BUSINESS' AND pr.kind IN ('COLLECTION','QR') FOR UPDATE OF pr;
  IF NOT FOUND THEN RAISE EXCEPTION 'Request unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state=target THEN RETURN r; END IF;
  IF r.expires_at<=clock_timestamp() OR r.state<>'AWAITING_PROVIDER' THEN
    RAISE EXCEPTION 'Request cannot be resolved' USING ERRCODE='P0003';
  END IF;
  UPDATE ops.payment_requests SET state=target WHERE id=r.id RETURNING * INTO r;
  INSERT INTO ops.request_events(workspace_id,request_id,event_type) VALUES(r.workspace_id,r.id,target);
  RETURN r;
END $$;

-- Immutable sample financial outcome. No money moves. Only unsettled confirmed
-- collections can be refunded; settled refunds need a separate future design.
CREATE TABLE ops.collection_outcomes (
  workspace_id uuid NOT NULL,
  request_id uuid PRIMARY KEY,
  outcome text NOT NULL CHECK(outcome IN ('SIMULATED_SETTLED','SIMULATED_REFUNDED')),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(workspace_id,request_id) REFERENCES ops.payment_requests(workspace_id,id)
);
CREATE FUNCTION ops.record_collection_outcome(p_owner text,p_workspace uuid,p_request uuid,p_outcome text)
RETURNS ops.collection_outcomes LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests; DECLARE o ops.collection_outcomes;
BEGIN
  IF p_outcome IS NULL OR p_outcome NOT IN ('SIMULATED_SETTLED','SIMULATED_REFUNDED') THEN
    RAISE EXCEPTION 'Unsupported outcome' USING ERRCODE='23514';
  END IF;
  SELECT pr.* INTO r FROM ops.payment_requests pr JOIN ops.workspaces w ON w.id=pr.workspace_id
    WHERE pr.id=p_request AND w.id=p_workspace AND w.owner_sub=p_owner
      AND w.kind='BUSINESS' AND pr.kind IN ('COLLECTION','QR') FOR UPDATE OF pr;
  IF NOT FOUND THEN RAISE EXCEPTION 'Request unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state<>'SIMULATED_CONFIRMED' THEN RAISE EXCEPTION 'Collection is not confirmed' USING ERRCODE='P0003'; END IF;
  SELECT * INTO o FROM ops.collection_outcomes WHERE request_id=r.id;
  IF FOUND THEN
    IF o.outcome<>p_outcome THEN RAISE EXCEPTION 'Financial outcome already recorded' USING ERRCODE='P0003'; END IF;
    RETURN o;
  END IF;
  INSERT INTO ops.collection_outcomes(workspace_id,request_id,outcome) VALUES(r.workspace_id,r.id,p_outcome) RETURNING * INTO o;
  RETURN o;
END $$;
REVOKE ALL ON ops.collection_outcomes FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ops FROM PUBLIC;
COMMIT;
