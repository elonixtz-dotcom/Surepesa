-- Isolated sandbox identity-session registry. Requires verified signed issuer
-- session claims; platform labels are not hardware attestation.
BEGIN;
DO $$ BEGIN
  IF current_database()<>'operations_mobile_sandbox' THEN RAISE EXCEPTION 'Wrong sandbox database'; END IF;
END $$;
CREATE TABLE ops.device_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_sub text NOT NULL CHECK(length(owner_sub) BETWEEN 1 AND 256),
  issuer_sid_hash text NOT NULL CHECK(issuer_sid_hash ~ '^[0-9a-f]{64}$'),
  platform text NOT NULL CHECK(platform IN ('WEB','ANDROID','IOS','OTHER')),
  authenticated_at timestamptz NOT NULL,
  enrolled_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  CHECK(expires_at=authenticated_at+interval '24 hours'),
  UNIQUE(owner_sub,issuer_sid_hash)
);
CREATE INDEX device_sessions_owner ON ops.device_sessions(owner_sub,enrolled_at DESC);

CREATE FUNCTION ops.enroll_device_session(p_owner text,p_hash text,p_platform text,p_auth_at timestamptz)
RETURNS ops.device_sessions LANGUAGE plpgsql AS $$
DECLARE s ops.device_sessions;
BEGIN
  IF p_auth_at IS NULL OR p_auth_at<clock_timestamp()-interval '5 minutes'
    OR p_auth_at>clock_timestamp()+interval '30 seconds' THEN
    RAISE EXCEPTION 'Fresh verified sign-in required' USING ERRCODE='P0004';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_owner,0));
  INSERT INTO ops.device_sessions(owner_sub,issuer_sid_hash,platform,authenticated_at,expires_at)
    VALUES(p_owner,p_hash,p_platform,p_auth_at,p_auth_at+interval '24 hours')
    ON CONFLICT(owner_sub,issuer_sid_hash) DO NOTHING;
  SELECT * INTO STRICT s FROM ops.device_sessions WHERE owner_sub=p_owner AND issuer_sid_hash=p_hash FOR UPDATE;
  -- Never re-enable a revoked or expired issuer session; a fresh sign-in must
  -- create a different issuer sid. Retrying enrollment does not extend expiry.
  IF s.revoked_at IS NOT NULL OR s.expires_at<=clock_timestamp() OR s.authenticated_at<>p_auth_at THEN
    RAISE EXCEPTION 'Issuer session unavailable' USING ERRCODE='P0004';
  END IF;
  RETURN s;
END $$;

CREATE FUNCTION ops.active_device_session(p_owner text,p_hash text,p_auth_at timestamptz)
RETURNS ops.device_sessions LANGUAGE plpgsql AS $$
DECLARE s ops.device_sessions;
BEGIN
  SELECT * INTO s FROM ops.device_sessions WHERE owner_sub=p_owner AND issuer_sid_hash=p_hash
    AND authenticated_at=p_auth_at AND revoked_at IS NULL AND expires_at>clock_timestamp();
  IF NOT FOUND THEN RAISE EXCEPTION 'Session unavailable' USING ERRCODE='P0004'; END IF;
  RETURN s;
END $$;

CREATE FUNCTION ops.revoke_device_session(p_owner text,p_hash text,p_auth_at timestamptz,p_target uuid)
RETURNS ops.device_sessions LANGUAGE plpgsql AS $$
DECLARE current_s ops.device_sessions; DECLARE target_s ops.device_sessions;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_owner,0));
  current_s:=ops.active_device_session(p_owner,p_hash,p_auth_at);
  IF current_s.id<>p_target AND (p_auth_at<clock_timestamp()-interval '5 minutes'
    OR p_auth_at>clock_timestamp()+interval '30 seconds') THEN
    RAISE EXCEPTION 'Fresh verified sign-in required for remote revocation' USING ERRCODE='P0004';
  END IF;
  SELECT * INTO target_s FROM ops.device_sessions WHERE id=p_target AND owner_sub=p_owner FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Session unavailable' USING ERRCODE='P0002'; END IF;
  UPDATE ops.device_sessions SET revoked_at=COALESCE(revoked_at,clock_timestamp())
    WHERE id=target_s.id RETURNING * INTO target_s;
  RETURN target_s;
END $$;
REVOKE ALL ON ops.device_sessions FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ops FROM PUBLIC;
COMMIT;
