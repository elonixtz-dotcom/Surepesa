DO $$
DECLARE w uuid; DECLARE b uuid; DECLARE r ops.provider_connection_attempts; DECLARE again ops.provider_connection_attempts;
DECLARE approved ops.provider_connection_attempts;
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
  BEGIN
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('PROVIDER-TEST-A','WAKALA','Sample agent') RETURNING id INTO w;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('PROVIDER-TEST-B','BUSINESS','Sample business') RETURNING id INTO b;
    r:=ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_PENDING','provider-test-0001');
    IF r.account_id IS NOT NULL OR r.state<>'SAMPLE_PENDING' THEN RAISE EXCEPTION 'Pending link activated'; END IF;
    PERFORM ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_DENIED','provider-test-0002');
    PERFORM ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_UNAVAILABLE','provider-test-0003');
    IF EXISTS(SELECT 1 FROM ops.accounts WHERE workspace_id=w) THEN RAISE EXCEPTION 'Unapproved account created'; END IF;
    approved:=ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_VERIFIED','provider-test-0004');
    IF approved.account_id IS NULL THEN RAISE EXCEPTION 'Approved fixture missing'; END IF;
    again:=ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_VERIFIED','provider-test-0004');
    IF again.id IS DISTINCT FROM approved.id OR again.account_id IS DISTINCT FROM approved.account_id THEN RAISE EXCEPTION 'Attempt replay failed'; END IF;
    again:=ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_VERIFIED','provider-test-0005');
    IF again.account_id IS DISTINCT FROM approved.account_id OR (SELECT count(*) FROM ops.accounts WHERE workspace_id=w)<>1 THEN RAISE EXCEPTION 'Duplicate account'; END IF;
    BEGIN
      PERFORM ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-OTHER','SAMPLE_VERIFIED','provider-test-0004');
      RAISE EXCEPTION 'Changed request accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.record_sample_provider_attempt('PROVIDER-TEST-B',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_VERIFIED','provider-test-0006');
      RAISE EXCEPTION 'Wrong owner accepted';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    BEGIN
      PERFORM ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'Selcom','SAMPLE-AGENCY','SAMPLE_VERIFIED','provider-test-0006');
      RAISE EXCEPTION 'Unsupported scope accepted';
    EXCEPTION WHEN SQLSTATE '23514' THEN NULL; END;
    UPDATE ops.accounts SET state='DISCONNECTED' WHERE id=approved.account_id;
    BEGIN
      PERFORM ops.record_sample_provider_attempt('PROVIDER-TEST-A',w,'M-Pesa','SAMPLE-AGENCY','SAMPLE_VERIFIED','provider-test-0007');
      RAISE EXCEPTION 'Disconnected account silently reactivated';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    IF EXISTS(SELECT 1 FROM ops.agency_float WHERE workspace_id=w) OR
       EXISTS(SELECT 1 FROM ops.agency_positions WHERE workspace_id=w) OR
       EXISTS(SELECT 1 FROM ops.agency_operations WHERE workspace_id=w) OR
       EXISTS(SELECT 1 FROM ops.payment_requests WHERE workspace_id IN (w,b)) OR
       EXISTS(SELECT 1 FROM ops.recovery_receipts WHERE workspace_id IN (w,b)) THEN
      RAISE EXCEPTION 'Provider connection changed financial state';
    END IF;
    RAISE EXCEPTION 'rollback test fixtures' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
