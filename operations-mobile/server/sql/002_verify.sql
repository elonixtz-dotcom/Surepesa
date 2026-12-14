-- Run only after 001_init.sql, 001_verify.sql and 002_collection_scope.sql.
DO $$
DECLARE a uuid; DECLARE b uuid; DECLARE ac uuid;
DECLARE r ops.payment_requests; DECLARE q ops.payment_requests; DECLARE o ops.collection_outcomes;
DECLARE n bigint;
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'wrong database'; END IF;
  BEGIN
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('V2-TEST-A','BUSINESS','Sample A') RETURNING id INTO a;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('V2-TEST-B','BUSINESS','Sample B') RETURNING id INTO b;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(a,'M-Pesa','SAMPLE-A') RETURNING id INTO ac;
    r:=ops.create_request('V2-TEST-A',a,ac,'COLLECTION',5000000,'Sample sale','V2-idempotency-0001');
    q:=ops.create_request('V2-TEST-A',a,ac,'QR',3000000,'Sample QR','V2-idempotency-0002');
    IF r.id=q.id THEN RAISE EXCEPTION 'distinct checkout requests collapsed'; END IF;
    BEGIN
      PERFORM ops.create_request('V2-TEST-A',a,ac,'PUSHBILL',5000000,'Legacy','V2-idempotency-0003');
      RAISE EXCEPTION 'legacy kind accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    BEGIN
      PERFORM ops.create_request('V2-TEST-A',a,ac,'LINK',5000000,'Legacy','V2-idempotency-0004');
      RAISE EXCEPTION 'legacy kind accepted';
    EXCEPTION WHEN check_violation THEN NULL; END;
    BEGIN
      PERFORM ops.record_collection_outcome('V2-TEST-A',a,r.id,'SIMULATED_SETTLED');
      RAISE EXCEPTION 'unconfirmed collection settled';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    PERFORM ops.choose_method(r.id,'M-Pesa');
    PERFORM ops.simulate_result('V2-TEST-A',a,r.id,true);
    PERFORM ops.choose_method(q.id,'Card payment');
    PERFORM ops.simulate_result('V2-TEST-A',a,q.id,true);
    BEGIN
      PERFORM ops.record_collection_outcome('V2-TEST-B',b,r.id,'SIMULATED_REFUNDED');
      RAISE EXCEPTION 'cross workspace financial outcome';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    o:=ops.record_collection_outcome('V2-TEST-A',a,r.id,'SIMULATED_REFUNDED');
    IF o.outcome<>'SIMULATED_REFUNDED' THEN RAISE EXCEPTION 'refund failed'; END IF;
    PERFORM ops.record_collection_outcome('V2-TEST-A',a,r.id,'SIMULATED_REFUNDED');
    PERFORM ops.record_collection_outcome('V2-TEST-A',a,q.id,'SIMULATED_SETTLED');
    SELECT count(*) INTO n FROM ops.collection_outcomes WHERE workspace_id=a;
    IF n<>2 THEN RAISE EXCEPTION 'outcome replay'; END IF;
    BEGIN
      PERFORM ops.record_collection_outcome('V2-TEST-A',a,q.id,'SIMULATED_REFUNDED');
      RAISE EXCEPTION 'settled refund accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.record_collection_outcome('V2-TEST-A',a,r.id,'SIMULATED_SETTLED');
      RAISE EXCEPTION 'refunded collection settled';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    RAISE EXCEPTION 'rollback test fixtures' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
