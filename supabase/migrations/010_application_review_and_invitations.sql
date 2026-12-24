-- Application review and invitation tracking. Activation remains a separate step.
BEGIN;

ALTER TABLE public.customer_applications
  DROP CONSTRAINT customer_applications_status_check,
  ADD CONSTRAINT customer_applications_status_check CHECK (status IN ('pending', 'approved', 'rejected')),
  ADD COLUMN reviewed_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  ADD COLUMN reviewed_at timestamptz,
  ADD COLUMN review_reason text,
  ADD COLUMN invitation_state text NOT NULL DEFAULT 'not_started'
    CHECK (invitation_state IN ('not_started', 'sending', 'sent', 'retryable', 'uncertain')),
  ADD CONSTRAINT application_review_consistency CHECK (
    (status = 'pending' AND reviewed_by IS NULL AND reviewed_at IS NULL AND review_reason IS NULL)
    OR (status IN ('approved', 'rejected') AND reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL AND review_reason IS NOT NULL
      AND char_length(btrim(review_reason)) BETWEEN 1 AND 500)
  );

CREATE TABLE lavairan_private.customer_invitations (
  application_id uuid PRIMARY KEY REFERENCES public.customer_applications(id) ON DELETE RESTRICT,
  email text NOT NULL UNIQUE,
  nonce uuid UNIQUE,
  user_id uuid UNIQUE REFERENCES auth.users(id) ON DELETE RESTRICT,
  attempted_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  attempted_at timestamptz,
  last_error text
);
REVOKE ALL ON lavairan_private.customer_invitations FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION lavairan_private.application_email_lock(p_email text)
RETURNS void LANGUAGE sql SET search_path = '' AS $$
  SELECT pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(pg_catalog.lower(p_email), 100010))
