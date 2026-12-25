BEGIN;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('ad-images', 'ad-images', true, 716800, ARRAY['image/png', 'image/jpeg'])
ON CONFLICT (id) DO NOTHING;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets
    WHERE id = 'ad-images' AND name = 'ad-images' AND public
      AND file_size_limit = 716800
      AND allowed_mime_types = ARRAY['image/png', 'image/jpeg']::text[]
  ) THEN
    RAISE EXCEPTION 'Existing ad-images bucket configuration is incompatible';
  END IF;
END
$$;

CREATE POLICY ad_images_public_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'ad-images');

CREATE FUNCTION lavairan_private.guard_customer_ad_configuration()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
DECLARE
  v_coverage text;
BEGIN
  IF TG_OP = 'UPDATE' AND
    (NEW.placement_type, NEW.category_id, NEW.ad_size, NEW.rotation_strategy,
      NEW.is_nationwide, NEW.region_id, NEW.state_id)
    IS NOT DISTINCT FROM
    (OLD.placement_type, OLD.category_id, OLD.ad_size, OLD.rotation_strategy,
      OLD.is_nationwide, OLD.region_id, OLD.state_id) THEN
    RETURN NEW;
  END IF;
  IF (session_user = 'postgres' AND current_setting('role') = 'none')
    OR lavairan_private.is_admin() THEN RETURN NEW; END IF;
  IF NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;

  IF NEW.is_nationwide AND NEW.region_id IS NULL AND NEW.state_id IS NULL THEN
    v_coverage := 'nationwide';
  ELSIF NOT NEW.is_nationwide AND NEW.region_id IS NOT NULL AND NEW.state_id IS NULL THEN
    v_coverage := 'regional';
  ELSIF NOT NEW.is_nationwide AND NEW.region_id IS NULL AND NEW.state_id IS NOT NULL THEN
    v_coverage := 'state';
  ELSE
    RAISE EXCEPTION 'Select exactly one advertising coverage area' USING ERRCODE = '23514';
  END IF;
  IF (NEW.placement_type::text = 'category') IS DISTINCT FROM (NEW.category_id IS NOT NULL)
     OR (NEW.category_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.categories c WHERE c.id = NEW.category_id
     )) THEN
    RAISE EXCEPTION 'Category targeting is only available on category pages' USING ERRCODE = '23514';
  END IF;
  IF v_coverage = 'regional' AND NOT EXISTS (
    SELECT 1 FROM public.regional_group_states rgs WHERE rgs.region_id = NEW.region_id
  ) THEN
    RAISE EXCEPTION 'Select a configured region' USING ERRCODE = '23514';
  END IF;
  IF v_coverage = 'state' AND NOT EXISTS (
    SELECT 1 FROM public.states s WHERE s.id = NEW.state_id
  ) THEN
    RAISE EXCEPTION 'Select a configured state' USING ERRCODE = '23514';
  END IF;
  IF NEW.rotation_strategy = 'rotating' AND NEW.rotation_interval_seconds IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'Rotating advertisements must use a ten-second interval' USING ERRCODE = '23514';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.ad_positions pos
    JOIN public.ad_pricing_dimensions d
      ON d.page = pos.page AND d.position_type = pos.position_type
      AND d.ad_size = pos.ad_size AND d.strategy = pos.strategy AND d.coverage = v_coverage
    JOIN public.pricing_plans pp ON pp.id = d.plan_id AND pp.is_purchasable
    JOIN public.product_types pt ON pt.id = pp.product_type_id AND pt.name = 'Advertisement'
    JOIN public.pricing pr ON pr.plan_id = pp.id
      AND pr.valid_from <= now() AND (pr.valid_until IS NULL OR pr.valid_until > now())
    WHERE pos.enabled AND pos.ad_size IS NOT NULL
      AND pos.page = NEW.placement_type::text AND pos.ad_size = NEW.ad_size
      AND pos.strategy = NEW.rotation_strategy
      AND (pos.coverage = 'flexible'
        OR pos.coverage = CASE WHEN v_coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END)
      AND ((pp.billing_model = 'fixed_days' AND d.duration_days = pp.billing_period)
        OR (pp.billing_model = 'calendar_month' AND d.duration_days IS NULL))
  ) THEN
    RAISE EXCEPTION 'No enabled, priced advertising position matches these settings' USING ERRCODE = 'P0003';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER guard_customer_ad_configuration
  BEFORE INSERT OR UPDATE ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_customer_ad_configuration();

