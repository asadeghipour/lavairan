BEGIN;

CREATE TABLE public.ad_size_requirements (
  ad_size public.ad_size PRIMARY KEY,
  width_px integer NOT NULL CHECK (width_px BETWEEN 1 AND 4096),
  height_px integer NOT NULL CHECK (height_px BETWEEN 1 AND 4096),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  CHECK (width_px::bigint * height_px::bigint <= 12000000)
);

ALTER TABLE public.ad_size_requirements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ad_size_requirements FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.ad_size_requirements TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.ad_pricing_dimensions, public.pricing_plans,
  public.pricing, public.ad_annual_discount FROM authenticated;
REVOKE UPDATE (ad_size, enabled) ON public.ad_positions FROM authenticated;
CREATE POLICY ad_size_requirements_customer_read ON public.ad_size_requirements
  FOR SELECT TO authenticated
  USING (public.customer_session_ready() OR public.get_current_admin() IS NOT NULL);

CREATE FUNCTION public.admin_set_ad_size_requirement(
  p_ad_size public.ad_size,
  p_width_px integer,
  p_height_px integer,
  p_reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_old public.ad_size_requirements%ROWTYPE;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_ad_size IS NULL OR p_width_px NOT BETWEEN 1 AND 4096
    OR p_height_px NOT BETWEEN 1 AND 4096
    OR p_width_px::bigint * p_height_px::bigint > 12000000
    OR NULLIF(btrim(p_reason), '') IS NULL OR char_length(p_reason) > 500 THEN
    RAISE EXCEPTION 'Valid image dimensions and an audit reason are required' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('ad-size:' || p_ad_size::text, 0)
  );
  SELECT * INTO v_old FROM public.ad_size_requirements WHERE ad_size = p_ad_size FOR UPDATE;
  IF FOUND AND (v_old.width_px, v_old.height_px) IS DISTINCT FROM (p_width_px, p_height_px)
    AND EXISTS (
      SELECT 1
      FROM public.ad_reservations r
      JOIN public.ad_positions pos ON pos.id = r.position_id
      WHERE pos.ad_size = p_ad_size
        AND r.expires_at > clock_timestamp()
        AND (r.status = 'confirmed'
          OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
    ) THEN
    RAISE EXCEPTION 'Image dimensions cannot change while this size has active reservations'
      USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.ad_size_requirements(ad_size, width_px, height_px, updated_by)
  VALUES (p_ad_size, p_width_px, p_height_px, v_admin)
  ON CONFLICT (ad_size) DO UPDATE SET
    width_px = EXCLUDED.width_px,
    height_px = EXCLUDED.height_px,
    updated_at = clock_timestamp(),
    updated_by = EXCLUDED.updated_by;

  IF NOT FOUND OR (v_old.width_px, v_old.height_px) IS DISTINCT FROM (p_width_px, p_height_px) THEN
    INSERT INTO public.audit_logs(
      admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
    ) VALUES (
      v_admin, v_admin, 'configure_ad_image_dimensions', 'ad_size', NULL, p_reason,
      jsonb_build_object(
        'ad_size', p_ad_size,
        'previous_width_px', v_old.width_px,
        'previous_height_px', v_old.height_px,
        'width_px', p_width_px,
        'height_px', p_height_px
      )
    );
  END IF;
END
$$;

CREATE FUNCTION public.admin_configure_ad_position(
  p_position_id bigint,
  p_enabled boolean,
  p_ad_size public.ad_size,
  p_reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_position public.ad_positions%ROWTYPE;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_position_id IS NULL OR p_enabled IS NULL
    OR NULLIF(btrim(p_reason), '') IS NULL OR char_length(p_reason) > 500 THEN
    RAISE EXCEPTION 'Position settings and an audit reason are required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_position
  FROM public.ad_positions WHERE id = p_position_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Advertising position not found' USING ERRCODE = 'P0002'; END IF;

  IF p_enabled AND (p_ad_size IS NULL
    OR NOT EXISTS (SELECT 1 FROM public.ad_size_requirements req WHERE req.ad_size = p_ad_size)) THEN
    RAISE EXCEPTION 'Configure required image dimensions before enabling this position'
      USING ERRCODE = 'P0003';
  END IF;
  IF p_enabled AND NOT EXISTS (
    SELECT 1
    FROM public.ad_pricing_dimensions d
    JOIN public.pricing_plans pp ON pp.id = d.plan_id
    JOIN public.pricing pr ON pr.plan_id = pp.id
    JOIN public.product_types pt ON pt.id = pp.product_type_id
    WHERE d.page = v_position.page AND d.position_type = v_position.position_type
      AND d.ad_size = p_ad_size AND d.strategy = v_position.strategy
      AND d.coverage IN ('nationwide', 'regional', 'state')
      AND pp.is_purchasable AND pt.name = 'Advertisement'
      AND pr.valid_from <= clock_timestamp()
      AND (pr.valid_until IS NULL OR pr.valid_until > clock_timestamp())
      AND ((v_position.coverage = 'flexible')
        OR (v_position.coverage = 'nationwide' AND d.coverage = 'nationwide')
        OR (v_position.coverage = 'regional' AND d.coverage IN ('regional', 'state')))
  ) THEN
    RAISE EXCEPTION 'Configure a current advertisement price before enabling this position'
      USING ERRCODE = 'P0003';
  END IF;
  IF NOT p_enabled AND v_position.enabled AND EXISTS (
    SELECT 1 FROM public.ad_reservations r
    WHERE r.position_id = v_position.id
      AND r.expires_at > clock_timestamp()
      AND (r.status = 'confirmed'
        OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
  ) THEN
    RAISE EXCEPTION 'This position has active or reserved placements; disable it after they expire'
      USING ERRCODE = '23514';
  END IF;

  UPDATE public.ad_positions SET ad_size = p_ad_size, enabled = p_enabled
  WHERE id = p_position_id;

  IF (v_position.ad_size, v_position.enabled) IS DISTINCT FROM (p_ad_size, p_enabled) THEN
    INSERT INTO public.audit_logs(
      admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
    ) VALUES (
      v_admin, v_admin, 'configure_ad_position', 'ad_position', NULL, p_reason,
      jsonb_build_object(
        'position_id', p_position_id,
        'page', v_position.page,
        'position_type', v_position.position_type,
        'position_number', v_position.position_number,
        'previous_ad_size', v_position.ad_size,
        'ad_size', p_ad_size,
        'previous_enabled', v_position.enabled,
        'enabled', p_enabled
      )
    );
  END IF;
END
$$;

CREATE FUNCTION public.admin_set_advertising_monthly_price(
  p_page text,
  p_position_type text,
  p_ad_size public.ad_size,
  p_coverage text,
  p_strategy public.ad_rotation_strategy,
  p_price_cents integer,
  p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_product_type uuid;
  v_plan_id uuid;
  v_price_id uuid;
  v_old_price integer;
  v_was_purchasable boolean;
  v_now timestamptz := clock_timestamp();
  v_plan_name text;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_page IS NULL OR p_position_type IS NULL OR p_coverage IS NULL
    OR p_page NOT IN ('homepage', 'directory', 'category', 'events')
    OR p_position_type NOT IN ('top_banner', 'left_sidebar', 'right_sidebar')
    OR p_ad_size IS NULL OR p_coverage NOT IN ('nationwide', 'regional', 'state')
    OR p_strategy IS NULL OR p_price_cents IS NULL OR p_price_cents <= 0
    OR NULLIF(btrim(p_reason), '') IS NULL OR char_length(p_reason) > 500 THEN
    RAISE EXCEPTION 'Valid monthly price configuration and an audit reason are required'
      USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.ad_positions pos
    WHERE pos.page = p_page AND pos.position_type = p_position_type
      AND pos.ad_size = p_ad_size AND pos.strategy = p_strategy
      AND ((pos.coverage = 'flexible')
        OR (pos.coverage = 'nationwide' AND p_coverage = 'nationwide')
        OR (pos.coverage = 'regional' AND p_coverage IN ('regional', 'state')))
  ) THEN
    RAISE EXCEPTION 'No inventory position matches this price configuration'
      USING ERRCODE = 'P0003';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    'ad-price:' || p_page || ':' || p_position_type || ':' || p_ad_size::text
      || ':' || p_coverage || ':' || p_strategy::text, 0
  ));
  SELECT d.plan_id INTO v_plan_id
  FROM public.ad_pricing_dimensions d
  WHERE d.page = p_page AND d.position_type = p_position_type
    AND d.ad_size = p_ad_size AND d.coverage = p_coverage
    AND d.strategy = p_strategy AND d.duration_days IS NULL
  FOR UPDATE;

  IF v_plan_id IS NULL THEN
    SELECT id INTO v_product_type FROM public.product_types WHERE name = 'Advertisement';
    IF v_product_type IS NULL THEN
      RAISE EXCEPTION 'Advertisement product type is not configured' USING ERRCODE = 'P0003';
    END IF;
    v_plan_name := 'Calendar advertisement: ' || p_page || ' / ' || p_position_type
      || ' / ' || p_ad_size::text || ' / ' || p_coverage || ' / ' || p_strategy::text;
    INSERT INTO public.pricing_plans(name, product_type_id, billing_period, billing_model, is_purchasable)
      VALUES (v_plan_name, v_product_type, NULL, 'calendar_month', true)
      RETURNING id INTO v_plan_id;
    INSERT INTO public.ad_pricing_dimensions(
      plan_id, duration_days, page, position_type, ad_size, coverage, strategy
    ) VALUES (v_plan_id, NULL, p_page, p_position_type, p_ad_size, p_coverage, p_strategy);
  ELSE
    SELECT is_purchasable INTO v_was_purchasable
    FROM public.pricing_plans WHERE id = v_plan_id
      AND billing_model = 'calendar_month' AND billing_period IS NULL FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Existing price configuration is not a monthly plan'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  SELECT pr.id, pr.price_cents INTO v_price_id, v_old_price
  FROM public.pricing pr
  WHERE pr.plan_id = v_plan_id AND pr.valid_from <= v_now
    AND (pr.valid_until IS NULL OR pr.valid_until > v_now)
  ORDER BY pr.valid_from DESC, pr.created_at DESC, pr.id DESC
  LIMIT 1 FOR UPDATE;

  IF v_price_id IS NULL AND EXISTS (
    SELECT 1 FROM public.pricing WHERE plan_id = v_plan_id AND valid_from > v_now
  ) THEN
    RAISE EXCEPTION 'A future price version is already scheduled for this placement'
      USING ERRCODE = '23514';
  END IF;

  IF v_price_id IS NOT NULL AND v_old_price = p_price_cents THEN
    UPDATE public.pricing_plans SET is_purchasable = true WHERE id = v_plan_id;
    IF NOT v_was_purchasable THEN
      INSERT INTO public.audit_logs(
        admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
      ) VALUES (
        v_admin, v_admin, 'enable_advertising_price_plan', 'advertising_price', v_plan_id, p_reason,
        jsonb_build_object('price_cents', p_price_cents)
      );
    END IF;
    RETURN v_plan_id;
  END IF;
  IF v_price_id IS NOT NULL THEN
    UPDATE public.pricing SET valid_until = v_now WHERE id = v_price_id;
  END IF;
  INSERT INTO public.pricing(plan_id, price_cents, valid_from)
    VALUES (v_plan_id, p_price_cents, v_now);
  UPDATE public.pricing_plans SET is_purchasable = true WHERE id = v_plan_id;

  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'configure_advertising_monthly_price', 'advertising_price', v_plan_id, p_reason,
    jsonb_build_object(
      'page', p_page,
      'position_type', p_position_type,
      'ad_size', p_ad_size,
      'coverage', p_coverage,
      'strategy', p_strategy,
      'previous_price_cents', v_old_price,
      'price_cents', p_price_cents,
      'effective_at', v_now
    )
  );
  RETURN v_plan_id;
