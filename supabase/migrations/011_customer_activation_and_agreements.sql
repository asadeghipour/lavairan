-- Versioned published agreements and invitation-bound customer activation.
BEGIN;

CREATE TABLE public.agreement_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('customer_agreement', 'terms_of_service', 'privacy_policy')),
  version text NOT NULL CHECK (char_length(btrim(version)) BETWEEN 1 AND 100 AND version = btrim(version)),
  body text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 100000),
  published_at timestamptz NOT NULL DEFAULT now(),
  published_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  UNIQUE (kind, version)
);

CREATE TABLE lavairan_private.current_agreements (
  kind text PRIMARY KEY CHECK (kind IN ('customer_agreement', 'terms_of_service', 'privacy_policy')),
  document_id uuid NOT NULL UNIQUE REFERENCES public.agreement_documents(id) ON DELETE RESTRICT
);

CREATE TABLE lavairan_private.agreement_acceptances (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  application_id uuid NOT NULL REFERENCES public.customer_applications(id) ON DELETE RESTRICT,
  document_id uuid NOT NULL REFERENCES public.agreement_documents(id) ON DELETE RESTRICT,
  accepted_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, document_id)
);

ALTER TABLE lavairan_private.customer_invitations ADD COLUMN password_set_at timestamptz;
ALTER TABLE public.agreement_documents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.agreement_documents FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.agreement_documents TO anon, authenticated;
CREATE POLICY agreement_documents_public_read ON public.agreement_documents
  FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON lavairan_private.current_agreements, lavairan_private.agreement_acceptances
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.publish_agreement(p_kind text, p_version text, p_body text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_admin uuid; v_id uuid;
BEGIN
  v_admin := public.get_current_admin();
  IF v_admin IS NULL THEN RAISE EXCEPTION 'Administrator MFA required' USING ERRCODE = '42501'; END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('customer_agreement', 'terms_of_service', 'privacy_policy')
    OR p_version IS NULL OR char_length(btrim(p_version)) NOT BETWEEN 1 AND 100
    OR p_body IS NULL OR char_length(btrim(p_body)) NOT BETWEEN 1 AND 100000 THEN
    RAISE EXCEPTION 'Invalid agreement document' USING ERRCODE = '22023';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(900011);
  INSERT INTO public.agreement_documents(kind, version, body, published_by)
    VALUES (p_kind, btrim(p_version), p_body, v_admin) RETURNING id INTO v_id;
  INSERT INTO lavairan_private.current_agreements(kind, document_id) VALUES (p_kind, v_id)
    ON CONFLICT (kind) DO UPDATE SET document_id = EXCLUDED.document_id;
  INSERT INTO public.audit_logs(admin_user_id, actor_user_id, action, resource_type, resource_id, details)
    VALUES (v_admin, v_admin, 'agreement_published', 'agreement_document', v_id,
      jsonb_build_object('kind', p_kind, 'version', btrim(p_version)));
  RETURN v_id;
END
$$;

CREATE FUNCTION public.current_agreements()
RETURNS TABLE(id uuid, kind text, version text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
  SELECT d.id, d.kind, d.version FROM lavairan_private.current_agreements c
  JOIN public.agreement_documents d ON d.id = c.document_id AND d.kind = c.kind
  ORDER BY d.kind
$$;

CREATE FUNCTION public.invited_customer_eligible()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS (
    SELECT 1 FROM lavairan_private.customer_invitations i
    JOIN public.customer_applications a ON a.id = i.application_id
    JOIN auth.users u ON u.id = i.user_id
    WHERE i.user_id = auth.uid() AND a.status = 'approved' AND a.invitation_state = 'sent'
      AND u.email_confirmed_at IS NOT NULL AND lower(u.email) = i.email AND a.email = i.email
      AND NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = i.user_id)
  )
$$;

CREATE FUNCTION lavairan_private.note_invited_password()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF NEW.encrypted_password IS DISTINCT FROM OLD.encrypted_password
    AND NULLIF(NEW.encrypted_password, '') IS NOT NULL AND NEW.email_confirmed_at IS NOT NULL THEN
    UPDATE lavairan_private.customer_invitations SET password_set_at = now() WHERE user_id = NEW.id;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER lavairan_note_invited_password
  AFTER UPDATE OF encrypted_password ON auth.users FOR EACH ROW
  EXECUTE FUNCTION lavairan_private.note_invited_password();

CREATE FUNCTION public.activate_invited_customer(
  p_agreed boolean, p_customer_agreement uuid, p_terms_of_service uuid, p_privacy_policy uuid
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_user uuid; v_application public.customer_applications%ROWTYPE; v_documents uuid[];
BEGIN
  v_user := auth.uid();
  IF v_user IS NULL OR p_agreed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Authenticated agreement acceptance required' USING ERRCODE = '42501';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(900011);
  SELECT a.* INTO v_application
    FROM lavairan_private.customer_invitations i
    JOIN public.customer_applications a ON a.id = i.application_id
    JOIN auth.users u ON u.id = i.user_id
    WHERE i.user_id = v_user AND a.status = 'approved' AND a.invitation_state = 'sent'
      AND i.password_set_at IS NOT NULL AND u.email_confirmed_at IS NOT NULL
      AND lower(u.email) = i.email AND a.email = i.email
    FOR UPDATE OF i, a;
  IF NOT FOUND OR EXISTS (SELECT 1 FROM public.profiles WHERE id = v_user) THEN
    RAISE EXCEPTION 'Invitation is not eligible for activation' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM lavairan_private.current_agreements WHERE kind = 'customer_agreement' AND document_id = p_customer_agreement)
    OR NOT EXISTS (SELECT 1 FROM lavairan_private.current_agreements WHERE kind = 'terms_of_service' AND document_id = p_terms_of_service)
    OR NOT EXISTS (SELECT 1 FROM lavairan_private.current_agreements WHERE kind = 'privacy_policy' AND document_id = p_privacy_policy) THEN
    RAISE EXCEPTION 'Current agreement documents must be accepted' USING ERRCODE = 'P1011';
  END IF;
  v_documents := ARRAY[p_customer_agreement, p_terms_of_service, p_privacy_policy];
  INSERT INTO public.profiles(id, full_name, phone, role, account_status)
    VALUES (v_user, v_application.full_name, v_application.phone, 'customer', 'active');
  INSERT INTO lavairan_private.agreement_acceptances(user_id, application_id, document_id)
    SELECT v_user, v_application.id, unnest(v_documents);
  INSERT INTO public.audit_logs(actor_user_id, action, resource_type, resource_id)
    VALUES (v_user, 'customer_activated', 'customer_application', v_application.id);
END
$$;

REVOKE ALL ON FUNCTION public.publish_agreement(text,text,text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.current_agreements() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.invited_customer_eligible() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.activate_invited_customer(boolean,uuid,uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION lavairan_private.note_invited_password() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.publish_agreement(text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.current_agreements() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.invited_customer_eligible() TO authenticated;
GRANT EXECUTE ON FUNCTION public.activate_invited_customer(boolean,uuid,uuid,uuid) TO authenticated;

COMMIT;