CREATE FUNCTION lavairan_private.guard_customer_ad_suspension()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
BEGIN
  IF NOT (session_user = 'postgres' AND current_setting('role') = 'none')
    AND NOT lavairan_private.is_admin()
    AND (NEW.content_status = 'suspended'
      OR (OLD.content_status = 'suspended' AND NEW.content_status IS DISTINCT FROM OLD.content_status)) THEN
    RAISE EXCEPTION 'Only an administrator can suspend or reinstate an advertisement' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER guard_customer_ad_suspension
  BEFORE UPDATE OF content_status ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_customer_ad_suspension();

CREATE FUNCTION lavairan_private.guard_ad_image_reference()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
DECLARE
  v_expected text;
BEGIN
  IF (session_user = 'postgres' AND current_setting('role') = 'none')
    OR lavairan_private.is_admin() THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NEW.image_url IS NOT DISTINCT FROM OLD.image_url THEN
    RETURN NEW;
  END IF;
  IF NEW.image_url IS NULL THEN RETURN NEW; END IF;

  v_expected := 'ad-images/' || NEW.owner_id::text || '/' || NEW.id::text || '/creative';
  IF NEW.image_url IS DISTINCT FROM v_expected OR NOT EXISTS (
    SELECT 1 FROM storage.objects o
    WHERE o.bucket_id = 'ad-images' AND o.name = v_expected
  ) THEN
    RAISE EXCEPTION 'Advertisement images must use a validated owned storage object' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER guard_ad_image_reference
  BEFORE INSERT OR UPDATE OF image_url ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_ad_image_reference();

CREATE FUNCTION lavairan_private.valid_customer_ad_url(p_url text)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE
  v_match text[];
  v_authority text;
  v_host text;
  v_port text;
BEGIN
  IF p_url IS NULL OR char_length(p_url) > 2048 OR p_url ~ '[[:space:]]' THEN
    RETURN false;
  END IF;
  v_match := pg_catalog.regexp_match(p_url, '^https?://([^/?#]+)(?:[/?#].*)?$', 'i');
  IF v_match IS NULL THEN RETURN false; END IF;
  v_authority := v_match[1];
  IF v_authority = '' OR v_authority ~ '@' THEN RETURN false; END IF;

  IF v_authority ~ '^\[[0-9A-Fa-f:.]+\](:[0-9]{1,5})?$' THEN
    v_host := pg_catalog.split_part(v_authority, ']', 1) || ']';
    IF v_authority ~ '\]:[0-9]+$' THEN
      v_port := pg_catalog.regexp_replace(v_authority, '^.*\]:', '');
    END IF;
  ELSE
    IF v_authority !~ '^[A-Za-z0-9.-]+(:[0-9]{1,5})?$' THEN RETURN false; END IF;
    IF v_authority ~ ':' THEN
      v_port := pg_catalog.regexp_replace(v_authority, '^.*:', '');
      v_host := pg_catalog.regexp_replace(v_authority, ':[0-9]+$', '');
    ELSE
      v_host := v_authority;
    END IF;
    IF v_host = '' OR v_host ~ '(^\.|\.$|\.\.|(^|\.)-|-($|\.)|[^A-Za-z0-9.-])' THEN
      RETURN false;
    END IF;
  END IF;
  RETURN v_port IS NULL OR v_port::integer <= 65535;
END
$$;

CREATE FUNCTION lavairan_private.guard_customer_ad_url()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = '' SET row_security = off AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.landing_url IS NOT DISTINCT FROM OLD.landing_url THEN
    RETURN NEW;
  END IF;
  IF NOT (session_user = 'postgres' AND current_setting('role') = 'none')
    AND NOT lavairan_private.is_admin()
    AND NOT lavairan_private.valid_customer_ad_url(NEW.landing_url) THEN
    RAISE EXCEPTION 'A valid HTTP or HTTPS customer website is required' USING ERRCODE = '22023';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER guard_customer_ad_url
  BEFORE INSERT OR UPDATE OF landing_url ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_customer_ad_url();

