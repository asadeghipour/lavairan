-- Advertising inventory and reservations. Existing prices remain in public.pricing.
BEGIN;

-- New enum values are not used as enum literals in this transaction.
ALTER TYPE public.ad_placement_type ADD VALUE IF NOT EXISTS 'category';
ALTER TYPE public.ad_placement_type ADD VALUE IF NOT EXISTS 'events';

ALTER TABLE public.ad_purchases ADD COLUMN inventory_managed boolean NOT NULL DEFAULT false;
ALTER TABLE public.ad_purchases ALTER COLUMN inventory_managed SET DEFAULT true;
ALTER TABLE public.pricing_plans ADD CONSTRAINT pricing_plans_id_duration_unique UNIQUE (id, billing_period);

DROP POLICY ad_purchase_insert ON public.ad_purchases;
REVOKE INSERT, UPDATE, DELETE ON public.ad_purchases FROM PUBLIC, anon, authenticated;

CREATE TABLE public.ad_positions (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  page text NOT NULL CHECK (page IN ('homepage', 'directory', 'category', 'events')),
  position_type text NOT NULL CHECK (position_type IN ('top_banner', 'left_sidebar', 'right_sidebar')),
  position_number smallint NOT NULL CHECK (position_number > 0),
  coverage text NOT NULL CHECK (coverage IN ('nationwide', 'regional')),
  strategy public.ad_rotation_strategy NOT NULL,
  ad_size public.ad_size,
  enabled boolean NOT NULL DEFAULT false,
  UNIQUE (page, position_type, position_number)
);

-- One row represents one visible position, not one row per geographic area.
INSERT INTO public.ad_positions (page, position_type, position_number, coverage, strategy)
SELECT 'homepage', 'top_banner', n,
  CASE WHEN n IN (1, 3) THEN 'nationwide' ELSE 'regional' END,
  CASE WHEN n <= 2 THEN 'fixed'::public.ad_rotation_strategy ELSE 'rotating'::public.ad_rotation_strategy END
FROM generate_series(1, 4) AS n
UNION ALL
SELECT p.page, 'top_banner', n,
  CASE WHEN n = 1 THEN 'nationwide' ELSE 'regional' END,
  'rotating'::public.ad_rotation_strategy
FROM (VALUES ('directory'), ('category'), ('events')) AS p(page)
CROSS JOIN generate_series(1, 2) AS n
UNION ALL
SELECT p.page, s.side, n,
  CASE WHEN n <= 2 THEN 'nationwide' ELSE 'regional' END,
  'fixed'::public.ad_rotation_strategy
FROM (VALUES ('homepage'), ('directory'), ('category'), ('events')) AS p(page)
CROSS JOIN (VALUES ('left_sidebar'), ('right_sidebar')) AS s(side)
CROSS JOIN generate_series(1, 4) AS n;

CREATE TABLE public.ad_pricing_dimensions (
  plan_id uuid PRIMARY KEY,
  duration_days integer NOT NULL CHECK (duration_days > 0),
  page text NOT NULL CHECK (page IN ('homepage', 'directory', 'category', 'events')),
  position_type text NOT NULL CHECK (position_type IN ('top_banner', 'left_sidebar', 'right_sidebar')),
  ad_size public.ad_size NOT NULL,
  coverage text NOT NULL CHECK (coverage IN ('nationwide', 'regional', 'state')),
  strategy public.ad_rotation_strategy NOT NULL,
  FOREIGN KEY (plan_id, duration_days)
    REFERENCES public.pricing_plans (id, billing_period) ON UPDATE RESTRICT ON DELETE RESTRICT,
  UNIQUE (page, position_type, ad_size, coverage, strategy, duration_days)
);

CREATE TABLE public.ad_checkout_settings (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  hold_seconds integer NOT NULL DEFAULT 900 CHECK (hold_seconds > 0)
);
INSERT INTO public.ad_checkout_settings DEFAULT VALUES;