$$;
REVOKE ALL ON FUNCTION lavairan_private.application_email_lock(text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.review_customer_application(p_application_id uuid, p_decision text, p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_admin uuid; v_email text; v_status text;
BEGIN
  v_admin := public.get_current_admin();
  IF v_admin IS NULL THEN RAISE EXCEPTION 'Administrator MFA required' USING ERRCODE = '42501'; END IF;
  IF p_decision NOT IN ('approved', 'rejected') OR p_decision IS NULL
    OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'A decision and reason are required' USING ERRCODE = '22023';
  END IF;
  SELECT email INTO v_email FROM public.customer_applications WHERE id = p_application_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Application not found' USING ERRCODE = 'P0002'; END IF;
  PERFORM lavairan_private.application_email_lock(v_email);
  SELECT status INTO v_status FROM public.customer_applications WHERE id = p_application_id FOR UPDATE;
  IF v_status <> 'pending' THEN RAISE EXCEPTION 'Application already reviewed' USING ERRCODE = 'P0003'; END IF;
  IF p_decision = 'approved' THEN
    IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = v_email)
      OR EXISTS (SELECT 1 FROM lavairan_private.customer_invitations WHERE email = v_email) THEN
      RAISE EXCEPTION 'An account or invitation already exists; manual review required' USING ERRCODE = 'P1004';
    END IF;
    INSERT INTO lavairan_private.customer_invitations(application_id, email) VALUES (p_application_id, v_email);
  END IF;
  UPDATE public.customer_applications SET status = p_decision, reviewed_by = v_admin,
    reviewed_at = now(), review_reason = btrim(p_reason) WHERE id = p_application_id;
  INSERT INTO public.audit_logs(admin_user_id, actor_user_id, action, resource_type, resource_id, reason)
    VALUES (v_admin, v_admin, 'application_' || p_decision, 'customer_application', p_application_id, btrim(p_reason));
END
$$;

CREATE FUNCTION public.start_customer_invitation(p_application_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_admin uuid; v_email text; v_state text; v_nonce uuid;
BEGIN
  v_admin := public.get_current_admin();
  IF v_admin IS NULL THEN RAISE EXCEPTION 'Administrator MFA required' USING ERRCODE = '42501'; END IF;
  SELECT email INTO v_email FROM public.customer_applications WHERE id = p_application_id AND status = 'approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved application not found' USING ERRCODE = 'P0002'; END IF;
  PERFORM lavairan_private.application_email_lock(v_email);
  SELECT a.invitation_state INTO v_state
    FROM public.customer_applications a JOIN lavairan_private.customer_invitations i ON i.application_id = a.id
    WHERE a.id = p_application_id AND a.status = 'approved' FOR UPDATE OF a, i;
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved application not found' USING ERRCODE = 'P0002'; END IF;
  IF v_state = 'sent' THEN RAISE EXCEPTION 'Invitation already sent' USING ERRCODE = 'P0003'; END IF;
  IF v_state IN ('sending', 'uncertain') THEN
    RAISE EXCEPTION 'Delivery is uncertain; automated retry is disabled' USING ERRCODE = 'P0005';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = v_email) THEN
    RAISE EXCEPTION 'An account already exists; manual review required' USING ERRCODE = 'P1004';
  END IF;
  v_nonce := gen_random_uuid();
  UPDATE lavairan_private.customer_invitations SET nonce = v_nonce, user_id = NULL,
    attempted_by = v_admin, attempted_at = now(), last_error = NULL WHERE application_id = p_application_id;
  UPDATE public.customer_applications SET invitation_state = 'sending' WHERE id = p_application_id;
  INSERT INTO public.audit_logs(admin_user_id, actor_user_id, action, resource_type, resource_id)
    VALUES (v_admin, v_admin, 'invitation_started', 'customer_application', p_application_id);
  RETURN jsonb_build_object('email', v_email, 'nonce', v_nonce);
END
$$;

-- Only the trusted server may report the result of its Auth request.
CREATE FUNCTION public.record_customer_invitation_failure(p_application_id uuid, p_nonce uuid, p_error_code text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_email text; v_admin uuid; v_state text; v_nonce uuid;
BEGIN
  SELECT email INTO v_email FROM lavairan_private.customer_invitations WHERE application_id = p_application_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invitation not found' USING ERRCODE = 'P0002'; END IF;
  PERFORM lavairan_private.application_email_lock(v_email);
  SELECT a.invitation_state, i.nonce, i.attempted_by INTO v_state, v_nonce, v_admin
    FROM public.customer_applications a JOIN lavairan_private.customer_invitations i ON i.application_id = a.id
    WHERE a.id = p_application_id FOR UPDATE OF a, i;
  IF v_nonce IS DISTINCT FROM p_nonce THEN RAISE EXCEPTION 'Invitation attempt changed' USING ERRCODE = 'P0003'; END IF;
  IF v_state = 'sent' THEN RETURN; END IF;
  IF v_state <> 'sending' THEN RAISE EXCEPTION 'Invitation is not sending' USING ERRCODE = 'P0003'; END IF;
  UPDATE public.customer_applications SET invitation_state =
    CASE WHEN p_error_code = 'over_email_send_rate_limit' THEN 'retryable' ELSE 'uncertain' END
    WHERE id = p_application_id;
  UPDATE lavairan_private.customer_invitations SET last_error = left(p_error_code, 100)
    WHERE application_id = p_application_id;
  INSERT INTO public.audit_logs(admin_user_id, actor_user_id, action, resource_type, resource_id, details)
    VALUES (v_admin, v_admin, 'invitation_failed', 'customer_application', p_application_id,
      jsonb_build_object('error_code', left(p_error_code, 100)));
END
$$;

-- Reserve approved email addresses against other Auth creations while an invite is pending.
CREATE FUNCTION lavairan_private.guard_invited_auth_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_nonce uuid; v_state text; v_user_id uuid;
BEGIN
  IF NEW.email IS NULL OR (TG_OP = 'UPDATE' AND NEW.email IS NOT DISTINCT FROM OLD.email) THEN RETURN NEW; END IF;
  PERFORM lavairan_private.application_email_lock(lower(NEW.email));
  SELECT i.nonce, a.invitation_state, i.user_id INTO v_nonce, v_state, v_user_id
    FROM lavairan_private.customer_invitations i JOIN public.customer_applications a ON a.id = i.application_id
    WHERE i.email = lower(NEW.email);
  IF FOUND AND NOT (
    TG_OP = 'INSERT' AND v_state = 'sending' AND v_nonce IS NOT NULL AND v_user_id IS NULL
    AND COALESCE(NEW.raw_user_meta_data->>'lavairan_invite_nonce' = v_nonce::text, false)
  ) THEN
    RAISE EXCEPTION 'Email reserved for approved invitation' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER lavairan_guard_invited_auth_user
  BEFORE INSERT OR UPDATE OF email ON auth.users FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_invited_auth_user();

CREATE FUNCTION lavairan_private.bind_invited_auth_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  UPDATE lavairan_private.customer_invitations i SET user_id = NEW.id
    FROM public.customer_applications a
    WHERE a.id = i.application_id AND a.invitation_state = 'sending'
      AND i.email = lower(NEW.email) AND i.user_id IS NULL
      AND i.nonce::text = NEW.raw_user_meta_data->>'lavairan_invite_nonce';
  IF FOUND THEN
    UPDATE auth.users SET raw_user_meta_data = COALESCE(raw_user_meta_data, '{}'::jsonb) - 'lavairan_invite_nonce'
      WHERE id = NEW.id;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER lavairan_bind_invited_auth_user
  AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION lavairan_private.bind_invited_auth_user();

CREATE FUNCTION lavairan_private.record_invited_auth_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_application_id uuid; v_admin uuid;
BEGIN
  IF NEW.invited_at IS NULL OR NEW.invited_at IS NOT DISTINCT FROM OLD.invited_at THEN RETURN NEW; END IF;
  SELECT application_id, attempted_by INTO v_application_id, v_admin
    FROM lavairan_private.customer_invitations WHERE user_id = NEW.id;
  IF FOUND THEN
    UPDATE public.customer_applications SET invitation_state = 'sent'
      WHERE id = v_application_id AND invitation_state = 'sending';
    IF FOUND THEN
      INSERT INTO public.audit_logs(admin_user_id, actor_user_id, action, resource_type, resource_id)
        VALUES (v_admin, v_admin, 'invitation_sent', 'customer_application', v_application_id);
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER lavairan_record_invited_auth_user
  AFTER UPDATE OF invited_at ON auth.users FOR EACH ROW EXECUTE FUNCTION lavairan_private.record_invited_auth_user();

REVOKE ALL ON FUNCTION public.review_customer_application(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.start_customer_invitation(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.record_customer_invitation_failure(uuid,uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.review_customer_application(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.start_customer_invitation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_customer_invitation_failure(uuid,uuid,text) TO service_role;
REVOKE ALL ON FUNCTION lavairan_private.guard_invited_auth_user() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION lavairan_private.bind_invited_auth_user() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION lavairan_private.record_invited_auth_user() FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
