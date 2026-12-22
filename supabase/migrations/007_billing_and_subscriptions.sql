-- Draft: runtime and concurrency validation are required before approval.
-- Do not apply this migration until approved.
BEGIN;

CREATE FUNCTION lavairan_private.calendar_subscription_quote(
  p_activated_at timestamptz,
  p_monthly_price_cents integer,
  p_cadence text,
  p_annual_discount_basis_points integer DEFAULT NULL
)
RETURNS TABLE(starts_at timestamptz, expires_at timestamptz, price_cents integer)
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE
  v_local timestamp;
  v_month_start date;
  v_month_end date;
  v_price numeric;
BEGIN
  IF p_activated_at IS NULL OR NOT pg_catalog.isfinite(p_activated_at)
    OR p_monthly_price_cents IS NULL OR p_monthly_price_cents <= 0
    OR p_cadence IS NULL OR p_cadence NOT IN ('monthly', 'annual') THEN
    RAISE EXCEPTION 'Invalid subscription quote input' USING ERRCODE = '22023';
  END IF;
  v_local := p_activated_at AT TIME ZONE 'America/New_York';
  starts_at := p_activated_at;
  IF p_cadence = 'monthly' THEN
    IF p_annual_discount_basis_points IS NOT NULL THEN
      RAISE EXCEPTION 'Annual discount is not applicable to monthly billing' USING ERRCODE = '22023';
    END IF;
    v_month_start := pg_catalog.date_trunc('month', v_local)::date;
    v_month_end := (v_month_start + interval '1 month')::date;
    expires_at := v_month_end::timestamp AT TIME ZONE 'America/New_York';
    v_price := pg_catalog.round(
      p_monthly_price_cents::numeric * (v_month_end - v_local::date)
      / (v_month_end - v_month_start));
  ELSE
    IF p_annual_discount_basis_points IS NULL
      OR p_annual_discount_basis_points < 0 OR p_annual_discount_basis_points > 10000 THEN
      RAISE EXCEPTION 'A configured annual discount is required' USING ERRCODE = '22023';
    END IF;
    expires_at := (v_local + interval '1 year') AT TIME ZONE 'America/New_York';
    v_price := pg_catalog.round(
      p_monthly_price_cents::numeric * 12 * (10000 - p_annual_discount_basis_points) / 10000);
  END IF;
  IF v_price < 1 OR v_price > 2147483647 THEN
    RAISE EXCEPTION 'Subscription price is outside supported range' USING ERRCODE = '22003';
  END IF;
  price_cents := v_price::integer;
  RETURN NEXT;
END
$$;

REVOKE ALL ON FUNCTION lavairan_private.calendar_subscription_quote(timestamptz, integer, text, integer)
  FROM PUBLIC, anon, authenticated, service_role;

-- A calendar plan uses the existing versioned pricing table, without a
-- synthetic fixed-day duration. Existing plans retain their original meaning.
ALTER TABLE public.pricing_plans ALTER COLUMN billing_period DROP NOT NULL;
ALTER TABLE public.pricing_plans ADD COLUMN billing_model text NOT NULL DEFAULT 'fixed_days'
  CHECK (billing_model IN ('fixed_days', 'calendar_month'));
ALTER TABLE public.pricing_plans ADD CONSTRAINT pricing_plan_billing_model_check
  CHECK ((billing_model = 'fixed_days' AND billing_period IS NOT NULL)
    OR (billing_model = 'calendar_month' AND billing_period IS NULL));
