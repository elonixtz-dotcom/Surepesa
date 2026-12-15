DO $$
DECLARE w uuid; DECLARE b uuid; DECLARE s ops.device_sessions; DECLARE s2 ops.device_sessions;
DECLARE r ops.bank_device_registrations; DECLARE a ops.bank_device_registrations; DECLARE t timestamptz:=clock_timestamp();
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
  BEGIN
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('BANK-TEST-A','WAKALA','Agent fixture') RETURNING id INTO w;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('BANK-TEST-A','BUSINESS','Business fixture') RETURNING id INTO b;
    s:=ops.enroll_device_session('BANK-TEST-A',repeat('a',64),'WEB',t);
    s2:=ops.enroll_device_session('BANK-TEST-A',repeat('b',64),'ANDROID',t);
    r:=ops.request_sample_bank_device('BANK-TEST-A',w,s.id,'NBC','SAMPLE-AGENCY','SAMPLE_PENDING','bank-request-pending');
    BEGIN
      PERFORM ops.activate_sample_bank_device('BANK-TEST-A',w,s.id,r.id);
      RAISE EXCEPTION 'Pending activation accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    IF EXISTS(SELECT 1 FROM ops.accounts WHERE workspace_id=w) THEN RAISE EXCEPTION 'Premature account'; END IF;
    r:=ops.request_sample_bank_device('BANK-TEST-A',w,s.id,'CRDB','SAMPLE-AGENCY','SAMPLE_VERIFIED','bank-request-approved');
    BEGIN
      PERFORM ops.activate_sample_bank_device('BANK-TEST-A',w,s2.id,r.id);
      RAISE EXCEPTION 'Other session activated registration';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    a:=ops.activate_sample_bank_device('BANK-TEST-A',w,s.id,r.id);
    IF a.state<>'SAMPLE_ACTIVE' OR a.account_id IS NULL THEN RAISE EXCEPTION 'Activation missing'; END IF;
    PERFORM ops.require_bank_agency_session('BANK-TEST-A',w,s.id,a.account_id,'CASH_IN');
    BEGIN
      PERFORM ops.require_bank_agency_session('BANK-TEST-A',w,s2.id,a.account_id,'CASH_IN');
      RAISE EXCEPTION 'Unregistered session accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.require_bank_agency_session('BANK-TEST-A',w,s.id,a.account_id,'AIRTIME');
      RAISE EXCEPTION 'Unsupported service accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.request_sample_bank_device('BANK-TEST-A',b,s.id,'NBC','SAMPLE-AGENCY','SAMPLE_VERIFIED','bank-request-business');
      RAISE EXCEPTION 'Business scope accepted';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    PERFORM ops.revoke_sample_bank_device('BANK-TEST-A',w,s.id,a.id);
    BEGIN
      PERFORM ops.require_bank_agency_session('BANK-TEST-A',w,s.id,a.account_id,'CASH_IN');
      RAISE EXCEPTION 'Revoked registration accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    r:=ops.request_sample_bank_device('BANK-TEST-A',w,s.id,'NBC','SAMPLE-EXPIRED','SAMPLE_VERIFIED','bank-request-expired');
    UPDATE ops.bank_device_registrations SET activation_expires_at=clock_timestamp()-interval '1 second' WHERE id=r.id;
    BEGIN
      PERFORM ops.activate_sample_bank_device('BANK-TEST-A',w,s.id,r.id);
      RAISE EXCEPTION 'Expired activation accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    PERFORM ops.revoke_device_session('BANK-TEST-A',repeat('a',64),t,s.id);
    BEGIN
      PERFORM ops.request_sample_bank_device('BANK-TEST-A',w,s.id,'NBC','SAMPLE-AGENCY','SAMPLE_VERIFIED','bank-request-revoked');
      RAISE EXCEPTION 'Revoked session accepted';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    IF EXISTS(SELECT 1 FROM ops.agency_float WHERE workspace_id=w) OR EXISTS(SELECT 1 FROM ops.agency_operations WHERE workspace_id=w)
      OR EXISTS(SELECT 1 FROM ops.payment_requests WHERE workspace_id IN(w,b)) THEN RAISE EXCEPTION 'Registration moved funds'; END IF;
    RAISE EXCEPTION 'Rollback fixture' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