END
$$;

CREATE FUNCTION public.admin_set_advertising_annual_discount(
  p_discount_basis_points integer,
  p_reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_old_discount integer;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_discount_basis_points NOT BETWEEN 0 AND 9999
    OR NULLIF(btrim(p_reason), '') IS NULL OR char_length(p_reason) > 500 THEN
    RAISE EXCEPTION 'Annual discount and an audit reason are required' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('ad-annual-discount', 0)
  );
  PERFORM 1 FROM public.ad_annual_discount WHERE singleton FOR UPDATE;
  SELECT discount_basis_points INTO v_old_discount
  FROM public.ad_annual_discount WHERE singleton;
  IF v_old_discount IS NOT DISTINCT FROM p_discount_basis_points THEN RETURN; END IF;

  INSERT INTO public.ad_annual_discount(singleton, discount_basis_points)
    VALUES (true, p_discount_basis_points)
  ON CONFLICT (singleton) DO UPDATE SET discount_basis_points = EXCLUDED.discount_basis_points;

  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'configure_advertising_annual_discount', 'advertising_pricing', NULL, p_reason,
    jsonb_build_object(
      'previous_discount_basis_points', v_old_discount,
      'discount_basis_points', p_discount_basis_points,
      'existing_recurring_subscriptions_may_require_new_consent', true
    )
  );
END
$$;

REVOKE ALL ON FUNCTION public.admin_set_ad_size_requirement(public.ad_size, integer, integer, text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_configure_ad_position(bigint, boolean, public.ad_size, text)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_set_advertising_monthly_price(
  text, text, public.ad_size, text, public.ad_rotation_strategy, integer, text
) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.admin_set_advertising_annual_discount(integer, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_set_ad_size_requirement(public.ad_size, integer, integer, text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_configure_ad_position(bigint, boolean, public.ad_size, text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_advertising_monthly_price(
  text, text, public.ad_size, text, public.ad_rotation_strategy, integer, text
) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_advertising_annual_discount(integer, text)
  TO authenticated;

COMMIT;