CREATE TABLE public.ad_reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  purchase_id uuid NOT NULL UNIQUE REFERENCES public.ad_purchases(id) ON DELETE RESTRICT,
  ad_id uuid NOT NULL REFERENCES public.advertisements(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  position_id bigint NOT NULL REFERENCES public.ad_positions(id) ON DELETE RESTRICT,
  category_id uuid REFERENCES public.categories(id) ON DELETE RESTRICT,
  region_id uuid REFERENCES public.regional_groups(id) ON DELETE RESTRICT,
  state_id smallint REFERENCES public.states(id) ON DELETE RESTRICT,
  covered_states smallint[],
  lane smallint NOT NULL CHECK (lane BETWEEN 1 AND 3),
  starts_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL,
  hold_expires_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'held' CHECK (status IN ('held', 'confirmed', 'expired', 'cancelled')),
  pricing_id uuid NOT NULL REFERENCES public.pricing(id) ON DELETE RESTRICT,
  plan_id uuid NOT NULL REFERENCES public.pricing_plans(id) ON DELETE RESTRICT,
  price_cents integer NOT NULL CHECK (price_cents > 0),
  duration_days integer NOT NULL CHECK (duration_days > 0),
  page text NOT NULL,
  position_type text NOT NULL,
  ad_size public.ad_size NOT NULL,
  coverage text NOT NULL CHECK (coverage IN ('nationwide', 'regional', 'state')),
  strategy public.ad_rotation_strategy NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expires_at = starts_at + duration_days * interval '24 hours'),
  CHECK ((coverage = 'nationwide' AND region_id IS NULL AND state_id IS NULL AND covered_states IS NULL)
    OR (coverage = 'regional' AND region_id IS NOT NULL AND state_id IS NULL
      AND covered_states IS NOT NULL AND cardinality(covered_states) > 0)
    OR (coverage = 'state' AND region_id IS NULL AND state_id IS NOT NULL
      AND covered_states IS NOT NULL AND covered_states = ARRAY[state_id]))
);
CREATE INDEX ad_reservations_capacity_idx ON public.ad_reservations(position_id, category_id, lane, starts_at, expires_at)
  WHERE status IN ('held', 'confirmed');
CREATE INDEX ad_reservations_ad_idx ON public.ad_reservations(ad_id, status);

CREATE TABLE public.ad_payment_reconciliation (
  purchase_id uuid PRIMARY KEY REFERENCES public.ad_purchases(id) ON DELETE RESTRICT,
  idempotency_key text NOT NULL UNIQUE,
  payment_intent_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz
);

ALTER TABLE public.ad_positions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_pricing_dimensions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_checkout_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_payment_reconciliation ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.ad_positions, public.ad_pricing_dimensions, public.ad_checkout_settings,
  public.ad_reservations, public.ad_payment_reconciliation FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.ad_positions, public.ad_pricing_dimensions TO anon, authenticated;
GRANT UPDATE (ad_size, enabled) ON public.ad_positions TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.ad_pricing_dimensions TO authenticated;
GRANT SELECT, UPDATE ON public.ad_checkout_settings TO authenticated;
GRANT SELECT ON public.ad_reservations, public.ad_payment_reconciliation TO authenticated;

CREATE POLICY ad_positions_public_read ON public.ad_positions FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY ad_positions_admin_update ON public.ad_positions FOR UPDATE TO authenticated
  USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY ad_dimensions_public_read ON public.ad_pricing_dimensions FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM public.pricing_plans p WHERE p.id = plan_id AND p.is_purchasable));
CREATE POLICY ad_dimensions_admin_manage ON public.ad_pricing_dimensions FOR ALL TO authenticated
  USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY ad_settings_admin ON public.ad_checkout_settings FOR ALL TO authenticated
  USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());
CREATE POLICY ad_reservations_owner_read ON public.ad_reservations FOR SELECT TO authenticated
  USING (owner_id = auth.uid() OR lavairan_private.is_admin());
CREATE POLICY ad_reconciliation_admin_read ON public.ad_payment_reconciliation FOR SELECT TO authenticated
  USING (lavairan_private.is_admin());