CREATE FUNCTION public.save_customer_ad(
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
  v_owner uuid := auth.uid();
  v_existing public.advertisements%ROWTYPE;
  v_position public.ad_positions%ROWTYPE;
  v_ad_id uuid;
  v_is_nationwide boolean;
  v_region_id uuid;
  v_state_id smallint;
  v_category_id uuid;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;
  IF p_title IS NULL OR char_length(btrim(p_title)) NOT BETWEEN 1 AND 160
    OR p_content IS NOT NULL AND char_length(p_content) > 5000
    OR NOT lavairan_private.valid_customer_ad_url(p_landing_url) THEN
    RAISE EXCEPTION 'Advertisement text or website URL is invalid' USING ERRCODE = '22023';
  END IF;

  IF p_ad_id IS NOT NULL THEN
    SELECT * INTO v_existing FROM public.advertisements
    WHERE id = p_ad_id AND owner_id = v_owner FOR UPDATE;
    IF NOT FOUND OR v_existing.content_status = 'suspended' THEN
      RAISE EXCEPTION 'Advertisement unavailable' USING ERRCODE = '42501';
    END IF;
    v_ad_id := v_existing.id;
  END IF;

  IF p_position_id IS NULL AND p_plan_id IS NULL AND p_target_coverage IS NULL THEN
    IF p_ad_id IS NULL OR p_region_id IS NOT NULL OR p_state_id IS NOT NULL OR p_category_id IS NOT NULL THEN
      RAISE EXCEPTION 'A configured placement is required for a new advertisement' USING ERRCODE = '22023';
    END IF;
    UPDATE public.advertisements SET
      title = btrim(p_title),
      content = NULLIF(btrim(p_content), ''),
      landing_url = p_landing_url
    WHERE id = v_ad_id AND owner_id = v_owner;
    RETURN v_ad_id;
  END IF;
  IF p_position_id IS NULL OR p_plan_id IS NULL
    OR p_target_coverage NOT IN ('nationwide', 'regional', 'state') THEN
    RAISE EXCEPTION 'A complete configured placement is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_position FROM public.ad_positions
  WHERE id = p_position_id AND enabled AND ad_size IS NOT NULL FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Advertising position is unavailable' USING ERRCODE = 'P0003';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM public.ad_pricing_dimensions d
    JOIN public.pricing_plans pp ON pp.id = d.plan_id AND pp.is_purchasable
    JOIN public.product_types pt ON pt.id = pp.product_type_id AND pt.name = 'Advertisement'
    JOIN public.pricing pr ON pr.plan_id = pp.id
      AND pr.valid_from <= now() AND (pr.valid_until IS NULL OR pr.valid_until > now())
    WHERE d.plan_id = p_plan_id AND d.page = v_position.page
      AND d.position_type = v_position.position_type AND d.ad_size = v_position.ad_size
      AND d.strategy = v_position.strategy AND d.coverage = p_target_coverage
      AND ((pp.billing_model = 'fixed_days' AND d.duration_days = pp.billing_period)
        OR (pp.billing_model = 'calendar_month' AND d.duration_days IS NULL))
      AND (v_position.coverage = 'flexible'
        OR v_position.coverage = CASE WHEN p_target_coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END)
  ) THEN
    RAISE EXCEPTION 'No current price is configured for this placement' USING ERRCODE = 'P0003';
  END IF;

  IF p_target_coverage = 'nationwide' THEN
    IF p_region_id IS NOT NULL OR p_state_id IS NOT NULL THEN
      RAISE EXCEPTION 'Nationwide advertising cannot include a region or state' USING ERRCODE = '22023';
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
    OR (p_category_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.categories c WHERE c.id = p_category_id
    )) THEN
    RAISE EXCEPTION 'Select a category only for category-page advertising' USING ERRCODE = '22023';
  END IF;
  v_category_id := p_category_id;

  IF p_ad_id IS NULL THEN
    INSERT INTO public.advertisements(
      owner_id, title, content, landing_url, placement_type, ad_size, rotation_strategy,
      rotation_interval_seconds, is_nationwide, region_id, state_id, category_id, content_status
    ) VALUES (
      v_owner, btrim(p_title), NULLIF(btrim(p_content), ''), p_landing_url,
      v_position.page::public.ad_placement_type, v_position.ad_size, v_position.strategy,
      CASE WHEN v_position.strategy = 'rotating' THEN 10 ELSE NULL END,
      v_is_nationwide, v_region_id, v_state_id, v_category_id, 'draft'
    ) RETURNING id INTO v_ad_id;
  ELSE
    UPDATE public.advertisements SET
      title = btrim(p_title),
      content = NULLIF(btrim(p_content), ''),
      landing_url = p_landing_url,
      placement_type = v_position.page::public.ad_placement_type,
      ad_size = v_position.ad_size,
      rotation_strategy = v_position.strategy,
      rotation_interval_seconds = CASE WHEN v_position.strategy = 'rotating' THEN 10 ELSE NULL END,
      is_nationwide = v_is_nationwide,
      region_id = v_region_id,
      state_id = v_state_id,
      category_id = v_category_id
    WHERE id = v_ad_id AND owner_id = v_owner;
  END IF;
  RETURN v_ad_id;
