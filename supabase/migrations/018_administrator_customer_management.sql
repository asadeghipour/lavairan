BEGIN;

CREATE TABLE public.admin_customer_support_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  customer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 1 AND 500),
  started_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz,
  CHECK (ended_at IS NULL OR ended_at >= started_at)
);

CREATE INDEX admin_customer_support_sessions_customer
  ON public.admin_customer_support_sessions (customer_user_id, started_at DESC);
ALTER TABLE public.admin_customer_support_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_customer_support_sessions
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION lavairan_private.customer_support_target(p_support_session_id uuid)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_customer uuid;
  v_account_status text;
  v_deletion_state text;
  v_role text;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  SELECT s.customer_user_id, p.role::text, p.account_status::text, p.deletion_state::text
  INTO v_customer, v_role, v_account_status, v_deletion_state
  FROM public.admin_customer_support_sessions s
  JOIN public.profiles p ON p.id = s.customer_user_id
  WHERE s.id = p_support_session_id
    AND s.admin_user_id = v_admin
    AND s.ended_at IS NULL
    AND s.started_at > clock_timestamp() - interval '30 minutes'
  FOR SHARE OF s, p;
  IF NOT FOUND OR v_role <> 'customer' OR v_account_status <> 'active'
    OR v_deletion_state = 'completed' THEN
    RAISE EXCEPTION 'Active administrator support session and customer account required'
      USING ERRCODE = '42501';
  END IF;
  RETURN v_customer;