CREATE FUNCTION lavairan_private.guard_ad_dimensions()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM 1 FROM public.pricing_plans WHERE id = NEW.plan_id FOR UPDATE;
  IF NOT EXISTS (
    SELECT 1 FROM public.pricing_plans pp JOIN public.product_types pt ON pt.id = pp.product_type_id
    WHERE pp.id = NEW.plan_id AND pt.name = 'Advertisement'
  ) THEN
    RAISE EXCEPTION 'Advertisement pricing plan required' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (SELECT 1 FROM public.pricing p WHERE p.plan_id = NEW.plan_id
      AND p.valid_until IS NOT NULL AND p.valid_until <= p.valid_from)
    OR EXISTS (
      SELECT 1 FROM public.pricing a JOIN public.pricing b ON a.plan_id = b.plan_id AND a.id < b.id
      WHERE a.plan_id = NEW.plan_id AND a.valid_from < COALESCE(b.valid_until, 'infinity'::timestamptz)
        AND b.valid_from < COALESCE(a.valid_until, 'infinity'::timestamptz)
    ) THEN
    RAISE EXCEPTION 'Advertisement price periods must not overlap' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_ad_dimensions BEFORE INSERT OR UPDATE ON public.ad_pricing_dimensions
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_ad_dimensions();

CREATE FUNCTION lavairan_private.guard_ad_price()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.plan_id, NEW.price_cents, NEW.valid_from)
    IS DISTINCT FROM (OLD.plan_id, OLD.price_cents, OLD.valid_from)
    AND EXISTS (SELECT 1 FROM public.ad_reservations WHERE pricing_id = OLD.id) THEN
    RAISE EXCEPTION 'A purchased price version cannot be changed' USING ERRCODE = '23514';
  END IF;
  PERFORM 1 FROM public.pricing_plans WHERE id = NEW.plan_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.ad_pricing_dimensions WHERE plan_id = NEW.plan_id) THEN
    IF NEW.valid_until IS NOT NULL AND NEW.valid_until <= NEW.valid_from THEN
      RAISE EXCEPTION 'Invalid advertisement price period' USING ERRCODE = '23514';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.pricing p WHERE p.plan_id = NEW.plan_id
        AND p.id IS DISTINCT FROM NEW.id
        AND p.valid_from < COALESCE(NEW.valid_until, 'infinity'::timestamptz)
        AND NEW.valid_from < COALESCE(p.valid_until, 'infinity'::timestamptz)
    ) THEN
      RAISE EXCEPTION 'Advertisement price periods must not overlap' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_ad_price BEFORE INSERT OR UPDATE ON public.pricing
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_ad_price();

CREATE FUNCTION lavairan_private.guard_ad_position()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.ad_size IS DISTINCT FROM OLD.ad_size AND EXISTS (
    SELECT 1 FROM public.ad_reservations r WHERE r.position_id = OLD.id
      AND r.expires_at > now()
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
  ) THEN
    RAISE EXCEPTION 'Position size cannot change while reserved' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_ad_position BEFORE UPDATE ON public.ad_positions
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_ad_position();

CREATE FUNCTION lavairan_private.guard_ad_purchase_model()
RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'INSERT' AND current_user IN ('anon', 'authenticated') THEN
    RAISE EXCEPTION 'Create ad purchases through the reservation service' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' AND current_user IN ('anon', 'authenticated')
    AND NEW.payment_intent_id IS DISTINCT FROM OLD.payment_intent_id THEN
    RAISE EXCEPTION 'Payment identifiers require a trusted backend service' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.inventory_managed IS DISTINCT FROM OLD.inventory_managed THEN
    RAISE EXCEPTION 'Purchase inventory model cannot change' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_ad_purchase_model BEFORE INSERT OR UPDATE ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_ad_purchase_model();

