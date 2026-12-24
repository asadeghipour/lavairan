-- Add homepage inventory and event metadata without changing existing reservations.
BEGIN;

ALTER TABLE public.ad_positions DROP CONSTRAINT ad_positions_coverage_check;
ALTER TABLE public.ad_positions ADD CONSTRAINT ad_positions_coverage_check
  CHECK (coverage IN ('nationwide', 'regional', 'flexible'));

-- Widen the existing nationwide positions without moving or changing reservations.
UPDATE public.ad_positions SET coverage = 'flexible'
WHERE page = 'homepage' AND coverage = 'nationwide';

INSERT INTO public.ad_positions (page, position_type, position_number, coverage, strategy)
VALUES ('homepage', 'left_sidebar', 5, 'flexible', 'fixed'),
       ('homepage', 'right_sidebar', 5, 'regional', 'fixed');

ALTER TABLE public.ad_positions ADD CONSTRAINT homepage_position_coverage_check CHECK (
  page <> 'homepage'
  OR (position_type = 'top_banner' AND position_number IN (1, 3) AND coverage = 'flexible')
  OR (position_type = 'top_banner' AND position_number IN (2, 4) AND coverage = 'regional')
  OR (position_type = 'left_sidebar' AND position_number IN (1, 2, 5) AND coverage = 'flexible')
  OR (position_type = 'left_sidebar' AND position_number IN (3, 4) AND coverage = 'regional')
  OR (position_type = 'right_sidebar' AND position_number IN (1, 2) AND coverage = 'flexible')
  OR (position_type = 'right_sidebar' AND position_number IN (3, 4, 5) AND coverage = 'regional')
);

-- Nationwide and regional coverage are mutually exclusive across all rotation lanes.
CREATE FUNCTION lavairan_private.ad_capacity_conflicts(
  coverage_a text, states_a smallint[], lane_a integer,
  coverage_b text, states_b smallint[], lane_b integer
)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = '' AS $$
  SELECT ((coverage_a = 'nationwide') <> (coverage_b = 'nationwide'))
    OR (lane_a = lane_b AND (coverage_a = 'nationwide' OR states_a && states_b))
$$;
REVOKE ALL ON FUNCTION lavairan_private.ad_capacity_conflicts(text, smallint[], integer, text, smallint[], integer)
  FROM PUBLIC, anon, authenticated, service_role;

DO $$
BEGIN
  IF (SELECT count(*) FROM public.ad_positions WHERE page = 'homepage' AND coverage = 'flexible') <> 7
    OR (SELECT count(*) FROM public.ad_positions WHERE page = 'homepage' AND coverage = 'regional') <> 7 THEN
    RAISE EXCEPTION 'Homepage inventory must contain seven flexible and seven regional positions';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.ad_reservations r JOIN public.ad_positions p ON p.id = r.position_id
    WHERE p.page = 'homepage' AND p.coverage = 'regional' AND r.coverage = 'nationwide'
      AND r.expires_at > now()
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
  ) OR EXISTS (
    SELECT 1 FROM public.ad_reservations r
    JOIN public.ad_positions p ON p.id = r.position_id
    JOIN public.ad_reservations other ON other.position_id = r.position_id AND other.id > r.id
      AND other.category_id IS NOT DISTINCT FROM r.category_id
      AND other.starts_at < r.expires_at AND other.expires_at > r.starts_at
      AND lavairan_private.ad_capacity_conflicts(r.coverage, r.covered_states, r.lane,
        other.coverage, other.covered_states, other.lane)
    WHERE p.page = 'homepage' AND r.expires_at > now() AND other.expires_at > now()
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
      AND (other.status = 'confirmed' OR (other.status = 'held' AND other.hold_expires_at > clock_timestamp()))
  ) THEN
    RAISE EXCEPTION 'Existing homepage reservations require reconciliation before inventory changes';
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION lavairan_private.guard_ad_position()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF (NEW.ad_size, NEW.page, NEW.position_type, NEW.position_number, NEW.coverage, NEW.strategy)
      IS DISTINCT FROM (OLD.ad_size, OLD.page, OLD.position_type, OLD.position_number, OLD.coverage, OLD.strategy)
    AND EXISTS (
      SELECT 1 FROM public.ad_reservations r WHERE r.position_id = OLD.id
        AND r.expires_at > now()
        AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
    ) THEN
    RAISE EXCEPTION 'Reserved position dimensions cannot change' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;

ALTER TABLE public.events
  ADD COLUMN ticket_url text,
  ADD COLUMN sold_out boolean NOT NULL DEFAULT false,
  ADD COLUMN event_timezone text NOT NULL DEFAULT 'America/New_York',
  ADD CONSTRAINT events_ticket_url_check CHECK
    (ticket_url IS NULL OR (ticket_url ~* '^https?://[^/[:space:]]+' AND ticket_url !~ '[[:space:]]'));

ALTER TABLE public.events ADD COLUMN ends_at timestamptz GENERATED ALWAYS AS (
  (COALESCE(end_date, start_date) + COALESCE(end_time, '24:00:00'::time)) AT TIME ZONE event_timezone
) STORED;