ALTER TABLE public.ad_pricing_dimensions ALTER COLUMN duration_days DROP NOT NULL;
ALTER TABLE public.ad_pricing_dimensions ADD CONSTRAINT ad_pricing_dimensions_plan_id_fk
  FOREIGN KEY (plan_id) REFERENCES public.pricing_plans(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX ad_calendar_dimensions_unique ON public.ad_pricing_dimensions
  (page, position_type, ad_size, coverage, strategy) WHERE duration_days IS NULL;

CREATE FUNCTION lavairan_private.guard_calendar_plan()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF TG_TABLE_NAME = 'pricing_plans' THEN
    IF TG_OP = 'UPDATE' AND (NEW.billing_model, NEW.billing_period, NEW.product_type_id)
      IS DISTINCT FROM (OLD.billing_model, OLD.billing_period, OLD.product_type_id)
      AND EXISTS (SELECT 1 FROM public.ad_pricing_dimensions d WHERE d.plan_id = OLD.id) THEN
      RAISE EXCEPTION 'A configured advertisement plan cannot change its billing model'
        USING ERRCODE = '23514';
    END IF;
    IF NEW.billing_model = 'calendar_month' AND NOT EXISTS (
      SELECT 1 FROM public.product_types WHERE id = NEW.product_type_id AND name = 'Advertisement'
    ) THEN
      RAISE EXCEPTION 'Calendar plans currently support advertisements only' USING ERRCODE = '23514';
    END IF;
  ELSE
    PERFORM 1 FROM public.pricing_plans WHERE id = NEW.plan_id FOR UPDATE;
    IF NOT EXISTS (
      SELECT 1 FROM public.pricing_plans pp WHERE pp.id = NEW.plan_id
        AND ((pp.billing_model = 'calendar_month' AND NEW.duration_days IS NULL)
          OR (pp.billing_model = 'fixed_days' AND NEW.duration_days = pp.billing_period))
    ) THEN
      RAISE EXCEPTION 'Advertisement dimensions must match their plan billing model' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_calendar_plan BEFORE INSERT OR UPDATE ON public.pricing_plans
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_calendar_plan();
CREATE TRIGGER guard_calendar_dimensions BEFORE INSERT OR UPDATE ON public.ad_pricing_dimensions
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_calendar_plan();
REVOKE ALL ON FUNCTION lavairan_private.guard_calendar_plan() FROM PUBLIC, anon, authenticated, service_role;

DROP POLICY public_pricing_plans_read ON public.pricing_plans;
CREATE POLICY public_pricing_plans_read ON public.pricing_plans FOR SELECT TO anon, authenticated
  USING (is_purchasable AND (billing_period > 0 OR billing_model = 'calendar_month'));
DROP POLICY public_pricing_read ON public.pricing;
CREATE POLICY public_pricing_read ON public.pricing FOR SELECT TO anon, authenticated
  USING (valid_from <= now() AND (valid_until IS NULL OR valid_until > now())
    AND EXISTS (SELECT 1 FROM public.pricing_plans pp WHERE pp.id = plan_id AND pp.is_purchasable
      AND (pp.billing_period > 0 OR pp.billing_model = 'calendar_month')));

ALTER TABLE public.ad_reservations ALTER COLUMN duration_days DROP NOT NULL;
ALTER TABLE public.ad_reservations DROP CONSTRAINT ad_reservations_check;
ALTER TABLE public.ad_reservations ADD COLUMN period_kind text NOT NULL DEFAULT 'fixed_days'
  CHECK (period_kind IN ('fixed_days', 'monthly', 'annual'));
ALTER TABLE public.ad_reservations ADD CONSTRAINT ad_reservations_period_check CHECK (
  (period_kind = 'fixed_days' AND duration_days IS NOT NULL
    AND expires_at = starts_at + duration_days * interval '24 hours')
  OR (period_kind = 'monthly' AND duration_days IS NULL
    AND expires_at = ((pg_catalog.date_trunc('month', starts_at AT TIME ZONE 'America/New_York')
      + interval '1 month') AT TIME ZONE 'America/New_York'))
  OR (period_kind = 'annual' AND duration_days IS NULL
    AND expires_at = ((starts_at AT TIME ZONE 'America/New_York' + interval '1 year')
      AT TIME ZONE 'America/New_York'))
);

CREATE TABLE public.ad_annual_discount (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  discount_basis_points integer NOT NULL CHECK (discount_basis_points BETWEEN 0 AND 9999)
);
ALTER TABLE public.ad_annual_discount ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ad_annual_discount FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.ad_annual_discount TO authenticated;
CREATE POLICY ad_annual_discount_admin ON public.ad_annual_discount FOR ALL TO authenticated
  USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());