CREATE FUNCTION lavairan_private.guard_reserved_ad()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF (NEW.placement_type, NEW.category_id, NEW.ad_size, NEW.rotation_strategy,
      NEW.rotation_interval_seconds, NEW.is_nationwide, NEW.region_id, NEW.state_id)
     IS DISTINCT FROM
     (OLD.placement_type, OLD.category_id, OLD.ad_size, OLD.rotation_strategy,
      OLD.rotation_interval_seconds, OLD.is_nationwide, OLD.region_id, OLD.state_id)
     AND (
       EXISTS (SELECT 1 FROM public.ad_reservations r WHERE r.ad_id = OLD.id
         AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp())))
       OR EXISTS (SELECT 1 FROM public.ad_purchases p WHERE p.ad_id = OLD.id AND p.payment_verified)
     ) THEN
    RAISE EXCEPTION 'Purchased advertising dimensions cannot be changed' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_reserved_ad BEFORE UPDATE ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_reserved_ad();

-- Every capacity-changing operation locks the advertisement, then its position.
CREATE FUNCTION public.reserve_ad_position(p_ad_id uuid, p_plan_id uuid, p_position_type text)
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
      AND coverage = CASE WHEN v_coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END
    ORDER BY id FOR UPDATE
  LOOP
    IF clock_timestamp() - v_start > make_interval(secs => v_hold) THEN
      RAISE EXCEPTION 'Reservation request expired while waiting for capacity' USING ERRCODE = 'P0003';
    END IF;
    FOR v_lane IN 1..(CASE WHEN pos.strategy = 'fixed' THEN 1 ELSE 3 END) LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.ad_reservations r
        WHERE r.position_id = pos.id AND r.category_id IS NOT DISTINCT FROM v_category
          AND r.lane = v_lane AND r.starts_at < v_end AND r.expires_at > v_start
          AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
          AND (v_coverage = 'nationwide' OR r.covered_states && v_states)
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

