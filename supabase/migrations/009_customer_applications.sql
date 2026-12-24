-- Customer application intake only. Approval and account creation are separate.
BEGIN;

CREATE TABLE public.customer_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name text NOT NULL,
  business_name text NOT NULL,
  business_description text NOT NULL,
  email text NOT NULL,
  phone text NOT NULL,
  website text,
  state_id smallint NOT NULL REFERENCES public.states(id),
  city text NOT NULL,
  category_id uuid NOT NULL REFERENCES public.categories(id),
  status text NOT NULL DEFAULT 'pending' CHECK (status = 'pending'),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT application_full_name CHECK (char_length(btrim(full_name)) BETWEEN 1 AND 120),
  CONSTRAINT application_business_name CHECK (char_length(btrim(business_name)) BETWEEN 1 AND 160),
  CONSTRAINT application_description CHECK (char_length(btrim(business_description)) BETWEEN 1 AND 500),
  CONSTRAINT application_city CHECK (char_length(btrim(city)) BETWEEN 1 AND 100),
  CONSTRAINT application_email CHECK (
    char_length(email) <= 254 AND email = lower(btrim(email))
    AND email ~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$'
  ),
  CONSTRAINT application_phone CHECK (
    char_length(phone) BETWEEN 7 AND 30
    AND phone ~ '^\+?[0-9 ()-]+$'
    AND char_length(regexp_replace(phone, '[^0-9]', '', 'g')) BETWEEN 7 AND 15
  ),
  CONSTRAINT application_website CHECK (
    website IS NULL OR (char_length(website) <= 2048
      AND website ~* '^https?://([a-z0-9]([a-z0-9.-]*[a-z0-9])?|\[[0-9a-f:.]+\])(:[0-9]{1,5})?([/?#][^[:space:]]*)?$'
      AND COALESCE(substring(website from '(?i)^https?://[^/?#]*:([0-9]{1,5})(?:[/?#]|$)')::integer <= 65535, true))
  )
);

CREATE UNIQUE INDEX customer_applications_pending_email
  ON public.customer_applications (email) WHERE status = 'pending';
CREATE INDEX customer_applications_created_at ON public.customer_applications (created_at);
ALTER TABLE public.customer_applications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.customer_applications FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.customer_applications TO authenticated;
GRANT ALL ON public.customer_applications TO service_role;
CREATE POLICY customer_applications_admin_read ON public.customer_applications
  FOR SELECT TO authenticated USING (public.get_current_admin() IS NOT NULL);

CREATE FUNCTION public.submit_customer_application(
  p_full_name text, p_business_name text, p_description text, p_email text,
  p_phone text, p_website text, p_state_id smallint, p_city text, p_category_id uuid
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off
AS $$
DECLARE
  v_recent integer;
  v_daily integer;
BEGIN
  -- Serialize the quota check with insertion, including concurrent API calls.
  PERFORM pg_catalog.pg_advisory_xact_lock(900009);
  SELECT count(*) FILTER (WHERE created_at > now() - interval '10 minutes'),
         count(*)
    INTO v_recent, v_daily
  FROM public.customer_applications WHERE created_at > now() - interval '24 hours';
  IF v_recent >= 30 OR v_daily >= 100 THEN
    RAISE EXCEPTION 'Application intake is temporarily at capacity' USING ERRCODE = 'P0001';
  END IF;

  INSERT INTO public.customer_applications
    (full_name, business_name, business_description, email, phone, website, state_id, city, category_id)
  VALUES
    (btrim(p_full_name), btrim(p_business_name), btrim(p_description), lower(btrim(p_email)),
     btrim(p_phone), NULLIF(btrim(p_website), ''), p_state_id, btrim(p_city), p_category_id);
END
$$;
REVOKE ALL ON FUNCTION public.submit_customer_application(text,text,text,text,text,text,smallint,text,uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.submit_customer_application(text,text,text,text,text,text,smallint,text,uuid)
  TO anon, authenticated;

COMMIT;
