-- Wakala bank device authorization foundation; no actual bank/device credentials.
BEGIN;
DO $$ BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
END $$;
CREATE TABLE ops.bank_device_registrations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL REFERENCES ops.workspaces(id),
  device_session_id uuid NOT NULL REFERENCES ops.device_sessions(id),
  provider text NOT NULL CHECK(provider IN ('NBC','CRDB','NMB')),
  sample_ref text NOT NULL CHECK(sample_ref ~ '^SAMPLE-[A-Za-z0-9-]{1,30}$'),
  request_key text NOT NULL CHECK(request_key ~ '^[A-Za-z0-9_-]{16,128}$'),
  initial_decision text NOT NULL CHECK(initial_decision IN ('SAMPLE_VERIFIED','SAMPLE_PENDING','SAMPLE_DENIED','SAMPLE_UNAVAILABLE')),
  state text NOT NULL CHECK(state IN ('SAMPLE_APPROVED','SAMPLE_PENDING','SAMPLE_DENIED','SAMPLE_UNAVAILABLE','SAMPLE_ACTIVE','REVOKED')),
  account_id uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  activation_expires_at timestamptz NOT NULL,
  activated_at timestamptz,
  revoked_at timestamptz,
  UNIQUE(workspace_id,device_session_id,request_key),
  FOREIGN KEY(workspace_id,account_id) REFERENCES ops.accounts(workspace_id,id),
  CHECK((state IN ('SAMPLE_ACTIVE','REVOKED'))=(account_id IS NOT NULL)),
  CHECK((state IN ('SAMPLE_ACTIVE','REVOKED'))=(activated_at IS NOT NULL)),
  CHECK((state='REVOKED')=(revoked_at IS NOT NULL))
);
CREATE UNIQUE INDEX bank_device_one_active ON ops.bank_device_registrations(workspace_id,device_session_id,account_id)
  WHERE state='SAMPLE_ACTIVE';

CREATE FUNCTION ops.lock_bank_session(p_owner text,p_workspace uuid,p_session uuid)
RETURNS ops.device_sessions LANGUAGE plpgsql AS $$
DECLARE s ops.device_sessions;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_owner,0));
  PERFORM 1 FROM ops.workspaces WHERE id=p_workspace AND owner_sub=p_owner AND kind='WAKALA' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Wakala workspace unavailable' USING ERRCODE='P0002'; END IF;
  SELECT * INTO s FROM ops.device_sessions WHERE id=p_session AND owner_sub=p_owner AND revoked_at IS NULL
    AND expires_at>clock_timestamp();
  IF NOT FOUND THEN RAISE EXCEPTION 'Active verified session required' USING ERRCODE='P0004'; END IF;
  RETURN s;
END $$;

CREATE FUNCTION ops.request_sample_bank_device(p_owner text,p_workspace uuid,p_session uuid,
  p_provider text,p_ref text,p_decision text,p_key text)
RETURNS ops.bank_device_registrations LANGUAGE plpgsql AS $$
DECLARE r ops.bank_device_registrations; DECLARE s ops.device_sessions;
BEGIN
  s:=ops.lock_bank_session(p_owner,p_workspace,p_session);
  SELECT * INTO r FROM ops.bank_device_registrations WHERE workspace_id=p_workspace AND device_session_id=p_session AND request_key=p_key;
  IF FOUND THEN
    IF r.provider IS DISTINCT FROM p_provider OR r.sample_ref IS DISTINCT FROM p_ref OR r.initial_decision IS DISTINCT FROM p_decision THEN
      RAISE EXCEPTION 'Bank registration key conflict' USING ERRCODE='P0003';
    END IF;
    RETURN r;
  END IF;
  INSERT INTO ops.bank_device_registrations(workspace_id,device_session_id,provider,sample_ref,request_key,initial_decision,state,activation_expires_at)
    VALUES(p_workspace,p_session,p_provider,p_ref,p_key,p_decision,
      CASE WHEN p_decision='SAMPLE_VERIFIED' THEN 'SAMPLE_APPROVED' ELSE p_decision END,
      least(s.expires_at,clock_timestamp()+interval '5 minutes')) RETURNING * INTO r;
  RETURN r;
END $$;