CREATE TABLE public.ad_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ad_id uuid NOT NULL REFERENCES public.advertisements(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  plan_id uuid NOT NULL REFERENCES public.pricing_plans(id) ON DELETE RESTRICT,
  cadence text NOT NULL CHECK (cadence IN ('monthly', 'annual')),
  state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'active', 'cancelled', 'expired')),
  auto_renew boolean NOT NULL DEFAULT true,
  recurring_consent_at timestamptz,
  recurring_consent_version text,
  recurring_consent_amount_cents integer CHECK (recurring_consent_amount_cents > 0),
  recurring_consent_event_id uuid,
  paid_through timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((recurring_consent_at IS NULL) = (recurring_consent_version IS NULL)
    AND (recurring_consent_at IS NULL) = (recurring_consent_amount_cents IS NULL)
    AND (recurring_consent_at IS NULL) = (recurring_consent_event_id IS NULL))
);
CREATE TABLE public.ad_subscription_periods (
  purchase_id uuid PRIMARY KEY REFERENCES public.ad_purchases(id) ON DELETE RESTRICT,
  subscription_id uuid NOT NULL REFERENCES public.ad_subscriptions(id) ON DELETE RESTRICT,
  period_number integer NOT NULL CHECK (period_number > 0),
  discount_basis_points integer CHECK (discount_basis_points BETWEEN 0 AND 9999),
  UNIQUE (subscription_id, period_number)
);
ALTER TABLE public.ad_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_subscription_periods ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ad_subscriptions, public.ad_subscription_periods
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.ad_subscriptions, public.ad_subscription_periods TO authenticated;
CREATE POLICY ad_subscriptions_read ON public.ad_subscriptions FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());
CREATE POLICY ad_subscription_periods_read ON public.ad_subscription_periods FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.ad_subscriptions s WHERE s.id = subscription_id
    AND ((s.owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin())));