CREATE FUNCTION lavairan_private.validate_event_timezone()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name = NEW.event_timezone) THEN
    RAISE EXCEPTION 'Invalid event time zone' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION lavairan_private.validate_event_timezone() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER validate_event_timezone BEFORE INSERT OR UPDATE OF event_timezone ON public.events
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.validate_event_timezone();

-- This private metadata is not a payment entitlement and enables no video playback.
CREATE TABLE public.event_video_preparations (
  event_id uuid PRIMARY KEY REFERENCES public.events(id) ON DELETE CASCADE,
  object_key text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.event_video_preparations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.event_video_preparations FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.event_video_preparations TO service_role;

UPDATE public.categories SET name = 'Medical Billing & RCM'
  WHERE slug = 'medical-billing-services';


CREATE OR REPLACE FUNCTION public.reserve_ad_position(p_ad_id uuid, p_plan_id uuid, p_position_type text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  a public.advertisements%ROWTYPE;
  d public.ad_pricing_dimensions%ROWTYPE;
  pos public.ad_positions%ROWTYPE;
  rate public.pricing%ROWTYPE;
  v_owner uuid := auth.uid();
  v_states smallint[];
  v_coverage text;
  v_category uuid;
  v_lane integer;
  v_start timestamptz := now();
  v_end timestamptz;
  v_hold integer;
  v_purchase uuid;
  v_reservation uuid;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising reservations require read committed isolation' USING ERRCODE = '25001';
  END IF;
  SELECT * INTO a FROM public.advertisements WHERE id = p_ad_id FOR UPDATE;
  IF NOT FOUND OR a.owner_id IS DISTINCT FROM v_owner OR a.content_status = 'suspended' THEN
    RAISE EXCEPTION 'Advertisement unavailable' USING ERRCODE = '42501';
  END IF;
  IF a.landing_url IS NULL OR a.landing_url !~* '^https?://[^/[:space:]]+'
    OR a.landing_url ~ '[[:space:]]' THEN
    RAISE EXCEPTION 'A direct customer website URL is required' USING ERRCODE = '23514';
  END IF;
  IF a.rotation_strategy = 'rotating' AND a.rotation_interval_seconds IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'Rotating advertisements must use a ten-second interval' USING ERRCODE = '23514';
  END IF;
  IF a.placement_type::text = 'category' THEN
    IF a.category_id IS NULL THEN RAISE EXCEPTION 'Category required' USING ERRCODE = '23514'; END IF;
    v_category := a.category_id;
  ELSIF a.category_id IS NOT NULL THEN
    RAISE EXCEPTION 'Category is only supported on category pages' USING ERRCODE = '23514';
  END IF;
  IF a.is_nationwide AND a.region_id IS NULL AND a.state_id IS NULL THEN
    v_coverage := 'nationwide';
  ELSIF NOT a.is_nationwide AND a.region_id IS NOT NULL AND a.state_id IS NULL THEN
    v_coverage := 'regional';
    SELECT array_agg(DISTINCT rgs.state_id ORDER BY rgs.state_id) INTO v_states
      FROM public.regional_group_states rgs WHERE rgs.region_id = a.region_id;
    IF COALESCE(cardinality(v_states), 0) = 0 THEN
      RAISE EXCEPTION 'Region has no states' USING ERRCODE = '23514';
    END IF;
  ELSIF NOT a.is_nationwide AND a.region_id IS NULL AND a.state_id IS NOT NULL THEN
    v_coverage := 'state';
    v_states := ARRAY[a.state_id];
  ELSE
    RAISE EXCEPTION 'Select exactly one geographic coverage' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ad_reservations r WHERE r.ad_id = a.id
      AND r.expires_at > v_start
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))) THEN
    RAISE EXCEPTION 'Advertisement already has an active reservation' USING ERRCODE = '23505';
  END IF;
  SELECT * INTO d FROM public.ad_pricing_dimensions
    WHERE plan_id = p_plan_id AND page = a.placement_type::text
      AND position_type = p_position_type AND ad_size = a.ad_size
      AND coverage = v_coverage AND strategy = a.rotation_strategy;
  IF NOT FOUND OR NOT EXISTS (
    SELECT 1 FROM public.pricing_plans pp JOIN public.product_types pt ON pt.id = pp.product_type_id
      WHERE pp.id = p_plan_id AND pp.is_purchasable AND pt.name = 'Advertisement'
  ) THEN
    RAISE EXCEPTION 'No purchasable plan matches the advertisement' USING ERRCODE = 'P0003';
  END IF;
  SELECT * INTO rate FROM public.pricing
    WHERE plan_id = p_plan_id AND valid_from <= v_start AND (valid_until IS NULL OR valid_until > v_start)
    ORDER BY valid_from DESC, created_at DESC, id DESC LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'No current price configured' USING ERRCODE = 'P0003'; END IF;
  SELECT hold_seconds INTO STRICT v_hold FROM public.ad_checkout_settings WHERE singleton;
  IF clock_timestamp() - v_start > make_interval(secs => v_hold) THEN
    RAISE EXCEPTION 'Transaction is too old to create a reservation' USING ERRCODE = 'P0003';
  END IF;
  v_end := v_start + d.duration_days * interval '24 hours';

  -- Legacy positions lack a reliable physical mapping, so block the whole affected page.
  IF EXISTS (
    SELECT 1 FROM public.ad_purchases p JOIN public.advertisements old_ad ON old_ad.id = p.ad_id
    WHERE NOT p.inventory_managed AND p.expires_at > v_start
      AND (old_ad.placement_type::text = a.placement_type::text
        OR (old_ad.placement_type::text = 'directory' AND a.placement_type::text = 'category'))
  ) OR EXISTS (
    SELECT 1 FROM public.ad_slots s WHERE s.current_ad_id IS NOT NULL
      AND (s.placement_type::text = a.placement_type::text
        OR (s.placement_type::text = 'directory' AND a.placement_type::text = 'category'))
  ) THEN
    RAISE EXCEPTION 'Legacy advertising inventory requires reconciliation' USING ERRCODE = 'P0003';
  END IF;

  FOR pos IN SELECT * FROM public.ad_positions
    WHERE page = a.placement_type::text AND position_type = p_position_type
      AND ad_size = a.ad_size AND strategy = a.rotation_strategy AND enabled
      AND (coverage = CASE WHEN v_coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END OR coverage = 'flexible')
    ORDER BY id FOR UPDATE
  LOOP
    IF clock_timestamp() - v_start > make_interval(secs => v_hold) THEN
      RAISE EXCEPTION 'Reservation request expired while waiting for capacity' USING ERRCODE = 'P0003';
    END IF;
    FOR v_lane IN 1..(CASE WHEN pos.strategy = 'fixed' THEN 1 ELSE 3 END) LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.ad_reservations r
        WHERE r.position_id = pos.id AND r.category_id IS NOT DISTINCT FROM v_category
          AND r.starts_at < v_end AND r.expires_at > v_start
          AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
          AND lavairan_private.ad_capacity_conflicts(v_coverage, v_states, v_lane,
            r.coverage, r.covered_states, r.lane)
      ) THEN
        INSERT INTO public.ad_purchases(ad_id, owner_id, plan_id, price_cents_paid, quantity, starts_at, expires_at, inventory_managed)
          VALUES (a.id, v_owner, p_plan_id, rate.price_cents, 1, v_start, v_end, true)
          RETURNING id INTO v_purchase;
        INSERT INTO public.ad_reservations(purchase_id, ad_id, owner_id, position_id, category_id,
          region_id, state_id, covered_states, lane, starts_at, expires_at, hold_expires_at,
          pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size, coverage, strategy)
        VALUES (v_purchase, a.id, v_owner, pos.id, v_category, a.region_id, a.state_id, v_states,
          v_lane, v_start, v_end, clock_timestamp() + make_interval(secs => v_hold), rate.id, p_plan_id, rate.price_cents,
          d.duration_days, d.page, d.position_type, d.ad_size, v_coverage, d.strategy)
        RETURNING id INTO v_reservation;
        RETURN v_reservation;
      END IF;
    END LOOP;
  END LOOP;
  RAISE EXCEPTION 'No advertising capacity available' USING ERRCODE = 'P0003';
