-- Standalone operations sandbox, never apply to Personal, Merchant or production databases.
DO $$ BEGIN
  IF current_database() <> 'operations_mobile_sandbox' THEN
    RAISE EXCEPTION 'Wrong database for operations sandbox';
  END IF;
END $$;
CREATE SCHEMA ops;
CREATE TABLE ops.workspaces (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_sub text NOT NULL CHECK (length(owner_sub) BETWEEN 1 AND 256),
  kind text NOT NULL CHECK (kind IN ('BUSINESS','WAKALA')),
  display_name text NOT NULL CHECK (length(btrim(display_name)) BETWEEN 2 AND 80),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(owner_sub, kind)
);
CREATE TABLE ops.accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL REFERENCES ops.workspaces(id),
  provider text NOT NULL CHECK (provider IN ('M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','CRDB','NBC','NMB','Selcom')),
  sample_ref text NOT NULL CHECK (sample_ref ~ '^SAMPLE-[A-Za-z0-9-]{1,30}$'),
  state text NOT NULL DEFAULT 'SAMPLE_ACTIVE' CHECK (state IN ('SAMPLE_ACTIVE','DISCONNECTED')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (workspace_id, id),
  UNIQUE (workspace_id, provider, sample_ref)
);
CREATE TABLE ops.payment_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL REFERENCES ops.workspaces(id),
  account_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('LINK','PUSHBILL')),
  amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 10000 AND 1000000000),
  currency text NOT NULL DEFAULT 'TZS' CHECK (currency = 'TZS'),
  description text NOT NULL CHECK (length(btrim(description)) BETWEEN 1 AND 120),
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 16 AND 128),
  payer_method text CHECK (payer_method IN ('M-Pesa','Mixx by Yas','Airtel Money','HaloPesa','Bank payment','Card payment')),
  state text NOT NULL DEFAULT 'CREATED' CHECK (state IN ('CREATED','AWAITING_PROVIDER','SIMULATED_CONFIRMED','SIMULATED_FAILED')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT (now()+interval '24 hours'),
  CHECK (expires_at > created_at),
  CHECK ((state='CREATED' AND payer_method IS NULL) OR (state<>'CREATED' AND payer_method IS NOT NULL)),
  UNIQUE(workspace_id, id),
  UNIQUE(workspace_id, idempotency_key),
  FOREIGN KEY(workspace_id,account_id) REFERENCES ops.accounts(workspace_id,id)
);
CREATE TABLE ops.request_events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  workspace_id uuid NOT NULL,
  request_id uuid NOT NULL,
  event_type text NOT NULL CHECK (event_type IN ('CREATED','AWAITING_PROVIDER','SIMULATED_CONFIRMED','SIMULATED_FAILED')),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(workspace_id,request_id) REFERENCES ops.payment_requests(workspace_id,id),
  UNIQUE(request_id,event_type)
);
CREATE INDEX requests_by_workspace ON ops.payment_requests(workspace_id,created_at DESC);

-- Owner subject must originate from a verified sandbox identity, not from a request body.
CREATE FUNCTION ops.create_request(p_owner text,p_workspace uuid,p_account uuid,p_kind text,p_amount bigint,p_description text,p_key text)
RETURNS ops.payment_requests LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests;
BEGIN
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
CREATE FUNCTION ops.choose_method(p_request uuid,p_method text)
RETURNS ops.payment_requests LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests;
BEGIN
  SELECT * INTO r FROM ops.payment_requests WHERE id=p_request FOR UPDATE;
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
CREATE FUNCTION ops.simulate_result(p_owner text,p_workspace uuid,p_request uuid,p_success boolean)
RETURNS ops.payment_requests LANGUAGE plpgsql AS $$
DECLARE r ops.payment_requests;
DECLARE target text := CASE WHEN p_success THEN 'SIMULATED_CONFIRMED' ELSE 'SIMULATED_FAILED' END;
BEGIN
  SELECT pr.* INTO r FROM ops.payment_requests pr JOIN ops.workspaces w ON w.id=pr.workspace_id
    WHERE pr.id=p_request AND w.id=p_workspace AND w.owner_sub=p_owner FOR UPDATE OF pr;
  IF NOT FOUND THEN RAISE EXCEPTION 'Request unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state=target THEN RETURN r; END IF;
  IF r.expires_at<=clock_timestamp() OR r.state<>'AWAITING_PROVIDER' THEN
    RAISE EXCEPTION 'Request cannot be resolved' USING ERRCODE='P0003';
  END IF;
  UPDATE ops.payment_requests SET state=target WHERE id=r.id RETURNING * INTO r;
  INSERT INTO ops.request_events(workspace_id,request_id,event_type) VALUES(r.workspace_id,r.id,target);
  RETURN r;
END $$;
REVOKE ALL ON SCHEMA ops FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ops FROM PUBLIC;