END
$$;

CREATE FUNCTION public.set_customer_ad_status(p_ad_id uuid, p_status public.content_status)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_owner uuid := auth.uid();
  v_ad public.advertisements%ROWTYPE;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;
  IF p_status NOT IN ('draft', 'published') THEN
    RAISE EXCEPTION 'Invalid customer advertisement status' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_ad FROM public.advertisements
  WHERE id = p_ad_id AND owner_id = v_owner FOR UPDATE;
  IF NOT FOUND OR v_ad.content_status = 'suspended' THEN
    RAISE EXCEPTION 'Advertisement unavailable' USING ERRCODE = '42501';
  END IF;
  IF p_status = 'published' AND NOT lavairan_private.ad_currently_paid(v_ad.id, v_owner) THEN
    RAISE EXCEPTION 'An active verified payment is required before publication' USING ERRCODE = '42501';
  END IF;
  UPDATE public.advertisements SET
    content_status = p_status,
    published_at = CASE WHEN p_status = 'published' THEN COALESCE(published_at, now()) ELSE NULL END
  WHERE id = v_ad.id;
  RETURN v_ad.id;
END
$$;

CREATE FUNCTION public.attach_customer_ad_image(p_ad_id uuid)
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_owner uuid := auth.uid();
  v_path text;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.advertisements
  WHERE id = p_ad_id AND owner_id = v_owner AND content_status <> 'suspended' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Advertisement unavailable' USING ERRCODE = '42501';
  END IF;
  v_path := 'ad-images/' || v_owner::text || '/' || p_ad_id::text || '/creative';
  IF NOT EXISTS (
    SELECT 1 FROM storage.objects o
    WHERE o.bucket_id = 'ad-images' AND o.name = v_path
      AND o.metadata->>'mimetype' IN ('image/png', 'image/jpeg')
      AND (o.metadata->>'size') ~ '^[0-9]+$'
      AND (o.metadata->>'size')::bigint <= 716800
  ) THEN
    RAISE EXCEPTION 'A validated advertisement image upload is required' USING ERRCODE = '42501';
  END IF;
  UPDATE public.advertisements SET image_url = v_path
  WHERE id = p_ad_id AND owner_id = v_owner;
  RETURN v_path;
END
$$;

CREATE FUNCTION public.get_customer_ad_annual_price(p_plan_id uuid)
RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_owner uuid := auth.uid();
  v_monthly_price integer;
  v_discount integer;
  v_annual_price integer;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer session required' USING ERRCODE = '42501';
  END IF;
  SELECT pr.price_cents INTO v_monthly_price
  FROM public.pricing_plans pp
  JOIN public.product_types pt ON pt.id = pp.product_type_id AND pt.name = 'Advertisement'
  JOIN public.pricing pr ON pr.plan_id = pp.id
  WHERE pp.id = p_plan_id AND pp.billing_model = 'calendar_month'
    AND pp.is_purchasable AND pr.valid_from <= now()
    AND (pr.valid_until IS NULL OR pr.valid_until > now())
  ORDER BY pr.valid_from DESC, pr.created_at DESC, pr.id DESC
  LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No current monthly advertisement price is configured' USING ERRCODE = 'P0003';
  END IF;
  SELECT discount_basis_points INTO v_discount
  FROM public.ad_annual_discount WHERE singleton;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT quote.price_cents INTO v_annual_price
  FROM lavairan_private.calendar_subscription_quote(now(), v_monthly_price, 'annual', v_discount) quote;
  RETURN v_annual_price;
END
$$;

REVOKE ALL ON FUNCTION lavairan_private.guard_customer_ad_configuration(),
  lavairan_private.guard_customer_ad_suspension(),
  lavairan_private.guard_ad_image_reference(),
  lavairan_private.guard_customer_ad_url()
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION lavairan_private.valid_customer_ad_url(text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.save_customer_ad(
  uuid, text, text, text, bigint, uuid, text, uuid, smallint, uuid
) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.save_customer_ad(
  uuid, text, text, text, bigint, uuid, text, uuid, smallint, uuid
) TO authenticated;
REVOKE ALL ON FUNCTION public.set_customer_ad_status(uuid, public.content_status)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.set_customer_ad_status(uuid, public.content_status) TO authenticated;
REVOKE ALL ON FUNCTION public.attach_customer_ad_image(uuid)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.attach_customer_ad_image(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.get_customer_ad_annual_price(uuid)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.get_customer_ad_annual_price(uuid) TO authenticated;

COMMIT;