END
$$;

CREATE OR REPLACE FUNCTION public.start_calendar_ad_subscription(
  p_ad_id uuid, p_plan_id uuid, p_position_type text, p_cadence text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  a public.advertisements%ROWTYPE;
  d public.ad_pricing_dimensions%ROWTYPE;
  pos public.ad_positions%ROWTYPE;
  rate public.pricing%ROWTYPE;
  quote record;
  v_owner uuid := auth.uid();
  v_states smallint[];
  v_coverage text;
  v_category uuid;
  v_lane integer;
  v_start timestamptz := clock_timestamp();
  v_hold integer;
  v_discount integer;
  v_purchase uuid;
  v_subscription uuid;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising reservations require read committed isolation' USING ERRCODE = '25001';
  END IF;
  IF p_cadence IS NULL OR p_cadence NOT IN ('monthly', 'annual') THEN
    RAISE EXCEPTION 'Invalid subscription cadence' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO a FROM public.advertisements WHERE id = p_ad_id FOR UPDATE;
  IF NOT FOUND OR a.owner_id IS DISTINCT FROM v_owner OR a.content_status = 'suspended'
    OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Advertisement unavailable' USING ERRCODE = '42501';
  END IF;
  IF a.landing_url IS NULL OR a.landing_url !~* '^https?://[^/[:space:]]+'
    OR a.landing_url ~ '[[:space:]]' THEN
    RAISE EXCEPTION 'A direct customer website URL is required' USING ERRCODE = '23514';
  END IF;
  IF a.rotation_strategy = 'rotating' AND a.rotation_interval_seconds IS DISTINCT FROM 10 THEN
    RAISE EXCEPTION 'Rotating advertisements must use a ten-second interval' USING ERRCODE = '23514';
  END IF;
  IF a.placement_type::text = 'category' THEN
    IF a.category_id IS NULL THEN RAISE EXCEPTION 'Category required' USING ERRCODE = '23514'; END IF;
    v_category := a.category_id;
  ELSIF a.category_id IS NOT NULL THEN
    RAISE EXCEPTION 'Category is only supported on category pages' USING ERRCODE = '23514';
  END IF;
  IF a.is_nationwide AND a.region_id IS NULL AND a.state_id IS NULL THEN
    v_coverage := 'nationwide';
  ELSIF NOT a.is_nationwide AND a.region_id IS NOT NULL AND a.state_id IS NULL THEN
    v_coverage := 'regional';
    SELECT array_agg(DISTINCT rgs.state_id ORDER BY rgs.state_id) INTO v_states
      FROM public.regional_group_states rgs WHERE rgs.region_id = a.region_id;
    IF COALESCE(cardinality(v_states), 0) = 0 THEN
      RAISE EXCEPTION 'Region has no states' USING ERRCODE = '23514';
    END IF;
  ELSIF NOT a.is_nationwide AND a.region_id IS NULL AND a.state_id IS NOT NULL THEN
    v_coverage := 'state';
    v_states := ARRAY[a.state_id];
  ELSE
    RAISE EXCEPTION 'Select exactly one geographic coverage' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ad_reservations r WHERE r.ad_id = a.id
      AND r.expires_at > v_start
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))) THEN
    RAISE EXCEPTION 'Advertisement already has an active reservation' USING ERRCODE = '23505';
  END IF;
  SELECT d0.* INTO d FROM public.ad_pricing_dimensions d0
    JOIN public.pricing_plans pp ON pp.id = d0.plan_id
    WHERE d0.plan_id = p_plan_id AND pp.billing_model = 'calendar_month' AND pp.is_purchasable
      AND d0.duration_days IS NULL AND d0.page = a.placement_type::text
      AND d0.position_type = p_position_type AND d0.ad_size = a.ad_size
      AND d0.coverage = v_coverage AND d0.strategy = a.rotation_strategy;
  IF NOT FOUND THEN RAISE EXCEPTION 'No matching calendar plan' USING ERRCODE = 'P0003'; END IF;
  SELECT * INTO rate FROM public.pricing
    WHERE plan_id = p_plan_id AND valid_from <= v_start AND (valid_until IS NULL OR valid_until > v_start)
    ORDER BY valid_from DESC, created_at DESC, id DESC LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'No current price configured' USING ERRCODE = 'P0003'; END IF;
  IF p_cadence = 'annual' THEN
    SELECT discount_basis_points INTO v_discount FROM public.ad_annual_discount WHERE singleton FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Annual discount is not configured' USING ERRCODE = 'P0003'; END IF;
  END IF;
  SELECT * INTO quote FROM lavairan_private.calendar_subscription_quote(v_start, rate.price_cents, p_cadence, v_discount);
  SELECT hold_seconds INTO STRICT v_hold FROM public.ad_checkout_settings WHERE singleton;
  IF EXISTS (
    SELECT 1 FROM public.ad_purchases p JOIN public.advertisements old_ad ON old_ad.id = p.ad_id
    WHERE NOT p.inventory_managed AND p.expires_at > v_start
      AND (old_ad.placement_type::text = a.placement_type::text
        OR (old_ad.placement_type::text = 'directory' AND a.placement_type::text = 'category'))
  ) OR EXISTS (
    SELECT 1 FROM public.ad_slots s WHERE s.current_ad_id IS NOT NULL
      AND (s.placement_type::text = a.placement_type::text
        OR (s.placement_type::text = 'directory' AND a.placement_type::text = 'category'))
  ) THEN
    RAISE EXCEPTION 'Legacy advertising inventory requires reconciliation' USING ERRCODE = 'P0003';
  END IF;
  FOR pos IN SELECT * FROM public.ad_positions
    WHERE page = a.placement_type::text AND position_type = p_position_type
      AND ad_size = a.ad_size AND strategy = a.rotation_strategy AND enabled
      AND (coverage = CASE WHEN v_coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END OR coverage = 'flexible')
    ORDER BY id FOR UPDATE
  LOOP
    IF clock_timestamp() - v_start > make_interval(secs => v_hold) THEN
      RAISE EXCEPTION 'Reservation request expired while waiting for capacity' USING ERRCODE = 'P0003';
    END IF;
    FOR v_lane IN 1..(CASE WHEN pos.strategy = 'fixed' THEN 1 ELSE 3 END) LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.ad_reservations r
        WHERE r.position_id = pos.id AND r.category_id IS NOT DISTINCT FROM v_category
          AND r.starts_at < quote.expires_at AND r.expires_at > quote.starts_at
          AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
          AND lavairan_private.ad_capacity_conflicts(v_coverage, v_states, v_lane,
            r.coverage, r.covered_states, r.lane)
      ) THEN
        INSERT INTO public.ad_subscriptions(ad_id, owner_id, plan_id, cadence)
          VALUES (a.id, v_owner, p_plan_id, p_cadence) RETURNING id INTO v_subscription;
        INSERT INTO public.ad_purchases(ad_id, owner_id, plan_id, price_cents_paid, quantity, starts_at, expires_at, inventory_managed)
          VALUES (a.id, v_owner, p_plan_id, quote.price_cents, 1, quote.starts_at, quote.expires_at, true)
          RETURNING id INTO v_purchase;
        INSERT INTO public.ad_reservations(purchase_id, ad_id, owner_id, position_id, category_id,
          region_id, state_id, covered_states, lane, starts_at, expires_at, hold_expires_at,
          pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size, coverage, strategy, period_kind)
        VALUES (v_purchase, a.id, v_owner, pos.id, v_category, a.region_id, a.state_id, v_states,
          v_lane, quote.starts_at, quote.expires_at, clock_timestamp() + make_interval(secs => v_hold),
          rate.id, p_plan_id, quote.price_cents, NULL, d.page, d.position_type, d.ad_size, v_coverage, d.strategy, p_cadence);
        INSERT INTO public.ad_subscription_periods(purchase_id, subscription_id, period_number, discount_basis_points)
          VALUES (v_purchase, v_subscription, 1, v_discount);
        RETURN v_subscription;
      END IF;
    END LOOP;
  END LOOP;
  RAISE EXCEPTION 'No advertising capacity available' USING ERRCODE = 'P0003';
