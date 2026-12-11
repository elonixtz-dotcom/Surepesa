-- Runs only on the operations sandbox. Synthetic fixtures are rolled back inside a subtransaction.
DO $$
DECLARE a uuid; DECLARE b uuid; DECLARE ac uuid; DECLARE bc uuid;
DECLARE w uuid; DECLARE wc uuid; DECLARE r ops.payment_requests; DECLARE r2 ops.payment_requests;
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'wrong test database'; END IF;
  BEGIN
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('TEST-OWNER-A','BUSINESS','Sample A') RETURNING id INTO a;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('TEST-OWNER-B','BUSINESS','Sample B') RETURNING id INTO b;
    INSERT INTO ops.workspaces(owner_sub,kind,display_name) VALUES('TEST-OWNER-A','WAKALA','Sample agent') RETURNING id INTO w;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(a,'Selcom','SAMPLE-A') RETURNING id INTO ac;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(b,'M-Pesa','SAMPLE-B') RETURNING id INTO bc;
    INSERT INTO ops.accounts(workspace_id,provider,sample_ref) VALUES(w,'M-Pesa','SAMPLE-W') RETURNING id INTO wc;
    r := ops.create_request('TEST-OWNER-A',a,ac,'LINK',15000000,'Sample shoes','TEST-idempotency-001');
    r2 := ops.create_request('TEST-OWNER-A',a,ac,'LINK',15000000,'Sample shoes','TEST-idempotency-001');
    IF r.id<>r2.id THEN RAISE EXCEPTION 'idempotency failed'; END IF;
    BEGIN
      PERFORM ops.create_request('TEST-OWNER-A',a,ac,'LINK',16000000,'Sample shoes','TEST-idempotency-001');
      RAISE EXCEPTION 'changed payload accepted';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.create_request('TEST-OWNER-B',a,ac,'LINK',15000000,'Sample shoes','TEST-idempotency-002');
      RAISE EXCEPTION 'cross tenant request allowed';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    BEGIN
      PERFORM ops.create_request('TEST-OWNER-A',a,bc,'LINK',15000000,'Sample shoes','TEST-idempotency-003');
      RAISE EXCEPTION 'cross tenant account allowed';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    BEGIN
      PERFORM ops.create_request('TEST-OWNER-A',w,wc,'LINK',15000000,'Sample shoes','TEST-idempotency-004');
      RAISE EXCEPTION 'agency float treated as business collection';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    BEGIN
      PERFORM ops.simulate_result('TEST-OWNER-A',a,r.id,true);
      RAISE EXCEPTION 'confirmation before customer choice allowed';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    r2:=ops.choose_method(r.id,'M-Pesa');
    IF r2.state<>'AWAITING_PROVIDER' OR r2.payer_method<>'M-Pesa' OR r2.account_id<>ac THEN RAISE EXCEPTION 'checkout state invalid'; END IF;
    PERFORM ops.choose_method(r.id,'M-Pesa');
    BEGIN
      PERFORM ops.choose_method(r.id,'Card payment');
      RAISE EXCEPTION 'method switched after initiation';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    BEGIN
      PERFORM ops.simulate_result('TEST-OWNER-B',b,r.id,true);
      RAISE EXCEPTION 'cross tenant confirmation allowed';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    r2:=ops.simulate_result('TEST-OWNER-A',a,r.id,true);
    PERFORM ops.simulate_result('TEST-OWNER-A',a,r.id,true);
    IF r2.state<>'SIMULATED_CONFIRMED' OR (SELECT count(*) FROM ops.request_events WHERE request_id=r.id)<>3 THEN RAISE EXCEPTION 'confirmation replay failed'; END IF;
    BEGIN
      PERFORM ops.simulate_result('TEST-OWNER-A',a,r.id,false);
      RAISE EXCEPTION 'terminal result overwritten';
    EXCEPTION WHEN SQLSTATE 'P0003' THEN NULL; END;
    RAISE EXCEPTION 'rollback test fixtures' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