END
$$;
REVOKE ALL ON FUNCTION lavairan_private.customer_support_target(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.admin_search_customer_accounts(p_query text)
RETURNS TABLE (
  customer_user_id uuid,
  full_name text,
  email text,
  account_status text,
  deletion_state text,
  created_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  PERFORM public.require_admin_access();
  IF p_query IS NULL OR char_length(btrim(p_query)) NOT BETWEEN 2 AND 200 THEN
    RAISE EXCEPTION 'Enter a search term between 2 and 200 characters'
      USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  SELECT p.id, p.full_name, u.email::text, p.account_status::text,
    p.deletion_state::text, p.created_at
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.role = 'customer'
    AND (
      lower(COALESCE(p.full_name, '')) LIKE '%' || lower(btrim(p_query)) || '%'
      OR lower(COALESCE(u.email, '')) LIKE '%' || lower(btrim(p_query)) || '%'
      OR p.id::text = btrim(p_query)
    )
  ORDER BY p.created_at DESC, p.id
  LIMIT 50;
END
$$;

CREATE FUNCTION public.admin_get_customer_account(p_customer_id uuid)
RETURNS TABLE (
  customer_user_id uuid,
  full_name text,
  email text,
  phone text,
  account_status text,
  deletion_state text,
  created_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  PERFORM public.require_admin_access();
  RETURN QUERY
  SELECT p.id, p.full_name, u.email::text, p.phone, p.account_status::text,
    p.deletion_state::text, p.created_at
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE p.id = p_customer_id AND p.role = 'customer';
END
$$;

CREATE FUNCTION public.admin_start_customer_support(p_customer_id uuid, p_reason text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_session_id uuid;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'A support reason of 1 to 500 characters is required'
      USING ERRCODE = '22023';
  END IF;
  PERFORM 1 FROM public.profiles p
  WHERE p.id = p_customer_id AND p.role = 'customer'
    AND p.account_status = 'active' AND p.deletion_state IS DISTINCT FROM 'completed'
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Only active, non-deleted customer accounts can enter support mode'
      USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.admin_customer_support_sessions (
    admin_user_id, customer_user_id, reason
  ) VALUES (v_admin, p_customer_id, btrim(p_reason))
  RETURNING id INTO v_session_id;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'start_customer_support', 'customer_account', p_customer_id,
    btrim(p_reason), jsonb_build_object('support_session_id', v_session_id)
  );
  RETURN v_session_id;
END
$$;

CREATE FUNCTION public.admin_get_customer_support(p_support_session_id uuid)
RETURNS TABLE (
  support_session_id uuid,
  customer_user_id uuid,
  customer_full_name text,
  customer_email text,
  customer_phone text,
  account_status text,
  deletion_state text,
  admin_user_id uuid,
  admin_full_name text,
  reason text,
  expires_at timestamptz,
  can_manage boolean
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  RETURN QUERY
  SELECT s.id, p.id, p.full_name, u.email::text, p.phone,
    p.account_status::text, p.deletion_state::text, a.id, a.full_name, s.reason,
    s.started_at + interval '30 minutes',
    p.role = 'customer' AND p.account_status = 'active'
      AND p.deletion_state IS DISTINCT FROM 'completed'
  FROM public.admin_customer_support_sessions s
  JOIN public.profiles p ON p.id = s.customer_user_id
  JOIN auth.users u ON u.id = p.id
  JOIN public.profiles a ON a.id = s.admin_user_id
  WHERE s.id = p_support_session_id AND s.admin_user_id = v_admin
    AND s.ended_at IS NULL
    AND s.started_at > clock_timestamp() - interval '30 minutes';
END
$$;

CREATE FUNCTION public.admin_end_customer_support(p_support_session_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_customer uuid;
  v_reason text;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  UPDATE public.admin_customer_support_sessions
  SET ended_at = clock_timestamp()
  WHERE id = p_support_session_id AND admin_user_id = v_admin AND ended_at IS NULL
  RETURNING customer_user_id, reason INTO v_customer, v_reason;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active support session not found' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'end_customer_support', 'customer_account', v_customer,
    v_reason, jsonb_build_object('support_session_id', p_support_session_id)
  );
END
$$;

CREATE FUNCTION public.admin_save_customer_business(
  p_support_session_id uuid,
  p_business_id uuid,
  p_name text,
  p_description text,
  p_website_url text,
  p_phone text,
  p_email text,
  p_street_address text,
  p_city_id uuid,
  p_state_id smallint,
  p_zip_code text,
  p_category_ids uuid[],
  p_publish boolean
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_reason text;
  v_business_id uuid;
  v_old_business public.businesses%ROWTYPE;
  v_business_status public.content_status;
  v_listing_status public.content_status;
  v_listing_id uuid;
  v_tier public.listing_tier;
  v_publish boolean := COALESCE(p_publish, false);
  v_before jsonb;
  v_after jsonb;
BEGIN
  v_owner := lavairan_private.customer_support_target(p_support_session_id);
  v_admin := public.get_current_admin();
  SELECT reason INTO STRICT v_reason FROM public.admin_customer_support_sessions
  WHERE id = p_support_session_id;
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 160
    OR p_description IS NOT NULL AND char_length(p_description) > 2000
    OR p_website_url IS NOT NULL AND (
      char_length(p_website_url) > 2048 OR p_website_url !~* '^https?://[^/[:space:]]+'
      OR p_website_url ~ '[[:space:]]')
    OR p_phone IS NOT NULL AND (char_length(p_phone) > 30 OR p_phone !~ '^\+?[0-9\-\(\)\s]+$')
    OR p_email IS NOT NULL AND (char_length(p_email) > 254
      OR p_email !~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
    OR p_street_address IS NOT NULL AND char_length(p_street_address) > 200
    OR p_zip_code IS NOT NULL AND char_length(p_zip_code) > 20 THEN
    RAISE EXCEPTION 'Business details are invalid' USING ERRCODE = '22023';
  END IF;
  IF p_state_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.states s WHERE s.id = p_state_id
  ) OR p_city_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.cities c WHERE c.id = p_city_id AND c.state_id = p_state_id
  ) OR p_category_ids IS NULL OR cardinality(p_category_ids) NOT BETWEEN 1 AND 20
    OR array_position(p_category_ids, NULL::uuid) IS NOT NULL OR EXISTS (
      SELECT 1 FROM unnest(p_category_ids) category_id
      WHERE NOT EXISTS (SELECT 1 FROM public.categories c WHERE c.id = category_id)
    ) THEN
    RAISE EXCEPTION 'Choose a valid category and location' USING ERRCODE = '22023';
  END IF;

  IF p_business_id IS NULL THEN
    INSERT INTO public.businesses (
      owner_id, name, description, website_url, phone, email, street_address,
      city_id, state_id, zip_code, content_status, published_at
    ) VALUES (
      v_owner, btrim(p_name), NULLIF(btrim(p_description), ''),
      NULLIF(btrim(p_website_url), ''), NULLIF(btrim(p_phone), ''),
      NULLIF(btrim(p_email), ''), NULLIF(btrim(p_street_address), ''),
      p_city_id, p_state_id, NULLIF(btrim(p_zip_code), ''),
      CASE WHEN v_publish THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      CASE WHEN v_publish THEN clock_timestamp() ELSE NULL END
    ) RETURNING id INTO v_business_id;
    INSERT INTO public.business_listings (business_id, tier, content_status, published_at)
    VALUES (v_business_id, 'free',
      CASE WHEN v_publish THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      CASE WHEN v_publish THEN clock_timestamp() ELSE NULL END)
    RETURNING id, tier, content_status INTO v_listing_id, v_tier, v_listing_status;
  ELSE
    SELECT * INTO v_old_business FROM public.businesses
    WHERE id = p_business_id AND owner_id = v_owner FOR UPDATE;
    IF NOT FOUND OR v_old_business.content_status = 'suspended' THEN
      RAISE EXCEPTION 'Business unavailable or suspended' USING ERRCODE = '42501';
    END IF;
    SELECT id, tier, content_status INTO v_listing_id, v_tier, v_listing_status
    FROM public.business_listings WHERE business_id = p_business_id FOR UPDATE;
    IF NOT FOUND THEN
      INSERT INTO public.business_listings (business_id, tier, content_status)
      VALUES (p_business_id, 'free', 'draft')
      RETURNING id, tier, content_status INTO v_listing_id, v_tier, v_listing_status;
    END IF;
    IF v_listing_status = 'suspended' THEN
      RAISE EXCEPTION 'Business listing is suspended' USING ERRCODE = '42501';
    END IF;
    v_before := jsonb_build_object(
      'name', v_old_business.name, 'description', v_old_business.description,
      'website_url', v_old_business.website_url, 'phone', v_old_business.phone,
      'email', v_old_business.email, 'street_address', v_old_business.street_address,
      'city_id', v_old_business.city_id, 'state_id', v_old_business.state_id,
      'zip_code', v_old_business.zip_code, 'content_status', v_old_business.content_status,
      'listing_tier', v_tier, 'listing_status', v_listing_status,
      'category_ids', (SELECT COALESCE(jsonb_agg(bc.category_id ORDER BY bc.category_id), '[]'::jsonb)
        FROM public.business_categories bc WHERE bc.business_id = p_business_id)
    );
    UPDATE public.businesses SET
      name = btrim(p_name), description = NULLIF(btrim(p_description), ''),
      website_url = NULLIF(btrim(p_website_url), ''), phone = NULLIF(btrim(p_phone), ''),
      email = NULLIF(btrim(p_email), ''), street_address = NULLIF(btrim(p_street_address), ''),
      city_id = p_city_id, state_id = p_state_id, zip_code = NULLIF(btrim(p_zip_code), ''),
      content_status = CASE WHEN v_publish THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      published_at = CASE WHEN v_publish THEN COALESCE(v_old_business.published_at, clock_timestamp()) ELSE NULL END
    WHERE id = p_business_id;
    UPDATE public.business_listings SET
      content_status = CASE WHEN v_publish THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      published_at = CASE WHEN v_publish THEN COALESCE(published_at, clock_timestamp()) ELSE NULL END
    WHERE id = v_listing_id;
    v_business_id := p_business_id;
  END IF;

  DELETE FROM public.business_categories
  WHERE business_id = v_business_id AND NOT (category_id = ANY(p_category_ids));
  INSERT INTO public.business_categories (business_id, category_id)
  SELECT v_business_id, category_id
  FROM (SELECT DISTINCT unnest(p_category_ids) AS category_id) categories
  ON CONFLICT (business_id, category_id) DO NOTHING;
  SELECT jsonb_build_object(
    'name', b.name, 'description', b.description, 'website_url', b.website_url,
    'phone', b.phone, 'email', b.email, 'street_address', b.street_address,
    'city_id', b.city_id, 'state_id', b.state_id, 'zip_code', b.zip_code,
    'content_status', b.content_status, 'listing_tier', bl.tier,
    'listing_status', bl.content_status,
    'category_ids', (SELECT COALESCE(jsonb_agg(bc.category_id ORDER BY bc.category_id), '[]'::jsonb)
      FROM public.business_categories bc WHERE bc.business_id = b.id)
  ) INTO v_after
  FROM public.businesses b JOIN public.business_listings bl ON bl.business_id = b.id
  WHERE b.id = v_business_id;
  IF p_business_id IS NULL THEN
    v_before := NULL;
  END IF;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, CASE WHEN p_business_id IS NULL THEN 'support_create_business' ELSE 'support_update_business' END,
    'business', v_business_id, v_reason,
    jsonb_build_object('support_session_id', p_support_session_id,
      'customer_user_id', v_owner, 'before', v_before, 'after', v_after)
  );
  RETURN v_business_id;
END
$$;

CREATE FUNCTION public.admin_save_customer_event(
  p_support_session_id uuid,
  p_event_id uuid,
  p_title text,
  p_description text,
  p_venue_name text,
  p_street_address text,
  p_zip_code text,
  p_state_id smallint,
  p_city_id uuid,
  p_start_date date,
  p_start_time time,
  p_end_date date,
  p_end_time time,
  p_event_timezone text,
  p_ticket_url text,
  p_sold_out boolean,
  p_publish boolean
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_reason text;
  v_event_id uuid;
  v_old public.events%ROWTYPE;
  v_before jsonb;
  v_after jsonb;
BEGIN
  v_owner := lavairan_private.customer_support_target(p_support_session_id);
  v_admin := public.get_current_admin();
  SELECT reason INTO STRICT v_reason FROM public.admin_customer_support_sessions
  WHERE id = p_support_session_id;
  IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 160
    OR p_description IS NOT NULL AND char_length(p_description) > 5000
    OR p_venue_name IS NOT NULL AND char_length(p_venue_name) > 160
    OR p_street_address IS NOT NULL AND char_length(p_street_address) > 240
    OR p_zip_code IS NOT NULL AND char_length(p_zip_code) > 20
    OR p_start_date IS NULL OR p_start_time IS NULL OR p_end_date IS NULL OR p_end_time IS NULL
    OR p_end_date < p_start_date OR (p_end_date = p_start_date AND p_end_time <= p_start_time)
    OR p_state_id IS NULL OR p_city_id IS NULL
    OR NOT EXISTS (SELECT 1 FROM public.cities c WHERE c.id = p_city_id AND c.state_id = p_state_id)
    OR p_event_timezone IS NULL OR NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_timezone_names z WHERE z.name = p_event_timezone
    )
    OR p_ticket_url IS NOT NULL AND (
      char_length(p_ticket_url) > 2048 OR p_ticket_url !~* '^https?://[^/[:space:]]+'
      OR p_ticket_url ~ '[[:space:]]' OR p_ticket_url ~* '^https?://[^/[:space:]]*@'
    ) THEN
    RAISE EXCEPTION 'Event details, dates, time zone, or location are invalid'
      USING ERRCODE = '22023';
  END IF;

  IF p_event_id IS NULL THEN
    INSERT INTO public.events (
      owner_id, title, description, venue_name, street_address, zip_code,
      state_id, city_id, start_date, start_time, end_date, end_time,
      event_timezone, ticket_url, sold_out, content_status, published_at
    ) VALUES (
      v_owner, btrim(p_title), NULLIF(btrim(p_description), ''),
      NULLIF(btrim(p_venue_name), ''), NULLIF(btrim(p_street_address), ''),
      NULLIF(btrim(p_zip_code), ''), p_state_id, p_city_id, p_start_date,
      p_start_time, p_end_date, p_end_time, p_event_timezone,
      NULLIF(btrim(p_ticket_url), ''), COALESCE(p_sold_out, false),
      CASE WHEN COALESCE(p_publish, false) THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      CASE WHEN COALESCE(p_publish, false) THEN clock_timestamp() ELSE NULL END
    ) RETURNING id INTO v_event_id;
  ELSE
    SELECT * INTO v_old FROM public.events
    WHERE id = p_event_id AND owner_id = v_owner FOR UPDATE;
    IF NOT FOUND OR v_old.content_status = 'suspended' THEN
      RAISE EXCEPTION 'Event unavailable or suspended' USING ERRCODE = '42501';
    END IF;
    v_before := to_jsonb(v_old) - 'owner_id' - 'created_at' - 'updated_at';
    UPDATE public.events SET
      title = btrim(p_title), description = NULLIF(btrim(p_description), ''),
      venue_name = NULLIF(btrim(p_venue_name), ''),
      street_address = NULLIF(btrim(p_street_address), ''),
      zip_code = NULLIF(btrim(p_zip_code), ''), state_id = p_state_id, city_id = p_city_id,
      start_date = p_start_date, start_time = p_start_time, end_date = p_end_date,
      end_time = p_end_time, event_timezone = p_event_timezone,
      ticket_url = NULLIF(btrim(p_ticket_url), ''), sold_out = COALESCE(p_sold_out, false),
      content_status = CASE WHEN COALESCE(p_publish, false) THEN 'published'::public.content_status ELSE 'draft'::public.content_status END,
      published_at = CASE WHEN COALESCE(p_publish, false) THEN COALESCE(v_old.published_at, clock_timestamp()) ELSE NULL END,
      suspended_at = v_old.suspended_at
    WHERE id = p_event_id;
    v_event_id := p_event_id;
  END IF;
  SELECT to_jsonb(e) - 'owner_id' - 'created_at' - 'updated_at'
  INTO v_after FROM public.events e WHERE e.id = v_event_id;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, CASE WHEN p_event_id IS NULL THEN 'support_create_event' ELSE 'support_update_event' END,
    'event', v_event_id, v_reason,
    jsonb_build_object('support_session_id', p_support_session_id,
      'customer_user_id', v_owner, 'before', v_before, 'after', v_after)
  );
  RETURN v_event_id;
END
$$;

CREATE FUNCTION public.admin_save_customer_ad_draft(
  p_support_session_id uuid,
  p_ad_id uuid,
  p_title text,
  p_content text,
  p_landing_url text,
  p_position_id bigint,
  p_plan_id uuid,
  p_target_coverage text,
  p_region_id uuid,
  p_state_id smallint,
  p_category_id uuid
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_reason text;
  v_ad public.advertisements%ROWTYPE;
  v_position public.ad_positions%ROWTYPE;
  v_ad_id uuid;
  v_is_nationwide boolean;
  v_region_id uuid;
  v_state_id smallint;
  v_before jsonb;
  v_after jsonb;
BEGIN
  v_owner := lavairan_private.customer_support_target(p_support_session_id);
  v_admin := public.get_current_admin();
  SELECT reason INTO STRICT v_reason FROM public.admin_customer_support_sessions
  WHERE id = p_support_session_id;
  IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 160
    OR p_content IS NOT NULL AND char_length(p_content) > 5000
    OR NOT lavairan_private.valid_customer_ad_url(p_landing_url) THEN
    RAISE EXCEPTION 'Advertisement title, content, or website URL is invalid'
      USING ERRCODE = '22023';
  END IF;
  IF p_ad_id IS NOT NULL THEN
    SELECT * INTO v_ad FROM public.advertisements
    WHERE id = p_ad_id AND owner_id = v_owner FOR UPDATE;
    IF NOT FOUND OR v_ad.content_status <> 'draft'
      OR EXISTS (SELECT 1 FROM public.ad_purchases ap WHERE ap.ad_id = p_ad_id)
      OR EXISTS (SELECT 1 FROM public.ad_reservations ar WHERE ar.ad_id = p_ad_id) THEN
      RAISE EXCEPTION 'Only an unpaid, unreserved customer draft can be edited'
        USING ERRCODE = '42501';
    END IF;
    v_before := to_jsonb(v_ad) - 'owner_id' - 'created_at' - 'updated_at';
  END IF;
  IF p_position_id IS NULL AND p_plan_id IS NULL AND p_target_coverage IS NULL THEN
    IF p_ad_id IS NULL OR p_region_id IS NOT NULL OR p_state_id IS NOT NULL OR p_category_id IS NOT NULL THEN
      RAISE EXCEPTION 'A configured placement is required for a new advertisement'
        USING ERRCODE = '22023';
    END IF;
    UPDATE public.advertisements SET
      title = btrim(p_title), content = NULLIF(btrim(p_content), ''),
      landing_url = p_landing_url
    WHERE id = p_ad_id AND owner_id = v_owner AND content_status = 'draft';
    v_ad_id := p_ad_id;
    SELECT to_jsonb(a) - 'owner_id' - 'created_at' - 'updated_at'
    INTO v_after FROM public.advertisements a WHERE a.id = v_ad_id;
    INSERT INTO public.audit_logs (
      admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
    ) VALUES (
      v_admin, v_admin, 'support_update_ad_draft', 'advertisement', v_ad_id, v_reason,
      jsonb_build_object('support_session_id', p_support_session_id,
        'customer_user_id', v_owner, 'before', v_before, 'after', v_after,
        'payment_or_reservation_created', false)
    );
    RETURN v_ad_id;
  END IF;
  IF p_position_id IS NULL OR p_plan_id IS NULL
    OR p_target_coverage NOT IN ('nationwide', 'regional', 'state') THEN
    RAISE EXCEPTION 'Choose a configured placement and coverage' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_position FROM public.ad_positions
  WHERE id = p_position_id AND enabled AND ad_size IS NOT NULL FOR SHARE;
  IF NOT FOUND OR NOT EXISTS (
    SELECT 1
    FROM public.ad_pricing_dimensions d
    JOIN public.pricing_plans pp ON pp.id = d.plan_id AND pp.is_purchasable
    JOIN public.product_types pt ON pt.id = pp.product_type_id AND pt.name = 'Advertisement'
    JOIN public.pricing pr ON pr.plan_id = pp.id
      AND pr.valid_from <= clock_timestamp()
      AND (pr.valid_until IS NULL OR pr.valid_until > clock_timestamp())
    WHERE d.plan_id = p_plan_id AND d.page = v_position.page
      AND d.position_type = v_position.position_type AND d.ad_size = v_position.ad_size
      AND d.strategy = v_position.strategy AND d.coverage = p_target_coverage
      AND ((pp.billing_model = 'fixed_days' AND d.duration_days = pp.billing_period)
        OR (pp.billing_model = 'calendar_month' AND d.duration_days IS NULL))
      AND (v_position.coverage = 'flexible'
        OR v_position.coverage = CASE WHEN p_target_coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END)
  ) THEN
    RAISE EXCEPTION 'No enabled, currently priced placement matches this draft'
      USING ERRCODE = 'P0003';
  END IF;
  IF p_target_coverage = 'nationwide' THEN
    IF p_region_id IS NOT NULL OR p_state_id IS NOT NULL THEN
      RAISE EXCEPTION 'Nationwide advertising cannot include a region or state'
        USING ERRCODE = '22023';
    END IF;
    v_is_nationwide := true;
    v_region_id := NULL;
    v_state_id := NULL;
  ELSIF p_target_coverage = 'regional' THEN
    IF p_region_id IS NULL OR p_state_id IS NOT NULL
      OR NOT EXISTS (SELECT 1 FROM public.regional_group_states rgs WHERE rgs.region_id = p_region_id) THEN
      RAISE EXCEPTION 'Choose a configured region' USING ERRCODE = '22023';
    END IF;
    v_is_nationwide := false;
    v_region_id := p_region_id;
    v_state_id := NULL;
  ELSE
    IF p_state_id IS NULL OR p_region_id IS NOT NULL
      OR NOT EXISTS (SELECT 1 FROM public.states s WHERE s.id = p_state_id) THEN
      RAISE EXCEPTION 'Choose a configured state' USING ERRCODE = '22023';
    END IF;
    v_is_nationwide := false;
    v_region_id := NULL;
    v_state_id := p_state_id;
  END IF;
  IF (v_position.page = 'category') IS DISTINCT FROM (p_category_id IS NOT NULL)
    OR p_category_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.categories c WHERE c.id = p_category_id
    ) THEN
    RAISE EXCEPTION 'Choose a category only for category-page advertisements'
      USING ERRCODE = '22023';
  END IF;

  IF p_ad_id IS NULL THEN
    INSERT INTO public.advertisements (
      owner_id, title, content, landing_url, placement_type, ad_size, rotation_strategy,
      rotation_interval_seconds, is_nationwide, region_id, state_id, category_id, content_status
    ) VALUES (
      v_owner, btrim(p_title), NULLIF(btrim(p_content), ''), p_landing_url,
      v_position.page::public.ad_placement_type, v_position.ad_size, v_position.strategy,
      CASE WHEN v_position.strategy = 'rotating' THEN 10 ELSE NULL END,
      v_is_nationwide, v_region_id, v_state_id, p_category_id, 'draft'
    ) RETURNING id INTO v_ad_id;
  ELSE
    UPDATE public.advertisements SET
      title = btrim(p_title), content = NULLIF(btrim(p_content), ''),
      landing_url = p_landing_url, placement_type = v_position.page::public.ad_placement_type,
      ad_size = v_position.ad_size, rotation_strategy = v_position.strategy,
      rotation_interval_seconds = CASE WHEN v_position.strategy = 'rotating' THEN 10 ELSE NULL END,
      is_nationwide = v_is_nationwide, region_id = v_region_id, state_id = v_state_id,
      category_id = p_category_id
    WHERE id = p_ad_id AND owner_id = v_owner;
    v_ad_id := p_ad_id;
  END IF;
  SELECT to_jsonb(a) - 'owner_id' - 'created_at' - 'updated_at'
  INTO v_after FROM public.advertisements a WHERE a.id = v_ad_id;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, CASE WHEN p_ad_id IS NULL THEN 'support_create_ad_draft' ELSE 'support_update_ad_draft' END,
    'advertisement', v_ad_id, v_reason,
    jsonb_build_object('support_session_id', p_support_session_id,
      'customer_user_id', v_owner, 'before', v_before, 'after', v_after,
      'payment_or_reservation_created', false)
  );
  RETURN v_ad_id;
END
$$;

CREATE FUNCTION public.admin_attach_customer_business_logo(
  p_support_session_id uuid,
  p_business_id uuid,
  p_storage_path text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_reason text;
  v_path text;
BEGIN
  v_owner := lavairan_private.customer_support_target(p_support_session_id);
  v_admin := public.get_current_admin();
  v_path := v_owner::text || '/' || p_business_id::text || '/logo';
  SELECT reason INTO STRICT v_reason FROM public.admin_customer_support_sessions
  WHERE id = p_support_session_id;
  IF p_storage_path IS DISTINCT FROM v_path
    OR NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id = 'business-logos' AND o.name = v_path
        AND o.metadata->>'mimetype' IN ('image/png', 'image/jpeg')
        AND (o.metadata->>'size') ~ '^[0-9]+$'
        AND (o.metadata->>'size')::bigint <= 716800
    ) THEN
    RAISE EXCEPTION 'Validated customer logo upload required' USING ERRCODE = '42501';
  END IF;
  UPDATE public.businesses SET logo_url = 'business-logos/' || v_path
  WHERE id = p_business_id AND owner_id = v_owner AND content_status <> 'suspended';
  IF NOT FOUND THEN RAISE EXCEPTION 'Business unavailable or suspended' USING ERRCODE = '42501'; END IF;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (v_admin, v_admin, 'support_update_business_logo', 'business', p_business_id,
    v_reason, jsonb_build_object('support_session_id', p_support_session_id,
      'customer_user_id', v_owner, 'storage_path', v_path));
END
$$;

CREATE FUNCTION public.admin_attach_customer_event_image(
  p_support_session_id uuid,
  p_event_id uuid,
  p_storage_path text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_reason text;
  v_path text;
BEGIN
  v_owner := lavairan_private.customer_support_target(p_support_session_id);
  v_admin := public.get_current_admin();
  v_path := v_owner::text || '/' || p_event_id::text || '/image';
  SELECT reason INTO STRICT v_reason FROM public.admin_customer_support_sessions
  WHERE id = p_support_session_id;
  IF p_storage_path IS DISTINCT FROM v_path
    OR NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id = 'event-images' AND o.name = v_path
        AND o.metadata->>'mimetype' IN ('image/png', 'image/jpeg')
        AND (o.metadata->>'size') ~ '^[0-9]+$'
        AND (o.metadata->>'size')::bigint <= 716800
    ) THEN
    RAISE EXCEPTION 'Validated customer event image upload required' USING ERRCODE = '42501';
  END IF;
  UPDATE public.events SET image_url = 'event-images/' || v_path
  WHERE id = p_event_id AND owner_id = v_owner AND content_status <> 'suspended';
  IF NOT FOUND THEN RAISE EXCEPTION 'Event unavailable or suspended' USING ERRCODE = '42501'; END IF;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (v_admin, v_admin, 'support_update_event_image', 'event', p_event_id,
    v_reason, jsonb_build_object('support_session_id', p_support_session_id,
      'customer_user_id', v_owner, 'storage_path', v_path));
END
$$;

CREATE FUNCTION public.admin_attach_customer_ad_draft_image(
  p_support_session_id uuid,
  p_ad_id uuid
) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_reason text;
  v_path text;
BEGIN
  v_owner := lavairan_private.customer_support_target(p_support_session_id);
  v_admin := public.get_current_admin();
  SELECT reason INTO STRICT v_reason FROM public.admin_customer_support_sessions
  WHERE id = p_support_session_id;
  v_path := 'ad-images/' || v_owner::text || '/' || p_ad_id::text || '/creative';
  PERFORM 1 FROM public.advertisements a
  WHERE a.id = p_ad_id AND a.owner_id = v_owner AND a.content_status = 'draft'
    AND NOT EXISTS (SELECT 1 FROM public.ad_purchases ap WHERE ap.ad_id = a.id)
    AND NOT EXISTS (SELECT 1 FROM public.ad_reservations ar WHERE ar.ad_id = a.id)
  FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS (
    SELECT 1 FROM storage.objects o
    WHERE o.bucket_id = 'ad-images' AND o.name = v_owner::text || '/' || p_ad_id::text || '/creative'
      AND o.metadata->>'mimetype' IN ('image/png', 'image/jpeg')
      AND (o.metadata->>'size') ~ '^[0-9]+$'
      AND (o.metadata->>'size')::bigint <= 716800
  ) THEN
    RAISE EXCEPTION 'Validated image for an unpaid customer draft required' USING ERRCODE = '42501';
  END IF;
  UPDATE public.advertisements SET image_url = v_path WHERE id = p_ad_id AND owner_id = v_owner;
  INSERT INTO public.audit_logs (
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (v_admin, v_admin, 'support_update_ad_draft_image', 'advertisement', p_ad_id,
    v_reason, jsonb_build_object('support_session_id', p_support_session_id,
      'customer_user_id', v_owner, 'storage_path', v_path));
  RETURN v_path;
END
$$;

REVOKE ALL ON FUNCTION public.admin_search_customer_accounts(text),
  public.admin_get_customer_account(uuid),
  public.admin_start_customer_support(uuid, text),
  public.admin_get_customer_support(uuid),
  public.admin_end_customer_support(uuid),
  public.admin_save_customer_business(uuid, uuid, text, text, text, text, text, text, uuid, smallint, text, uuid[], boolean),
  public.admin_save_customer_event(uuid, uuid, text, text, text, text, text, smallint, uuid, date, time, date, time, text, text, boolean, boolean),
  public.admin_save_customer_ad_draft(uuid, uuid, text, text, text, bigint, uuid, text, uuid, smallint, uuid),
  public.admin_attach_customer_business_logo(uuid, uuid, text),
  public.admin_attach_customer_event_image(uuid, uuid, text),
  public.admin_attach_customer_ad_draft_image(uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_search_customer_accounts(text),
  public.admin_get_customer_account(uuid),
  public.admin_start_customer_support(uuid, text),
  public.admin_get_customer_support(uuid),
  public.admin_end_customer_support(uuid),
  public.admin_save_customer_business(uuid, uuid, text, text, text, text, text, text, uuid, smallint, text, uuid[], boolean),
  public.admin_save_customer_event(uuid, uuid, text, text, text, text, text, smallint, uuid, date, time, date, time, text, text, boolean, boolean),
  public.admin_save_customer_ad_draft(uuid, uuid, text, text, text, bigint, uuid, text, uuid, smallint, uuid),
  public.admin_attach_customer_business_logo(uuid, uuid, text),
  public.admin_attach_customer_event_image(uuid, uuid, text),
  public.admin_attach_customer_ad_draft_image(uuid, uuid)
  TO authenticated;

COMMIT;