END
$$;

CREATE OR REPLACE FUNCTION lavairan_private.verify_ad_purchase_006(p_purchase_id uuid, p_idempotency_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  p public.ad_purchases%ROWTYPE;
  a public.advertisements%ROWTYPE;
  r public.ad_reservations%ROWTYPE;
  v_pos public.ad_positions%ROWTYPE;
  v_existing public.ad_payment_reconciliation%ROWTYPE;
BEGIN
  IF NULLIF(btrim(p_idempotency_key), '') IS NULL THEN
    RAISE EXCEPTION 'Payment key required' USING ERRCODE = 'P0003';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_idempotency_key, 0));
  IF EXISTS (SELECT 1 FROM public.ad_purchases WHERE payment_verified_idempotency_key = p_idempotency_key AND id <> p_purchase_id)
    OR EXISTS (SELECT 1 FROM public.ad_payment_reconciliation WHERE idempotency_key = p_idempotency_key AND purchase_id <> p_purchase_id) THEN
    RAISE EXCEPTION 'Payment key already used' USING ERRCODE = 'P0003';
  END IF;
  SELECT * INTO p FROM public.ad_purchases WHERE id = p_purchase_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Purchase not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT p.inventory_managed THEN
    RETURN lavairan_private.verify_ad_purchase(p_purchase_id, p_idempotency_key);
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising verification requires read committed isolation' USING ERRCODE = '25001';
  END IF;
  SELECT * INTO r FROM public.ad_reservations WHERE purchase_id = p_purchase_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reservation required' USING ERRCODE = 'P0003'; END IF;
  SELECT * INTO a FROM public.advertisements WHERE id = r.ad_id FOR UPDATE;
  SELECT * INTO v_pos FROM public.ad_positions WHERE id = r.position_id FOR UPDATE;
  SELECT * INTO p FROM public.ad_purchases WHERE id = p_purchase_id FOR UPDATE;
  SELECT * INTO r FROM public.ad_reservations WHERE purchase_id = p_purchase_id FOR UPDATE;
  IF p.payment_verified THEN
    IF p.payment_verified_idempotency_key = p_idempotency_key THEN
      RETURN jsonb_build_object('success', true, 'idempotent', true, 'purchase_id', p.id);
    END IF;
    RAISE EXCEPTION 'Purchase already verified' USING ERRCODE = 'P0003';
  END IF;
  SELECT * INTO v_existing FROM public.ad_payment_reconciliation WHERE purchase_id = p.id;
  IF FOUND THEN
    IF v_existing.idempotency_key <> p_idempotency_key THEN
      RAISE EXCEPTION 'Purchase already requires reconciliation' USING ERRCODE = 'P0003';
    END IF;
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required', 'purchase_id', p.id);
  END IF;
  IF NULLIF(btrim(p.payment_intent_id), '') IS NULL THEN
    RAISE EXCEPTION 'Verified processor payment identity required' USING ERRCODE = 'P0003';
  END IF;
  IF a.id IS NULL OR v_pos.id IS NULL OR v_pos.page IS DISTINCT FROM r.page
    OR v_pos.position_type IS DISTINCT FROM r.position_type OR v_pos.ad_size IS DISTINCT FROM r.ad_size
    OR v_pos.strategy IS DISTINCT FROM r.strategy
    OR (v_pos.coverage <> 'flexible' AND v_pos.coverage IS DISTINCT FROM (CASE WHEN r.coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END))
    OR a.owner_id IS DISTINCT FROM p.owner_id OR r.owner_id IS DISTINCT FROM p.owner_id
    OR r.ad_id IS DISTINCT FROM p.ad_id OR a.content_status = 'suspended'
    OR NOT lavairan_private.profile_active(p.owner_id)
    OR p.plan_id IS DISTINCT FROM r.plan_id OR p.price_cents_paid IS DISTINCT FROM r.price_cents OR p.quantity <> 1
    OR p.starts_at IS DISTINCT FROM r.starts_at OR p.expires_at IS DISTINCT FROM r.expires_at
    OR a.placement_type::text IS DISTINCT FROM r.page OR a.category_id IS DISTINCT FROM r.category_id
    OR a.ad_size IS DISTINCT FROM r.ad_size OR a.rotation_strategy IS DISTINCT FROM r.strategy
    OR a.region_id IS DISTINCT FROM r.region_id OR a.state_id IS DISTINCT FROM r.state_id
    OR a.is_nationwide IS DISTINCT FROM (r.coverage = 'nationwide')
    OR (r.strategy = 'rotating' AND a.rotation_interval_seconds IS DISTINCT FROM 10)
    OR a.landing_url IS NULL OR a.landing_url !~* '^https?://[^/[:space:]]+'
    OR a.landing_url ~ '[[:space:]]' OR r.expires_at <= clock_timestamp() OR r.status <> 'held' THEN
    UPDATE public.ad_reservations SET status = 'expired' WHERE id = r.id AND status = 'held';
    INSERT INTO public.ad_payment_reconciliation(purchase_id, idempotency_key, payment_intent_id)
      VALUES (p.id, p_idempotency_key, p.payment_intent_id);
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required', 'purchase_id', p.id);
  END IF;
  IF r.hold_expires_at <= clock_timestamp() AND (
    EXISTS (
      SELECT 1 FROM public.ad_reservations other
      WHERE other.position_id = r.position_id AND other.id <> r.id
        AND other.category_id IS NOT DISTINCT FROM r.category_id
        AND other.starts_at < r.expires_at AND other.expires_at > r.starts_at
        AND (other.status = 'confirmed' OR (other.status = 'held' AND other.hold_expires_at > clock_timestamp()))
        AND lavairan_private.ad_capacity_conflicts(r.coverage, r.covered_states, r.lane,
          other.coverage, other.covered_states, other.lane)
    ) OR EXISTS (
      SELECT 1 FROM public.ad_reservations other WHERE other.ad_id = r.ad_id AND other.id <> r.id
        AND other.expires_at > clock_timestamp()
        AND (other.status = 'confirmed' OR (other.status = 'held' AND other.hold_expires_at > clock_timestamp()))
    )
  ) THEN
    UPDATE public.ad_reservations SET status = 'expired' WHERE id = r.id;
    INSERT INTO public.ad_payment_reconciliation(purchase_id, idempotency_key, payment_intent_id)
      VALUES (p.id, p_idempotency_key, p.payment_intent_id);
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required', 'purchase_id', p.id);
  END IF;
  UPDATE public.ad_reservations SET status = 'confirmed' WHERE id = r.id;
  UPDATE public.ad_purchases SET payment_verified = true, is_active = true,
    payment_verified_at = now(), payment_verified_idempotency_key = p_idempotency_key WHERE id = p.id;
  INSERT INTO public.audit_logs(action, resource_type, resource_id, details)
    VALUES ('ad_payment_verified', 'payment', p.id, jsonb_build_object('owner_id', p.owner_id, 'amount_cents', p.price_cents_paid));
  INSERT INTO public.customer_notifications(user_id, notification_type, title, message)
    VALUES (p.owner_id, 'ad_payment_verified', 'Payment verified', 'Your advertisement payment has been verified.');
  RETURN jsonb_build_object('success', true, 'purchase_id', p.id, 'is_active', true);