CREATE FUNCTION public.start_calendar_ad_subscription(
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
          AND r.lane = v_lane AND r.starts_at < quote.expires_at AND r.expires_at > quote.starts_at
          AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
          AND (v_coverage = 'nationwide' OR r.covered_states && v_states)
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
REVOKE ALL ON FUNCTION public.start_calendar_ad_subscription(uuid, uuid, text, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.start_calendar_ad_subscription(uuid, uuid, text, text) TO authenticated;

CREATE TABLE public.ad_recurring_terms (
  version text PRIMARY KEY CHECK (NULLIF(btrim(version), '') IS NOT NULL),
  terms text NOT NULL CHECK (NULLIF(btrim(terms), '') IS NOT NULL),
  active boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX ad_recurring_terms_one_active ON public.ad_recurring_terms(active) WHERE active;
ALTER TABLE public.ad_recurring_terms ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ad_recurring_terms FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.ad_recurring_terms TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.ad_recurring_terms TO authenticated;
CREATE POLICY ad_recurring_terms_public_read ON public.ad_recurring_terms FOR SELECT TO anon, authenticated
  USING (active);
CREATE POLICY ad_recurring_terms_admin ON public.ad_recurring_terms FOR ALL TO authenticated
  USING (lavairan_private.is_admin()) WITH CHECK (lavairan_private.is_admin());

CREATE TABLE public.ad_recurring_consent_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  subscription_id uuid NOT NULL REFERENCES public.ad_subscriptions(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  action text NOT NULL CHECK (action IN ('granted', 'revoked')),
  consent_version text REFERENCES public.ad_recurring_terms(version) ON DELETE RESTRICT,
  terms_text text,
  amount_cents integer CHECK (amount_cents > 0),
  cadence text CHECK (cadence IN ('monthly', 'annual')),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (id, subscription_id),
  CHECK (action <> 'granted' OR (consent_version IS NOT NULL
    AND NULLIF(btrim(terms_text), '') IS NOT NULL AND amount_cents IS NOT NULL AND cadence IS NOT NULL))
);
ALTER TABLE public.ad_subscriptions ADD CONSTRAINT ad_subscriptions_consent_event_fk
  FOREIGN KEY (recurring_consent_event_id, id)
  REFERENCES public.ad_recurring_consent_events(id, subscription_id) ON DELETE RESTRICT;
ALTER TABLE public.ad_subscription_periods ADD COLUMN consent_event_id uuid;
ALTER TABLE public.ad_subscription_periods ADD CONSTRAINT ad_periods_consent_event_fk
  FOREIGN KEY (consent_event_id, subscription_id)
  REFERENCES public.ad_recurring_consent_events(id, subscription_id) ON DELETE RESTRICT;
ALTER TABLE public.ad_subscription_periods ADD CONSTRAINT ad_periods_consent_check
  CHECK ((period_number = 1 AND consent_event_id IS NULL)
    OR (period_number > 1 AND consent_event_id IS NOT NULL));

CREATE FUNCTION lavairan_private.guard_recurring_terms()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF (NEW.version, NEW.terms) IS DISTINCT FROM (OLD.version, OLD.terms)
    AND EXISTS (SELECT 1 FROM public.ad_recurring_consent_events e WHERE e.consent_version = OLD.version) THEN
    RAISE EXCEPTION 'Accepted recurring terms cannot be modified' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_recurring_terms BEFORE UPDATE ON public.ad_recurring_terms
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_recurring_terms();
REVOKE ALL ON FUNCTION lavairan_private.guard_recurring_terms() FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION lavairan_private.guard_calendar_price_validity()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.valid_until IS NOT NULL AND NEW.valid_until IS DISTINCT FROM OLD.valid_until
    AND EXISTS (
      SELECT 1 FROM public.ad_reservations r WHERE r.pricing_id = OLD.id AND r.period_kind <> 'fixed_days'
        AND r.starts_at >= NEW.valid_until
        AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
    ) THEN
    RAISE EXCEPTION 'A reserved calendar price must remain valid for its period' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_calendar_price_validity BEFORE UPDATE OF valid_until ON public.pricing
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_calendar_price_validity();
REVOKE ALL ON FUNCTION lavairan_private.guard_calendar_price_validity() FROM PUBLIC, anon, authenticated, service_role;
ALTER TABLE public.ad_recurring_consent_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ad_recurring_consent_events FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.ad_recurring_consent_events TO authenticated;
CREATE POLICY ad_recurring_consent_events_read ON public.ad_recurring_consent_events FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer()) OR lavairan_private.is_admin());

CREATE FUNCTION lavairan_private.calendar_ad_renewal_quote(p_subscription_id uuid)
RETURNS TABLE(starts_at timestamptz, expires_at timestamptz, amount_cents integer,
  pricing_id uuid, discount_basis_points integer, terms_version text, terms_text text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
  rate public.pricing%ROWTYPE;
  t public.ad_recurring_terms%ROWTYPE;
  q record;
  v_start timestamptz;
  v_discount integer;
BEGIN
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND OR s.state NOT IN ('pending', 'active') THEN
    RAISE EXCEPTION 'Subscription is not renewable' USING ERRCODE = 'P0003';
  END IF;
  IF s.state = 'pending' THEN
    SELECT r.expires_at INTO v_start FROM public.ad_subscription_periods sp
      JOIN public.ad_reservations r ON r.purchase_id = sp.purchase_id
      WHERE sp.subscription_id = s.id AND sp.period_number = 1
        AND r.status = 'held' AND r.hold_expires_at > clock_timestamp();
  ELSE
    v_start := s.paid_through;
  END IF;
  IF v_start IS NULL OR v_start <= clock_timestamp() THEN
    RAISE EXCEPTION 'Upcoming billing period unavailable' USING ERRCODE = 'P0003';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.pricing_plans pp
      WHERE pp.id = s.plan_id AND pp.is_purchasable AND pp.billing_model = 'calendar_month') THEN
    RAISE EXCEPTION 'Renewal plan is not purchasable' USING ERRCODE = 'P0003';
  END IF;
  SELECT p.* INTO rate FROM public.pricing p WHERE p.plan_id = s.plan_id
    AND p.valid_from <= v_start AND (p.valid_until IS NULL OR p.valid_until > v_start)
    ORDER BY p.valid_from DESC, p.created_at DESC, p.id DESC LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'No price for upcoming billing period' USING ERRCODE = 'P0003'; END IF;
  IF s.cadence = 'annual' THEN
    SELECT d.discount_basis_points INTO v_discount FROM public.ad_annual_discount d WHERE d.singleton FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Annual discount is not configured' USING ERRCODE = 'P0003'; END IF;
  END IF;
  SELECT * INTO t FROM public.ad_recurring_terms WHERE active FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Recurring payment terms are not configured' USING ERRCODE = 'P0003'; END IF;
  SELECT * INTO q FROM lavairan_private.calendar_subscription_quote(v_start, rate.price_cents, s.cadence, v_discount);
  RETURN QUERY SELECT q.starts_at, q.expires_at, q.price_cents, rate.id, v_discount, t.version, t.terms;
END
$$;
REVOKE ALL ON FUNCTION lavairan_private.calendar_ad_renewal_quote(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.get_ad_renewal_quote(p_subscription_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
  q record;
BEGIN
  IF auth.uid() IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND OR s.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO q FROM lavairan_private.calendar_ad_renewal_quote(s.id);
  RETURN jsonb_build_object('starts_at', q.starts_at, 'expires_at', q.expires_at,
    'amount_cents', q.amount_cents, 'cadence', s.cadence,
    'terms_version', q.terms_version, 'terms', q.terms_text);
END
$$;
REVOKE ALL ON FUNCTION public.get_ad_renewal_quote(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_ad_renewal_quote(uuid) TO authenticated;

CREATE FUNCTION public.set_ad_auto_renewal(p_subscription_id uuid, p_enabled boolean,
  p_consent_version text DEFAULT NULL, p_amount_cents integer DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
  q record;
  v_event uuid;
  v_version text;
  v_amount integer;
BEGIN
  IF auth.uid() IS NULL OR NOT lavairan_private.active_customer() OR p_enabled IS NULL THEN
    RAISE EXCEPTION 'Active customer and renewal preference required' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND OR s.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.advertisements WHERE id = s.ad_id FOR UPDATE;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id FOR UPDATE;
  IF NOT lavairan_private.active_customer() OR s.state NOT IN ('pending', 'active') THEN
    RAISE EXCEPTION 'Subscription is not renewable' USING ERRCODE = 'P0003';
  END IF;
  IF p_enabled THEN
    IF NULLIF(btrim(p_consent_version), '') IS NULL OR p_amount_cents IS NULL OR p_amount_cents <= 0 THEN
      RAISE EXCEPTION 'Explicit recurring amount and terms consent are required' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO q FROM lavairan_private.calendar_ad_renewal_quote(s.id);
    IF p_amount_cents IS DISTINCT FROM q.amount_cents OR p_consent_version IS DISTINCT FROM q.terms_version THEN
      RAISE EXCEPTION 'Recurring quote changed; review and consent again' USING ERRCODE = 'P0003';
    END IF;
    INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action,
      consent_version, terms_text, amount_cents, cadence)
      VALUES (s.id, s.owner_id, 'granted', q.terms_version, q.terms_text, q.amount_cents, s.cadence)
      RETURNING id INTO v_event;
    v_version := q.terms_version;
    v_amount := q.amount_cents;
  ELSE
    INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
      VALUES (s.id, s.owner_id, 'revoked');
  END IF;
  UPDATE public.ad_subscriptions SET auto_renew = p_enabled,
    recurring_consent_at = CASE WHEN p_enabled THEN clock_timestamp() ELSE NULL END,
    recurring_consent_version = v_version,
    recurring_consent_amount_cents = v_amount,
    recurring_consent_event_id = v_event
    WHERE id = s.id;
END
$$;
REVOKE ALL ON FUNCTION public.set_ad_auto_renewal(uuid, boolean, text, integer)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_ad_auto_renewal(uuid, boolean, text, integer) TO authenticated;

CREATE FUNCTION public.cancel_calendar_ad_subscription(p_subscription_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE s public.ad_subscriptions%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising cancellation requires read committed isolation' USING ERRCODE = '25001';
  END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND OR s.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.advertisements WHERE id = s.ad_id FOR UPDATE;
  PERFORM 1 FROM public.ad_positions pos WHERE pos.id IN (
    SELECT r.position_id FROM public.ad_reservations r
    JOIN public.ad_subscription_periods sp ON sp.purchase_id = r.purchase_id
    WHERE sp.subscription_id = s.id AND r.status = 'held'
  ) ORDER BY pos.id FOR UPDATE;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id FOR UPDATE;
  IF NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF s.state = 'cancelled' THEN RETURN; END IF;
  IF s.state NOT IN ('pending', 'active') THEN
    RAISE EXCEPTION 'Subscription cannot be cancelled' USING ERRCODE = 'P0003';
  END IF;
  UPDATE public.ad_reservations r SET status = 'cancelled'
    FROM public.ad_subscription_periods sp
    WHERE sp.subscription_id = s.id AND sp.purchase_id = r.purchase_id AND r.status = 'held';
  UPDATE public.ad_subscriptions SET state = 'cancelled', cancelled_at = clock_timestamp(),
    auto_renew = false, recurring_consent_at = NULL, recurring_consent_version = NULL,
    recurring_consent_amount_cents = NULL, recurring_consent_event_id = NULL WHERE id = s.id;
  INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
    VALUES (s.id, s.owner_id, 'revoked');
  INSERT INTO public.audit_logs(actor_user_id, action, resource_type, resource_id)
    VALUES (s.owner_id, 'subscription_cancelled', 'ad_subscription', s.id);
END
$$;
REVOKE ALL ON FUNCTION public.cancel_calendar_ad_subscription(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_calendar_ad_subscription(uuid) TO authenticated;

CREATE FUNCTION public.reserve_calendar_ad_renewal(p_subscription_id uuid)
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
      AND r.category_id IS NOT DISTINCT FROM previous.category_id AND r.lane = previous.lane
      AND r.starts_at < quote.expires_at AND r.expires_at > quote.starts_at
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
      AND (previous.coverage = 'nationwide' OR r.covered_states && previous.covered_states)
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
REVOKE ALL ON FUNCTION public.reserve_calendar_ad_renewal(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reserve_calendar_ad_renewal(uuid) TO service_role;

CREATE FUNCTION public.get_calendar_ad_charge(p_purchase_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  sp public.ad_subscription_periods%ROWTYPE;
  s public.ad_subscriptions%ROWTYPE;
  r public.ad_reservations%ROWTYPE;
  p public.ad_purchases%ROWTYPE;
  v_now timestamptz := clock_timestamp();
BEGIN
  SELECT * INTO sp FROM public.ad_subscription_periods WHERE purchase_id = p_purchase_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Calendar purchase not found' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = sp.subscription_id;
  SELECT * INTO r FROM public.ad_reservations WHERE purchase_id = p_purchase_id;
  SELECT * INTO p FROM public.ad_purchases WHERE id = p_purchase_id;
  IF r.id IS NULL OR p.id IS NULL OR s.id IS NULL OR r.status <> 'held'
    OR r.hold_expires_at <= v_now OR p.payment_verified OR NOT p.inventory_managed
    OR p.owner_id IS DISTINCT FROM s.owner_id OR p.ad_id IS DISTINCT FROM s.ad_id
    OR p.plan_id IS DISTINCT FROM s.plan_id OR p.plan_id IS DISTINCT FROM r.plan_id
    OR p.price_cents_paid IS DISTINCT FROM r.price_cents OR p.quantity <> 1
    OR p.starts_at IS DISTINCT FROM r.starts_at OR p.expires_at IS DISTINCT FROM r.expires_at
    OR NOT EXISTS (SELECT 1 FROM public.pricing rate WHERE rate.id = r.pricing_id AND rate.plan_id = r.plan_id
      AND rate.valid_from <= (CASE WHEN sp.period_number = 1 THEN v_now ELSE r.starts_at END)
      AND (rate.valid_until IS NULL OR rate.valid_until >
        (CASE WHEN sp.period_number = 1 THEN v_now ELSE r.starts_at END)))
    OR NOT lavairan_private.profile_active(s.owner_id)
    OR NOT EXISTS (SELECT 1 FROM public.advertisements a
      WHERE a.id = s.ad_id AND a.owner_id = s.owner_id AND a.content_status <> 'suspended')
    OR (sp.period_number = 1 AND (s.state <> 'pending'
      OR (r.starts_at AT TIME ZONE 'America/New_York')::date
        IS DISTINCT FROM (v_now AT TIME ZONE 'America/New_York')::date))
    OR (sp.period_number > 1 AND (s.state <> 'active' OR NOT s.auto_renew
      OR s.recurring_consent_at IS NULL OR s.paid_through IS DISTINCT FROM r.starts_at
      OR sp.consent_event_id IS DISTINCT FROM s.recurring_consent_event_id
      OR s.recurring_consent_amount_cents IS DISTINCT FROM r.price_cents
      OR NOT EXISTS (SELECT 1 FROM public.ad_recurring_terms t
        WHERE t.version = s.recurring_consent_version AND t.active)
      OR v_now < r.starts_at)) THEN
    RAISE EXCEPTION 'Charge is not currently authorized' USING ERRCODE = 'P0003';
  END IF;
  RETURN jsonb_build_object('purchase_id', p.id, 'subscription_id', s.id, 'owner_id', s.owner_id,
    'amount_cents', p.price_cents_paid, 'starts_at', r.starts_at, 'expires_at', r.expires_at,
    'hold_expires_at', r.hold_expires_at, 'renewal', sp.period_number > 1);
END
$$;
REVOKE ALL ON FUNCTION public.get_calendar_ad_charge(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_calendar_ad_charge(uuid) TO service_role;

-- Keep the existing verifier for all fixed-day and legacy purchases.
ALTER FUNCTION public.verify_ad_purchase(uuid, text) RENAME TO verify_ad_purchase_006;
ALTER FUNCTION public.verify_ad_purchase_006(uuid, text) SET SCHEMA lavairan_private;
REVOKE ALL ON FUNCTION lavairan_private.verify_ad_purchase_006(uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.verify_ad_purchase(p_purchase_id uuid, p_idempotency_key text)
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
          AND other.category_id IS NOT DISTINCT FROM r.category_id AND other.lane = r.lane
          AND other.starts_at < quote.expires_at AND other.expires_at > quote.starts_at
          AND (other.status = 'confirmed' OR (other.status = 'held' AND other.hold_expires_at > clock_timestamp()))
          AND (r.coverage = 'nationwide' OR other.covered_states && r.covered_states)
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
REVOKE ALL ON FUNCTION public.verify_ad_purchase(uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.verify_ad_purchase(uuid, text) TO service_role;

CREATE FUNCTION public.expire_calendar_ad_subscriptions()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  candidate record;
  s public.ad_subscriptions%ROWTYPE;
  v_count integer := 0;
BEGIN
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising expiry requires read committed isolation' USING ERRCODE = '25001';
  END IF;
  FOR candidate IN SELECT id, ad_id FROM public.ad_subscriptions
    WHERE state IN ('active', 'cancelled') AND paid_through <= clock_timestamp()
    ORDER BY ad_id, id
  LOOP
    PERFORM 1 FROM public.advertisements WHERE id = candidate.ad_id FOR UPDATE;
    PERFORM 1 FROM public.ad_positions pos WHERE pos.id IN (
      SELECT r.position_id FROM public.ad_reservations r
      JOIN public.ad_subscription_periods sp ON sp.purchase_id = r.purchase_id
      WHERE sp.subscription_id = candidate.id
        AND (r.status = 'held' OR r.expires_at <= clock_timestamp())
    ) ORDER BY pos.id FOR UPDATE;
    SELECT * INTO s FROM public.ad_subscriptions WHERE id = candidate.id FOR UPDATE;
    IF s.state IN ('active', 'cancelled') AND s.paid_through <= clock_timestamp()
      AND NOT (s.state = 'active' AND s.auto_renew AND s.recurring_consent_at IS NOT NULL
        AND EXISTS (
          SELECT 1 FROM public.ad_subscription_periods sp JOIN public.ad_reservations r
            ON r.purchase_id = sp.purchase_id
          WHERE sp.subscription_id = s.id AND r.starts_at = s.paid_through
            AND r.status = 'held' AND r.hold_expires_at > clock_timestamp()
            AND sp.consent_event_id = s.recurring_consent_event_id
            AND r.price_cents = s.recurring_consent_amount_cents
            AND EXISTS (SELECT 1 FROM public.ad_recurring_terms t
              WHERE t.version = s.recurring_consent_version AND t.active)
        )) THEN
      UPDATE public.ad_reservations r SET status = 'expired'
        FROM public.ad_subscription_periods sp
        WHERE sp.subscription_id = s.id AND sp.purchase_id = r.purchase_id
          AND (r.status = 'held' OR (r.status = 'confirmed' AND r.expires_at <= clock_timestamp()));
      UPDATE public.ad_purchases p SET is_active = false
        FROM public.ad_subscription_periods sp
        WHERE sp.subscription_id = s.id AND sp.purchase_id = p.id AND p.expires_at <= clock_timestamp();
      UPDATE public.ad_subscriptions SET state = 'expired', auto_renew = false WHERE id = s.id;
      v_count := v_count + 1;
    END IF;
  END LOOP;
  RETURN v_count;
END
$$;
REVOKE ALL ON FUNCTION public.expire_calendar_ad_subscriptions() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.expire_calendar_ad_subscriptions() TO service_role;

COMMIT;
