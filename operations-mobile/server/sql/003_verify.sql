DO $$
DECLARE w uuid; DECLARE other_w uuid; DECLARE b uuid; DECLARE a uuid; DECLARE foreign_a uuid; DECLARE r ops.agency_operations; DECLARE c ops.agency_cash_counts;
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'wrong database'; END IF;
  BEGIN
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('AGENCY-TEST-A','WAKALA','Sample A') RETURNING id INTO w;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('AGENCY-TEST-B','WAKALA','Sample B') RETURNING id INTO other_w;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('AGENCY-TEST-A','BUSINESS','Sample business') RETURNING id INTO b;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(w,'M-Pesa','SAMPLE-A') RETURNING id INTO a;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(other_w,'M-Pesa','SAMPLE-B') RETURNING id INTO foreign_a;
    BEGIN
      PERFORM ops.open_agency_operation('AGENCY-TEST-A',w,foreign_a,'REFILL',5000000,'SAMPLE-X','agency-test-0000');
      RAISE EXCEPTION 'cross workspace account accepted';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    BEGIN
      PERFORM ops.lock_agency('AGENCY-TEST-A',b);
      RAISE EXCEPTION 'business allowed into agency';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    BEGIN
      PERFORM ops.open_agency_operation('AGENCY-TEST-A',w,a,'CASH_IN',1000000,'SAMPLE-X','agency-test-0001');
      RAISE EXCEPTION 'insufficient float accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    r:=ops.open_agency_operation('AGENCY-TEST-A',w,a,'REFILL',20000000,'SAMPLE-R','agency-test-0002');
    PERFORM ops.open_agency_operation('AGENCY-TEST-A',w,a,'REFILL',20000000,'SAMPLE-R','agency-test-0002');
    BEGIN
      PERFORM ops.open_agency_operation('AGENCY-TEST-A',w,a,'REFILL',10000000,'SAMPLE-R','agency-test-0002');
      RAISE EXCEPTION 'changed retry accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    PERFORM ops.resolve_agency_operation('AGENCY-TEST-A',w,r.id,true);
    PERFORM ops.resolve_agency_operation('AGENCY-TEST-A',w,r.id,true);
    IF (SELECT reserve_minor FROM ops.agency_positions WHERE workspace_id=w)<>80000000 OR (SELECT float_minor FROM ops.agency_float WHERE workspace_id=w AND account_id=a)<>20000000 THEN RAISE EXCEPTION 'refill balance mismatch'; END IF;
    r:=ops.open_agency_operation('AGENCY-TEST-A',w,a,'CASH_OUT',5000000,'SAMPLE-O','agency-test-0003');
    BEGIN
      PERFORM ops.record_agency_handover('AGENCY-TEST-A',w,r.id);
      RAISE EXCEPTION 'early handover allowed';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.open_agency_operation('AGENCY-TEST-A',w,a,'CASH_IN',5000000,'SAMPLE-I','agency-test-0004');
      RAISE EXCEPTION 'concurrent open operation accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    PERFORM ops.resolve_agency_operation('AGENCY-TEST-A',w,r.id,true);
    PERFORM ops.resolve_agency_operation('AGENCY-TEST-A',w,r.id,true);
    IF (SELECT cash_minor FROM ops.agency_positions WHERE workspace_id=w)<>120000000 OR (SELECT float_minor FROM ops.agency_float WHERE workspace_id=w AND account_id=a)<>25000000 THEN RAISE EXCEPTION 'premature cash handover or float mismatch'; END IF;
    PERFORM ops.record_agency_handover('AGENCY-TEST-A',w,r.id);
    PERFORM ops.record_agency_handover('AGENCY-TEST-A',w,r.id);
    IF (SELECT cash_minor FROM ops.agency_positions WHERE workspace_id=w)<>115000000 OR (SELECT count(*) FROM ops.agency_events WHERE operation_id=r.id)<>3 THEN RAISE EXCEPTION 'handover replay'; END IF;
    r:=ops.open_agency_operation('AGENCY-TEST-A',w,a,'BILL',1000000,'SAMPLE-B','agency-test-0005');
    PERFORM ops.resolve_agency_operation('AGENCY-TEST-A',w,r.id,false);
    IF (SELECT cash_minor FROM ops.agency_positions WHERE workspace_id=w)<>115000000 OR (SELECT float_minor FROM ops.agency_float WHERE workspace_id=w AND account_id=a)<>25000000 THEN RAISE EXCEPTION 'failed operation changed balances'; END IF;
    r:=ops.open_agency_operation('AGENCY-TEST-A',w,a,'CASH_IN',1000000,'SAMPLE-I','agency-test-0006');
    PERFORM ops.resolve_agency_operation('AGENCY-TEST-A',w,r.id,true);
    c:=ops.record_agency_count('AGENCY-TEST-A',w,115000000,'agency-count-0001');
    IF c.expected_minor<>116000000 OR c.counted_minor<>115000000 THEN RAISE EXCEPTION 'cash count mismatch'; END IF;
    IF (SELECT cash_minor FROM ops.agency_positions WHERE workspace_id=w)<>116000000 THEN RAISE EXCEPTION 'count adjusted balance'; END IF;
    RAISE EXCEPTION 'rollback test fixtures' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
