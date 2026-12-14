-- Wakala simulation only. Amounts are integer TZS minor units.
BEGIN;
DO $$ BEGIN
  IF current_database() <> 'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
END $$;
CREATE TABLE ops.agency_positions (
  workspace_id uuid PRIMARY KEY REFERENCES ops.workspaces(id),
  cash_minor bigint NOT NULL DEFAULT 120000000 CHECK(cash_minor>=0),
  reserve_minor bigint NOT NULL DEFAULT 100000000 CHECK(reserve_minor>=0)
);
CREATE TABLE ops.agency_float (
  workspace_id uuid NOT NULL,
  account_id uuid NOT NULL,
  float_minor bigint NOT NULL DEFAULT 0 CHECK(float_minor>=0),
  PRIMARY KEY(workspace_id,account_id),
  FOREIGN KEY(workspace_id,account_id) REFERENCES ops.accounts(workspace_id,id)
);
CREATE TABLE ops.agency_operations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL,
  account_id uuid NOT NULL,
  service text NOT NULL CHECK(service IN ('CASH_IN','CASH_OUT','SEND','ELECTRICITY','SCHOOL','BILL','AIRTIME','REFILL')),
  amount_minor bigint NOT NULL CHECK(amount_minor BETWEEN 10000 AND 1000000000),
  sample_reference text NOT NULL CHECK(sample_reference ~ '^SAMPLE-[A-Za-z0-9-]{1,40}$'),
  idempotency_key text NOT NULL CHECK(length(idempotency_key) BETWEEN 16 AND 128),
  state text NOT NULL DEFAULT 'AWAITING_PROVIDER' CHECK(state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER','SIMULATED_COMPLETED','SIMULATED_FAILED')),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK(state<>'AWAITING_CASH_HANDOVER' OR service='CASH_OUT'),
  UNIQUE(workspace_id,id),
  UNIQUE(workspace_id,idempotency_key),
  FOREIGN KEY(workspace_id,account_id) REFERENCES ops.accounts(workspace_id,id)
);
CREATE UNIQUE INDEX agency_one_open_operation ON ops.agency_operations(workspace_id)
  WHERE state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER');
CREATE TABLE ops.agency_events (
  workspace_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  state text NOT NULL CHECK(state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER','SIMULATED_COMPLETED','SIMULATED_FAILED')),
  occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(operation_id,state),
  FOREIGN KEY(workspace_id,operation_id) REFERENCES ops.agency_operations(workspace_id,id)
);
CREATE TABLE ops.agency_cash_counts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL REFERENCES ops.workspaces(id),
  counted_minor bigint NOT NULL CHECK(counted_minor BETWEEN 0 AND 100000000000),
  expected_minor bigint NOT NULL CHECK(expected_minor>=0),
  idempotency_key text NOT NULL CHECK(length(idempotency_key) BETWEEN 16 AND 128),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(workspace_id,idempotency_key)
);

-- Serialize all agency mutations on the owned Wakala workspace row.
CREATE FUNCTION ops.lock_agency(p_owner text,p_workspace uuid)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM 1 FROM ops.workspaces WHERE id=p_workspace AND owner_sub=p_owner AND kind='WAKALA' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Agency unavailable' USING ERRCODE='P0002'; END IF;
  INSERT INTO ops.agency_positions(workspace_id) VALUES(p_workspace) ON CONFLICT DO NOTHING;
END $$;

