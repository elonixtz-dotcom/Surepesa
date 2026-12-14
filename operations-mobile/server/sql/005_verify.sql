DO $$
DECLARE w uuid; DECLARE other_w uuid; DECLARE biz uuid; DECLARE a uuid;
DECLARE r ops.agency_operations; DECLARE receipt ops.recovery_receipts; DECLARE replay ops.recovery_receipts;
DECLARE h text:=repeat('a',64); DECLARE key text:='recovery-test-0001';
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'wrong database'; END IF;
  BEGIN
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('RECOVERY-TEST-A','WAKALA','Sample A') RETURNING id INTO w;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('RECOVERY-TEST-A','BUSINESS','Sample B') RETURNING id INTO biz;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('RECOVERY-TEST-B','WAKALA','Sample C') RETURNING id INTO other_w;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(w,'M-Pesa','SAMPLE-R') RETURNING id INTO a;
    -- A rollback must remove both mutation and receipt.
    BEGIN
      PERFORM ops.lookup_recovery('RECOVERY-TEST-A',w,key,h,'AGENCY_CREATE');
      r:=ops.open_agency_operation('RECOVERY-TEST-A',w,a,'CASH_OUT',500000,'SAMPLE-R',key);
      PERFORM ops.record_recovery('RECOVERY-TEST-A',w,key,h,'AGENCY_CREATE',r.id,r.state,r.amount_minor);
      RAISE EXCEPTION 'abort sample commit' USING ERRCODE='P9998';
    EXCEPTION WHEN SQLSTATE 'P9998' THEN NULL; END;
    IF EXISTS(SELECT 1 FROM ops.recovery_receipts WHERE owner_sub='RECOVERY-TEST-A') OR
       EXISTS(SELECT 1 FROM ops.agency_operations WHERE workspace_id=w) THEN RAISE EXCEPTION 'Atomic rollback failed'; END IF;
    PERFORM ops.lookup_recovery('RECOVERY-TEST-A',w,key,h,'AGENCY_CREATE');
    r:=ops.open_agency_operation('RECOVERY-TEST-A',w,a,'CASH_OUT',500000,'SAMPLE-R',key);
    receipt:=ops.record_recovery('RECOVERY-TEST-A',w,key,h,'AGENCY_CREATE',r.id,r.state,r.amount_minor);
    SELECT * INTO replay FROM ops.lookup_recovery('RECOVERY-TEST-A',w,key,h,'AGENCY_CREATE');
    IF replay.id IS DISTINCT FROM receipt.id OR replay.record_id IS DISTINCT FROM r.id THEN RAISE EXCEPTION 'Receipt replay failed'; END IF;
    BEGIN
      PERFORM ops.lookup_recovery('RECOVERY-TEST-A',w,key,repeat('b',64),'AGENCY_CREATE');
      RAISE EXCEPTION 'Changed request accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.lookup_recovery('RECOVERY-TEST-A',biz,'recovery-test-0002',h,'COLLECTION_CREATE');
      RAISE EXCEPTION 'Cross-workspace financial write allowed before review';
    EXCEPTION WHEN SQLSTATE 'P0005' THEN NULL; END;
    BEGIN
      PERFORM ops.acknowledge_recovery('RECOVERY-TEST-B',receipt.id);
      RAISE EXCEPTION 'Foreign owner acknowledged receipt';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    PERFORM ops.lookup_recovery('RECOVERY-TEST-B',other_w,'recovery-test-0002',h,'AGENCY_CREATE');
    PERFORM ops.acknowledge_recovery('RECOVERY-TEST-A',receipt.id);
    PERFORM ops.acknowledge_recovery('RECOVERY-TEST-A',receipt.id);
    PERFORM ops.lookup_recovery('RECOVERY-TEST-A',biz,'recovery-test-0002',h,'COLLECTION_CREATE');
    SELECT * INTO replay FROM ops.lookup_recovery('RECOVERY-TEST-A',w,key,h,'AGENCY_CREATE');
    IF replay.id IS DISTINCT FROM receipt.id OR replay.acknowledged_at IS NULL THEN RAISE EXCEPTION 'Acknowledged key lost'; END IF;
    RAISE EXCEPTION 'rollback test fixtures' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
