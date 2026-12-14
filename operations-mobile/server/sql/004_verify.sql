DO $$
DECLARE a ops.device_sessions; DECLARE b ops.device_sessions; DECLARE c ops.device_sessions;
DECLARE again ops.device_sessions; DECLARE old_s ops.device_sessions; DECLARE d timestamptz:=clock_timestamp();
DECLARE h1 text:=repeat('a',64); DECLARE h2 text:=repeat('b',64);
DECLARE h3 text:=repeat('c',64); DECLARE h4 text:=repeat('d',64); DECLARE h5 text:=repeat('e',64);
BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'wrong database'; END IF;
  BEGIN
    a:=ops.enroll_device_session('DEVICE-TEST-A',h1,'WEB',d);
    again:=ops.enroll_device_session('DEVICE-TEST-A',h1,'WEB',d);
    IF a.id<>again.id OR a.expires_at<>again.expires_at THEN RAISE EXCEPTION 'Enrollment replay changed session'; END IF;
    b:=ops.enroll_device_session('DEVICE-TEST-A',h2,'ANDROID',d);
    c:=ops.enroll_device_session('DEVICE-TEST-B',h3,'IOS',d);
    PERFORM ops.active_device_session('DEVICE-TEST-A',h1,d);
    BEGIN
      PERFORM ops.active_device_session('DEVICE-TEST-B',h1,d);
      RAISE EXCEPTION 'Foreign subject accepted';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    BEGIN
      PERFORM ops.revoke_device_session('DEVICE-TEST-A',h1,d,c.id);
      RAISE EXCEPTION 'Foreign device revoked';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL; END;
    PERFORM ops.revoke_device_session('DEVICE-TEST-A',h1,d,b.id);
    PERFORM ops.revoke_device_session('DEVICE-TEST-A',h1,d,b.id);
    BEGIN
      PERFORM ops.active_device_session('DEVICE-TEST-A',h2,d);
      RAISE EXCEPTION 'Revoked device still active';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    BEGIN
      PERFORM ops.enroll_device_session('DEVICE-TEST-A',h2,'ANDROID',d);
      RAISE EXCEPTION 'Revoked issuer session re-enrolled';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    BEGIN
      PERFORM ops.enroll_device_session('DEVICE-TEST-A',h4,'WEB',d-interval '6 minutes');
      RAISE EXCEPTION 'Stale authentication accepted';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    INSERT INTO ops.device_sessions(owner_sub,issuer_sid_hash,platform,authenticated_at,expires_at)
      VALUES('DEVICE-TEST-A',h4,'WEB',d-interval '6 minutes',d-interval '6 minutes'+interval '24 hours')
      RETURNING * INTO old_s;
    BEGIN
      PERFORM ops.revoke_device_session('DEVICE-TEST-A',h4,old_s.authenticated_at,a.id);
      RAISE EXCEPTION 'Stale sign-in revoked another device';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    PERFORM ops.revoke_device_session('DEVICE-TEST-A',h4,old_s.authenticated_at,old_s.id);
    INSERT INTO ops.device_sessions(owner_sub,issuer_sid_hash,platform,authenticated_at,expires_at)
      VALUES('DEVICE-TEST-A',h5,'WEB',d-interval '25 hours',d-interval '1 hour');
    BEGIN
      PERFORM ops.active_device_session('DEVICE-TEST-A',h5,d-interval '25 hours');
      RAISE EXCEPTION 'Expired session accepted';
    EXCEPTION WHEN SQLSTATE 'P0004' THEN NULL; END;
    PERFORM ops.active_device_session('DEVICE-TEST-B',h3,d);
    RAISE EXCEPTION 'rollback test fixtures' USING ERRCODE='P9999';
  EXCEPTION WHEN SQLSTATE 'P9999' THEN NULL;
  END;
END $$;