CREATE FUNCTION ops.open_agency_operation(p_owner text,p_workspace uuid,p_account uuid,p_service text,p_amount bigint,p_reference text,p_key text)
RETURNS ops.agency_operations LANGUAGE plpgsql AS $$
DECLARE r ops.agency_operations; DECLARE pos ops.agency_positions; DECLARE f bigint;
BEGIN
  PERFORM ops.lock_agency(p_owner,p_workspace);
  SELECT * INTO r FROM ops.agency_operations WHERE workspace_id=p_workspace AND idempotency_key=p_key;
  IF FOUND THEN
    IF r.account_id IS DISTINCT FROM p_account OR r.service IS DISTINCT FROM p_service OR r.amount_minor IS DISTINCT FROM p_amount OR r.sample_reference IS DISTINCT FROM p_reference THEN
      RAISE EXCEPTION 'Idempotency key conflict' USING ERRCODE='P0003';
    END IF;
    RETURN r;
  END IF;
  IF p_service IS NULL OR p_service NOT IN ('CASH_IN','CASH_OUT','SEND','ELECTRICITY','SCHOOL','BILL','AIRTIME','REFILL') OR p_amount IS NULL OR p_amount NOT BETWEEN 10000 AND 1000000000 THEN
    RAISE EXCEPTION 'Invalid agency operation' USING ERRCODE='23514';
  END IF;
  PERFORM 1 FROM ops.accounts WHERE workspace_id=p_workspace AND id=p_account AND state='SAMPLE_ACTIVE' AND provider<>'Selcom' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Agency account unavailable' USING ERRCODE='P0002'; END IF;
  IF EXISTS(SELECT 1 FROM ops.agency_operations WHERE workspace_id=p_workspace AND state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER')) THEN
    RAISE EXCEPTION 'Resolve open agency operation first' USING ERRCODE='P0003';
  END IF;
  INSERT INTO ops.agency_float(workspace_id,account_id) VALUES(p_workspace,p_account) ON CONFLICT DO NOTHING;
  SELECT * INTO pos FROM ops.agency_positions WHERE workspace_id=p_workspace;
  SELECT float_minor INTO f FROM ops.agency_float WHERE workspace_id=p_workspace AND account_id=p_account;
  IF (p_service='CASH_OUT' AND pos.cash_minor<p_amount) OR (p_service='REFILL' AND pos.reserve_minor<p_amount) OR (p_service NOT IN ('CASH_OUT','REFILL') AND f<p_amount) THEN
    RAISE EXCEPTION 'Insufficient sample funds' USING ERRCODE='P0003';
  END IF;
  INSERT INTO ops.agency_operations(workspace_id,account_id,service,amount_minor,sample_reference,idempotency_key)
    VALUES(p_workspace,p_account,p_service,p_amount,p_reference,p_key) RETURNING * INTO r;
  INSERT INTO ops.agency_events(workspace_id,operation_id,state) VALUES(p_workspace,r.id,r.state);
  RETURN r;
END $$;

CREATE FUNCTION ops.resolve_agency_operation(p_owner text,p_workspace uuid,p_id uuid,p_success boolean)
RETURNS ops.agency_operations LANGUAGE plpgsql AS $$
DECLARE r ops.agency_operations; DECLARE target text;
BEGIN
  IF p_success IS NULL THEN RAISE EXCEPTION 'Explicit outcome required' USING ERRCODE='23514'; END IF;
  PERFORM ops.lock_agency(p_owner,p_workspace);
  SELECT * INTO r FROM ops.agency_operations WHERE workspace_id=p_workspace AND id=p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Agency operation unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state<>'AWAITING_PROVIDER' THEN
    IF (p_success AND r.state IN ('AWAITING_CASH_HANDOVER','SIMULATED_COMPLETED')) OR (NOT p_success AND r.state='SIMULATED_FAILED') THEN RETURN r; END IF;
    RAISE EXCEPTION 'Conflicting terminal outcome' USING ERRCODE='P0003';
  END IF;
  IF NOT p_success THEN target:='SIMULATED_FAILED';
  ELSIF r.service='CASH_OUT' THEN
    UPDATE ops.agency_float SET float_minor=float_minor+r.amount_minor WHERE workspace_id=p_workspace AND account_id=r.account_id;
    target:='AWAITING_CASH_HANDOVER';
  ELSIF r.service='REFILL' THEN
    UPDATE ops.agency_positions SET reserve_minor=reserve_minor-r.amount_minor WHERE workspace_id=p_workspace AND reserve_minor>=r.amount_minor;
    IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient sample reserve' USING ERRCODE='P0003'; END IF;
    UPDATE ops.agency_float SET float_minor=float_minor+r.amount_minor WHERE workspace_id=p_workspace AND account_id=r.account_id;
    target:='SIMULATED_COMPLETED';
  ELSE
    -- Cash-funded service: sample cash received from the customer, float spent.
    UPDATE ops.agency_float SET float_minor=float_minor-r.amount_minor WHERE workspace_id=p_workspace AND account_id=r.account_id AND float_minor>=r.amount_minor;
    IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient sample float' USING ERRCODE='P0003'; END IF;
    UPDATE ops.agency_positions SET cash_minor=cash_minor+r.amount_minor WHERE workspace_id=p_workspace;
    target:='SIMULATED_COMPLETED';
  END IF;
  UPDATE ops.agency_operations SET state=target WHERE id=r.id RETURNING * INTO r;
  INSERT INTO ops.agency_events(workspace_id,operation_id,state) VALUES(p_workspace,r.id,target);
  RETURN r;
END $$;

CREATE FUNCTION ops.record_agency_handover(p_owner text,p_workspace uuid,p_id uuid)
RETURNS ops.agency_operations LANGUAGE plpgsql AS $$
DECLARE r ops.agency_operations;
BEGIN
  PERFORM ops.lock_agency(p_owner,p_workspace);
  SELECT * INTO r FROM ops.agency_operations WHERE workspace_id=p_workspace AND id=p_id AND service='CASH_OUT' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Withdrawal unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state='SIMULATED_COMPLETED' THEN RETURN r; END IF;
  IF r.state<>'AWAITING_CASH_HANDOVER' THEN RAISE EXCEPTION 'Confirm withdrawal first' USING ERRCODE='P0003'; END IF;
  UPDATE ops.agency_positions SET cash_minor=cash_minor-r.amount_minor WHERE workspace_id=p_workspace AND cash_minor>=r.amount_minor;
  IF NOT FOUND THEN RAISE EXCEPTION 'Insufficient sample cash' USING ERRCODE='P0003'; END IF;
  UPDATE ops.agency_operations SET state='SIMULATED_COMPLETED' WHERE id=r.id RETURNING * INTO r;
  INSERT INTO ops.agency_events(workspace_id,operation_id,state) VALUES(p_workspace,r.id,r.state);
  RETURN r;
END $$;

CREATE FUNCTION ops.record_agency_count(p_owner text,p_workspace uuid,p_count bigint,p_key text)
RETURNS ops.agency_cash_counts LANGUAGE plpgsql AS $$
DECLARE c ops.agency_cash_counts; DECLARE expected bigint;
BEGIN
  PERFORM ops.lock_agency(p_owner,p_workspace);
  SELECT * INTO c FROM ops.agency_cash_counts WHERE workspace_id=p_workspace AND idempotency_key=p_key;
  IF FOUND THEN
    IF c.counted_minor IS DISTINCT FROM p_count THEN RAISE EXCEPTION 'Count conflict' USING ERRCODE='P0003'; END IF;
    RETURN c;
  END IF;
  IF EXISTS(SELECT 1 FROM ops.agency_operations WHERE workspace_id=p_workspace AND state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER')) THEN RAISE EXCEPTION 'Resolve open agency operation first' USING ERRCODE='P0003'; END IF;
  SELECT cash_minor INTO expected FROM ops.agency_positions WHERE workspace_id=p_workspace;
  INSERT INTO ops.agency_cash_counts(workspace_id,counted_minor,expected_minor,idempotency_key) VALUES(p_workspace,p_count,expected,p_key) RETURNING * INTO c;
  RETURN c;
END $$;
REVOKE ALL ON ops.agency_positions,ops.agency_float,ops.agency_operations,ops.agency_events,ops.agency_cash_counts FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ops FROM PUBLIC;
COMMIT;