CREATE FUNCTION public.cancel_ad_reservation(p_reservation_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  r public.ad_reservations%ROWTYPE;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising reservations require read committed isolation' USING ERRCODE = '25001';
  END IF;
  SELECT * INTO r FROM public.ad_reservations WHERE id = p_reservation_id;
  IF NOT FOUND OR auth.uid() IS NULL OR r.owner_id IS DISTINCT FROM auth.uid()
    OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Reservation unavailable' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.advertisements WHERE id = r.ad_id FOR UPDATE;
  PERFORM 1 FROM public.ad_positions WHERE id = r.position_id FOR UPDATE;
  SELECT * INTO r FROM public.ad_reservations WHERE id = p_reservation_id FOR UPDATE;
  IF r.status <> 'held' THEN
    RAISE EXCEPTION 'Only unpaid holds can be cancelled' USING ERRCODE = 'P0003';
  END IF;
  UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = r.id;
END
$$;

-- Retain the original verification implementation solely for pre-006 purchases.
ALTER FUNCTION public.verify_ad_purchase(uuid, text) SET SCHEMA lavairan_private;
REVOKE ALL ON FUNCTION lavairan_private.verify_ad_purchase(uuid, text) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.verify_ad_purchase(p_purchase_id uuid, p_idempotency_key text)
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
    OR v_pos.coverage IS DISTINCT FROM (CASE WHEN r.coverage = 'nationwide' THEN 'nationwide' ELSE 'regional' END)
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
        AND other.category_id IS NOT DISTINCT FROM r.category_id AND other.lane = r.lane
        AND other.starts_at < r.expires_at AND other.expires_at > r.starts_at
        AND (other.status = 'confirmed' OR (other.status = 'held' AND other.hold_expires_at > clock_timestamp()))
        AND (r.coverage = 'nationwide' OR other.covered_states && r.covered_states)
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

CREATE OR REPLACE FUNCTION lavairan_private.ad_currently_paid(p_id uuid, p_owner uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.ad_purchases ap
    WHERE ap.ad_id = p_id AND ap.owner_id = p_owner AND ap.payment_verified AND ap.is_active
      AND ap.starts_at <= now() AND ap.expires_at > now()
      AND (NOT ap.inventory_managed OR EXISTS (
        SELECT 1 FROM public.ad_reservations r WHERE r.purchase_id = ap.id
          AND r.status = 'confirmed' AND r.starts_at <= now() AND r.expires_at > now()
      ))
  )
$$;

CREATE FUNCTION public.get_visible_ad_positions(
  p_page text, p_category_id uuid, p_state_id smallint, p_region_id uuid DEFAULT NULL)
RETURNS TABLE(position_id bigint, position_type text, position_number smallint,
  ad_id uuid, title text, content text, image_url text, landing_url text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_region_states smallint[];
BEGIN
  IF p_page IS NULL OR p_page NOT IN ('homepage', 'directory', 'category', 'events')
    OR (p_page = 'category') IS DISTINCT FROM (p_category_id IS NOT NULL)
    OR (p_state_id IS NOT NULL AND p_region_id IS NOT NULL)
    OR (p_state_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.states s WHERE s.id = p_state_id)) THEN
    RAISE EXCEPTION 'Invalid advertising page or geography' USING ERRCODE = '22023';
  END IF;
  IF p_region_id IS NOT NULL THEN
    SELECT array_agg(DISTINCT rgs.state_id ORDER BY rgs.state_id) INTO v_region_states
      FROM public.regional_group_states rgs WHERE rgs.region_id = p_region_id;
    IF COALESCE(cardinality(v_region_states), 0) = 0 THEN
      RAISE EXCEPTION 'Invalid or empty advertising region' USING ERRCODE = '22023';
    END IF;
  END IF;
  RETURN QUERY
  WITH eligible AS (
    SELECT pos.id AS pos_id, pos.position_type AS kind, pos.position_number AS number,
      a.id AS advertisement_id, a.title AS ad_title, a.content AS ad_content,
      a.image_url AS ad_image, a.landing_url AS ad_link,
      row_number() OVER (PARTITION BY pos.id ORDER BY r.lane, r.id) - 1 AS choice,
      count(*) OVER (PARTITION BY pos.id) AS choices
    FROM public.ad_positions pos
    JOIN public.ad_reservations r ON r.position_id = pos.id
    JOIN public.ad_purchases p ON p.id = r.purchase_id
    JOIN public.advertisements a ON a.id = r.ad_id
    WHERE pos.page = p_page AND r.category_id IS NOT DISTINCT FROM p_category_id
      AND r.status = 'confirmed' AND r.starts_at <= now() AND r.expires_at > now()
      AND p.payment_verified AND p.is_active AND p.starts_at <= now() AND p.expires_at > now()
      AND a.content_status = 'published' AND lavairan_private.profile_active(a.owner_id)
      AND a.landing_url IS NOT NULL AND a.landing_url ~* '^https?://[^/[:space:]]+'
      AND a.landing_url !~ '[[:space:]]'
      AND (r.coverage = 'nationwide'
        OR (p_state_id IS NOT NULL AND p_state_id = ANY(r.covered_states))
        OR (p_region_id IS NOT NULL AND r.coverage = 'regional' AND v_region_states <@ r.covered_states))
  )
  SELECT e.pos_id, e.kind, e.number, e.advertisement_id, e.ad_title, e.ad_content, e.ad_image, e.ad_link
  FROM eligible e WHERE e.choice = mod(floor(extract(epoch FROM statement_timestamp()) / 10)::bigint, e.choices)
  ORDER BY e.pos_id;
END
$$;

REVOKE ALL ON FUNCTION lavairan_private.guard_ad_dimensions(), lavairan_private.guard_ad_price(), lavairan_private.guard_ad_position(),
  lavairan_private.guard_ad_purchase_model(), lavairan_private.guard_reserved_ad() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.reserve_ad_position(uuid, uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reserve_ad_position(uuid, uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION public.cancel_ad_reservation(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_ad_reservation(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.verify_ad_purchase(uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_ad_purchase(uuid, text) TO service_role;
REVOKE ALL ON FUNCTION public.get_visible_ad_positions(text, uuid, smallint, uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_visible_ad_positions(text, uuid, smallint, uuid) TO anon, authenticated;

COMMIT;