CREATE FUNCTION ops.activate_sample_bank_device(p_owner text,p_workspace uuid,p_session uuid,p_id uuid)
RETURNS ops.bank_device_registrations LANGUAGE plpgsql AS $$
DECLARE r ops.bank_device_registrations; DECLARE attempt ops.provider_connection_attempts;
BEGIN
  PERFORM ops.lock_bank_session(p_owner,p_workspace,p_session);
  SELECT * INTO r FROM ops.bank_device_registrations WHERE id=p_id AND workspace_id=p_workspace AND device_session_id=p_session FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bank registration unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state='SAMPLE_ACTIVE' THEN RETURN r; END IF;
  IF r.state<>'SAMPLE_APPROVED' OR r.activation_expires_at<=clock_timestamp() THEN
    RAISE EXCEPTION 'Approved unexpired registration required' USING ERRCODE='P0003';
  END IF;
  attempt:=ops.record_sample_provider_attempt(p_owner,p_workspace,r.provider,r.sample_ref,'SAMPLE_VERIFIED','bank-activate-'||r.id::text);
  UPDATE ops.bank_device_registrations SET state='SAMPLE_ACTIVE',account_id=attempt.account_id,activated_at=clock_timestamp()
    WHERE id=r.id RETURNING * INTO r;
  RETURN r;
END $$;

CREATE FUNCTION ops.revoke_sample_bank_device(p_owner text,p_workspace uuid,p_session uuid,p_id uuid)
RETURNS ops.bank_device_registrations LANGUAGE plpgsql AS $$
DECLARE r ops.bank_device_registrations;
BEGIN
  PERFORM ops.lock_bank_session(p_owner,p_workspace,p_session);
  SELECT * INTO r FROM ops.bank_device_registrations WHERE id=p_id AND workspace_id=p_workspace AND device_session_id=p_session FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Bank registration unavailable' USING ERRCODE='P0002'; END IF;
  IF r.state='REVOKED' THEN RETURN r; END IF;
  IF r.state<>'SAMPLE_ACTIVE' THEN RAISE EXCEPTION 'No active bank registration' USING ERRCODE='P0003'; END IF;
  IF EXISTS(SELECT 1 FROM ops.agency_operations WHERE workspace_id=p_workspace AND account_id=r.account_id
    AND state IN ('AWAITING_PROVIDER','AWAITING_CASH_HANDOVER')) THEN
    RAISE EXCEPTION 'Resolve open operation before unregistering' USING ERRCODE='P0003';
  END IF;
  UPDATE ops.bank_device_registrations SET state='REVOKED',revoked_at=clock_timestamp() WHERE id=r.id RETURNING * INTO r;
  RETURN r;
END $$;

-- Use inside the already owner-serialized financial transaction, before any
-- new mutation. Original receipt replay remains read-only and available.
CREATE FUNCTION ops.require_bank_agency_session(p_owner text,p_workspace uuid,p_session uuid,p_account uuid,p_service text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE p text;
BEGIN
  PERFORM ops.lock_bank_session(p_owner,p_workspace,p_session);
  SELECT provider INTO p FROM ops.accounts WHERE workspace_id=p_workspace AND id=p_account AND state='SAMPLE_ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'Account unavailable' USING ERRCODE='P0002'; END IF;
  IF p NOT IN ('NBC','CRDB','NMB') THEN RETURN; END IF;
  IF p_service IS NULL OR p_service NOT IN ('CASH_IN','CASH_OUT','SEND','ELECTRICITY','SCHOOL','BILL') OR
    NOT EXISTS(SELECT 1 FROM ops.bank_device_registrations WHERE workspace_id=p_workspace AND device_session_id=p_session
      AND account_id=p_account AND state='SAMPLE_ACTIVE') THEN
    RAISE EXCEPTION 'Approved bank device and supported service required' USING ERRCODE='P0003';
  END IF;
END $$;
REVOKE ALL ON ops.bank_device_registrations FROM PUBLIC;
REVOKE ALL ON FUNCTION ops.lock_bank_session(text,uuid,uuid),ops.request_sample_bank_device(text,uuid,uuid,text,text,text,text),
  ops.activate_sample_bank_device(text,uuid,uuid,uuid),ops.revoke_sample_bank_device(text,uuid,uuid,uuid),
  ops.require_bank_agency_session(text,uuid,uuid,uuid,text) FROM PUBLIC;
COMMIT;