END
$$;

CREATE OR REPLACE FUNCTION public.reserve_calendar_ad_renewal(p_subscription_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
  previous public.ad_reservations%ROWTYPE;
  quote record;
  v_hold integer;
  v_purchase uuid;
  v_number integer;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising reservations require read committed isolation' USING ERRCODE = '25001';
  END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Subscription not found' USING ERRCODE = 'P0002'; END IF;
  PERFORM 1 FROM public.advertisements WHERE id = s.ad_id FOR UPDATE;
  SELECT r.* INTO previous FROM public.ad_reservations r
    JOIN public.ad_subscription_periods sp ON sp.purchase_id = r.purchase_id
    JOIN public.ad_purchases p ON p.id = r.purchase_id
    WHERE sp.subscription_id = s.id AND p.payment_verified AND r.status = 'confirmed'
    ORDER BY sp.period_number DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'Paid reservation required' USING ERRCODE = 'P0003'; END IF;
  PERFORM 1 FROM public.ad_positions WHERE id = previous.position_id FOR UPDATE;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id FOR UPDATE;
  IF s.state <> 'active' OR NOT s.auto_renew OR s.recurring_consent_at IS NULL
    OR s.paid_through IS DISTINCT FROM previous.expires_at OR s.paid_through <= clock_timestamp()
    OR NOT lavairan_private.profile_active(s.owner_id)
    OR NOT EXISTS (SELECT 1 FROM public.advertisements a
      WHERE a.id = s.ad_id AND a.owner_id = s.owner_id AND a.content_status <> 'suspended') THEN
    RAISE EXCEPTION 'Subscription is not eligible for renewal' USING ERRCODE = 'P0003';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ad_subscription_periods sp
      JOIN public.ad_reservations r ON r.purchase_id = sp.purchase_id
      WHERE sp.subscription_id = s.id AND r.starts_at = s.paid_through
        AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))) THEN
    RAISE EXCEPTION 'Renewal already reserved' USING ERRCODE = '23505';
  END IF;
  SELECT * INTO quote FROM lavairan_private.calendar_ad_renewal_quote(s.id);
  IF quote.amount_cents IS DISTINCT FROM s.recurring_consent_amount_cents
    OR quote.terms_version IS DISTINCT FROM s.recurring_consent_version
    OR NOT EXISTS (SELECT 1 FROM public.ad_recurring_consent_events e
      WHERE e.id = s.recurring_consent_event_id AND e.subscription_id = s.id AND e.action = 'granted'
        AND e.amount_cents = quote.amount_cents AND e.cadence = s.cadence
        AND e.consent_version = quote.terms_version AND e.terms_text = quote.terms_text) THEN
    RAISE EXCEPTION 'Renewal price or terms changed; new consent required' USING ERRCODE = 'P0003';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.ad_reservations r WHERE r.position_id = previous.position_id
      AND r.category_id IS NOT DISTINCT FROM previous.category_id
      AND r.starts_at < quote.expires_at AND r.expires_at > quote.starts_at
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
      AND lavairan_private.ad_capacity_conflicts(previous.coverage, previous.covered_states, previous.lane,
        r.coverage, r.covered_states, r.lane)
  ) THEN
    RAISE EXCEPTION 'Renewal capacity unavailable' USING ERRCODE = 'P0003';
  END IF;
  SELECT hold_seconds INTO STRICT v_hold FROM public.ad_checkout_settings WHERE singleton;
  SELECT COALESCE(max(period_number), 0) + 1 INTO v_number FROM public.ad_subscription_periods
    WHERE subscription_id = s.id;
  INSERT INTO public.ad_purchases(ad_id, owner_id, plan_id, price_cents_paid, quantity, starts_at, expires_at, inventory_managed)
    VALUES (s.ad_id, s.owner_id, s.plan_id, quote.amount_cents, 1, quote.starts_at, quote.expires_at, true)
    RETURNING id INTO v_purchase;
  INSERT INTO public.ad_reservations(purchase_id, ad_id, owner_id, position_id, category_id,
    region_id, state_id, covered_states, lane, starts_at, expires_at, hold_expires_at,
    pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size, coverage, strategy, period_kind)
  VALUES (v_purchase, s.ad_id, s.owner_id, previous.position_id, previous.category_id,
    previous.region_id, previous.state_id, previous.covered_states, previous.lane, quote.starts_at, quote.expires_at,
    clock_timestamp() + make_interval(secs => v_hold), quote.pricing_id, s.plan_id, quote.amount_cents, NULL,
    previous.page, previous.position_type, previous.ad_size, previous.coverage, previous.strategy, s.cadence);
  INSERT INTO public.ad_subscription_periods(purchase_id, subscription_id, period_number, discount_basis_points, consent_event_id)
    VALUES (v_purchase, s.id, v_number, quote.discount_basis_points, s.recurring_consent_event_id);
  RETURN v_purchase;
END
$$;

CREATE OR REPLACE FUNCTION public.verify_ad_purchase(p_purchase_id uuid, p_idempotency_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  sp public.ad_subscription_periods%ROWTYPE;
  s public.ad_subscriptions%ROWTYPE;
  r public.ad_reservations%ROWTYPE;
  p public.ad_purchases%ROWTYPE;
  recon public.ad_payment_reconciliation%ROWTYPE;
  rate public.pricing%ROWTYPE;
  quote record;
  v_result jsonb;
  v_reconcile boolean := false;
  v_now timestamptz;
BEGIN
  SELECT * INTO sp FROM public.ad_subscription_periods WHERE purchase_id = p_purchase_id;
  IF NOT FOUND THEN
    RETURN lavairan_private.verify_ad_purchase_006(p_purchase_id, p_idempotency_key);
  END IF;
  IF NULLIF(btrim(p_idempotency_key), '') IS NULL THEN
    RAISE EXCEPTION 'Payment key required' USING ERRCODE = 'P0003';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising verification requires read committed isolation' USING ERRCODE = '25001';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_idempotency_key, 0));
  IF EXISTS (SELECT 1 FROM public.ad_purchases WHERE payment_verified_idempotency_key = p_idempotency_key AND id <> p_purchase_id)
    OR EXISTS (SELECT 1 FROM public.ad_payment_reconciliation WHERE idempotency_key = p_idempotency_key AND purchase_id <> p_purchase_id) THEN
    RAISE EXCEPTION 'Payment key already used' USING ERRCODE = 'P0003';
  END IF;
  SELECT * INTO r FROM public.ad_reservations WHERE purchase_id = p_purchase_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reservation required' USING ERRCODE = 'P0003'; END IF;
  PERFORM 1 FROM public.advertisements WHERE id = r.ad_id FOR UPDATE;
  PERFORM 1 FROM public.ad_positions WHERE id = r.position_id FOR UPDATE;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = sp.subscription_id FOR UPDATE;
  SELECT * INTO p FROM public.ad_purchases WHERE id = p_purchase_id FOR UPDATE;
  SELECT * INTO r FROM public.ad_reservations WHERE purchase_id = p_purchase_id FOR UPDATE;
  IF p.payment_verified THEN
    RETURN lavairan_private.verify_ad_purchase_006(p_purchase_id, p_idempotency_key);
  END IF;
  SELECT * INTO recon FROM public.ad_payment_reconciliation WHERE purchase_id = p_purchase_id;
  IF FOUND THEN
    IF recon.idempotency_key <> p_idempotency_key THEN
      RAISE EXCEPTION 'Purchase already requires reconciliation' USING ERRCODE = 'P0003';
    END IF;
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required', 'purchase_id', p.id);
  END IF;
  IF NULLIF(btrim(p.payment_intent_id), '') IS NULL THEN
    RAISE EXCEPTION 'Verified processor payment identity required' USING ERRCODE = 'P0003';
  END IF;
  v_now := clock_timestamp();
  IF s.id IS NULL OR r.status <> 'held' OR r.hold_expires_at <= v_now
    OR NOT lavairan_private.profile_active(s.owner_id)
    OR s.ad_id IS DISTINCT FROM r.ad_id OR s.owner_id IS DISTINCT FROM r.owner_id
    OR s.plan_id IS DISTINCT FROM r.plan_id OR s.cadence IS DISTINCT FROM r.period_kind
    OR NOT EXISTS (SELECT 1 FROM public.pricing pr WHERE pr.id = r.pricing_id AND pr.plan_id = r.plan_id
      AND pr.valid_from <= (CASE WHEN sp.period_number = 1 THEN v_now ELSE r.starts_at END)
      AND (pr.valid_until IS NULL OR pr.valid_until >
        (CASE WHEN sp.period_number = 1 THEN v_now ELSE r.starts_at END))) THEN
    v_reconcile := true;
  ELSIF sp.period_number = 1 THEN
    IF s.state <> 'pending'
      OR (r.starts_at AT TIME ZONE 'America/New_York')::date
        IS DISTINCT FROM (v_now AT TIME ZONE 'America/New_York')::date THEN
      v_reconcile := true;
    ELSE
      SELECT * INTO rate FROM public.pricing WHERE id = r.pricing_id;
      SELECT * INTO quote FROM lavairan_private.calendar_subscription_quote(
        v_now, rate.price_cents, s.cadence, sp.discount_basis_points);
      IF quote.price_cents IS DISTINCT FROM r.price_cents OR EXISTS (
        SELECT 1 FROM public.ad_reservations other
        WHERE other.id <> r.id AND other.position_id = r.position_id
          AND other.category_id IS NOT DISTINCT FROM r.category_id
          AND other.starts_at < quote.expires_at AND other.expires_at > quote.starts_at
          AND (other.status = 'confirmed' OR (other.status = 'held' AND other.hold_expires_at > clock_timestamp()))
          AND lavairan_private.ad_capacity_conflicts(r.coverage, r.covered_states, r.lane,
            other.coverage, other.covered_states, other.lane)
      ) THEN
        v_reconcile := true;
      ELSE
        UPDATE public.ad_reservations SET starts_at = quote.starts_at, expires_at = quote.expires_at WHERE id = r.id;
        UPDATE public.ad_purchases SET starts_at = quote.starts_at, expires_at = quote.expires_at WHERE id = p.id;
        SELECT * INTO r FROM public.ad_reservations WHERE id = r.id;
      END IF;
    END IF;
  ELSIF s.state <> 'active' OR NOT s.auto_renew OR s.recurring_consent_at IS NULL
    OR s.paid_through IS DISTINCT FROM r.starts_at
    OR sp.consent_event_id IS DISTINCT FROM s.recurring_consent_event_id
    OR s.recurring_consent_amount_cents IS DISTINCT FROM r.price_cents
    OR NOT EXISTS (SELECT 1 FROM public.ad_recurring_terms t
      WHERE t.version = s.recurring_consent_version AND t.active)
    OR v_now < r.starts_at OR v_now >= r.hold_expires_at THEN
    v_reconcile := true;
  END IF;
  IF v_reconcile THEN
    UPDATE public.ad_reservations SET status = 'expired' WHERE id = r.id AND status = 'held';
    INSERT INTO public.ad_payment_reconciliation(purchase_id, idempotency_key, payment_intent_id)
      VALUES (p.id, p_idempotency_key, p.payment_intent_id);
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required', 'purchase_id', p.id);
  END IF;
  v_result := lavairan_private.verify_ad_purchase_006(p_purchase_id, p_idempotency_key);
  IF (v_result->>'success')::boolean THEN
    UPDATE public.ad_subscriptions SET state = 'active', paid_through = r.expires_at WHERE id = s.id;
  END IF;
  RETURN v_result;
END
$$;

COMMIT;
