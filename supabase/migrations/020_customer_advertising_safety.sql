BEGIN;

ALTER TABLE public.ad_purchases
  ADD COLUMN source_complimentary_grant_id uuid
    REFERENCES public.complimentary_ad_grants(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX ad_purchases_one_verified_complimentary_conversion
  ON public.ad_purchases(source_complimentary_grant_id)
  WHERE source_complimentary_grant_id IS NOT NULL AND payment_verified;

CREATE FUNCTION lavairan_private.guard_complimentary_conversion_purchase()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_grant public.complimentary_ad_grants%ROWTYPE;
BEGIN
  IF NEW.source_complimentary_grant_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT * INTO v_grant FROM public.complimentary_ad_grants
  WHERE id = NEW.source_complimentary_grant_id FOR UPDATE;
  IF NOT FOUND OR v_grant.status <> 'active'
    OR v_grant.owner_id IS DISTINCT FROM NEW.owner_id
    OR v_grant.ad_id IS DISTINCT FROM NEW.ad_id THEN
    RAISE EXCEPTION 'A current matching complimentary grant is required for conversion'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_complimentary_conversion_purchase
  BEFORE INSERT OR UPDATE OF source_complimentary_grant_id ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_complimentary_conversion_purchase();
REVOKE ALL ON FUNCTION lavairan_private.guard_complimentary_conversion_purchase()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION lavairan_private.guard_complimentary_ad_configuration()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT lavairan_private.is_admin()
    AND EXISTS (SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.ad_id = OLD.id AND g.status = 'active')
    AND (NEW.placement_type, NEW.ad_size, NEW.rotation_strategy, NEW.is_nationwide,
      NEW.region_id, NEW.state_id, NEW.category_id)
      IS DISTINCT FROM
      (OLD.placement_type, OLD.ad_size, OLD.rotation_strategy, OLD.is_nationwide,
      OLD.region_id, OLD.state_id, OLD.category_id) THEN
    RAISE EXCEPTION 'An active complimentary placement cannot be changed before conversion'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_complimentary_ad_configuration
  BEFORE UPDATE OF placement_type, ad_size, rotation_strategy, is_nationwide,
    region_id, state_id, category_id ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_complimentary_ad_configuration();
REVOKE ALL ON FUNCTION lavairan_private.guard_complimentary_ad_configuration()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION lavairan_private.guard_reservation_complimentary_capacity()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_source_grant uuid;
  v_grant public.complimentary_ad_grants%ROWTYPE;
BEGIN
  IF NEW.status IN ('held', 'confirmed') THEN
    PERFORM 1 FROM public.ad_positions WHERE id = NEW.position_id FOR UPDATE;
    SELECT source_complimentary_grant_id INTO v_source_grant
    FROM public.ad_purchases WHERE id = NEW.purchase_id;

    IF v_source_grant IS NOT NULL THEN
      SELECT * INTO v_grant FROM public.complimentary_ad_grants
      WHERE id = v_source_grant FOR UPDATE;
      IF NOT FOUND OR v_grant.owner_id IS DISTINCT FROM NEW.owner_id
        OR v_grant.ad_id IS DISTINCT FROM NEW.ad_id
        OR v_grant.position_id IS DISTINCT FROM NEW.position_id
        OR v_grant.category_id IS DISTINCT FROM NEW.category_id
        OR v_grant.lane IS DISTINCT FROM NEW.lane
        OR v_grant.coverage IS DISTINCT FROM NEW.coverage
        OR v_grant.covered_states IS DISTINCT FROM NEW.covered_states
        OR v_grant.page IS DISTINCT FROM NEW.page
        OR v_grant.position_type IS DISTINCT FROM NEW.position_type
        OR v_grant.ad_size IS DISTINCT FROM NEW.ad_size
        OR v_grant.strategy IS DISTINCT FROM NEW.strategy
        OR NOT (
          v_grant.status = 'active'
          OR (v_grant.status = 'cancelled'
            AND v_grant.cancellation_reason = 'Converted by verified payment ' || NEW.purchase_id::text
            AND EXISTS (SELECT 1 FROM public.ad_purchases p
              WHERE p.id = NEW.purchase_id AND p.payment_verified))
        ) THEN
        RAISE EXCEPTION 'Paid reservation does not match its complimentary grant'
          USING ERRCODE = '23514';
      END IF;
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.position_id = NEW.position_id
        AND g.category_id IS NOT DISTINCT FROM NEW.category_id
        AND g.status = 'active' AND g.id IS DISTINCT FROM v_source_grant
        AND g.starts_at < NEW.expires_at AND g.expires_at > NEW.starts_at
        AND lavairan_private.ad_capacity_conflicts(
          NEW.coverage, NEW.covered_states, NEW.lane,
          g.coverage, g.covered_states, g.lane
        )
    ) THEN
      RAISE EXCEPTION 'Complimentary advertising already occupies this capacity'
        USING ERRCODE = 'P0003';
    END IF;
  END IF;
  RETURN NEW;
END
$$;

CREATE FUNCTION lavairan_private.finish_complimentary_conversion()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF NEW.payment_verified AND NOT OLD.payment_verified
    AND NEW.source_complimentary_grant_id IS NOT NULL THEN
    UPDATE public.complimentary_ad_grants SET
      status = 'cancelled',
      cancelled_at = clock_timestamp(),
      cancellation_reason = 'Converted by verified payment ' || NEW.id::text
    WHERE id = NEW.source_complimentary_grant_id AND status = 'active';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER finish_complimentary_conversion
  AFTER UPDATE OF payment_verified ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.finish_complimentary_conversion();
REVOKE ALL ON FUNCTION lavairan_private.finish_complimentary_conversion()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION lavairan_private.flag_uncertain_ad_payment()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF NEW.status IN ('uncertain', 'reconciliation_required')
    AND OLD.status IS DISTINCT FROM NEW.status THEN
    INSERT INTO public.admin_customer_payment_reconciliation(
      customer_user_id, payment_attempt_id, flag_type, reason
    ) VALUES (
      NEW.owner_id, NEW.id, 'uncertain',
      'Payment attempt requires administrator reconciliation ('
        || NEW.status || ').'
    ) ON CONFLICT DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER flag_uncertain_ad_payment
  AFTER UPDATE OF status ON public.ad_payment_attempts
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.flag_uncertain_ad_payment();
REVOKE ALL ON FUNCTION lavairan_private.flag_uncertain_ad_payment()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.set_customer_ad_status(
  p_ad_id uuid, p_status public.content_status
) RETURNS uuid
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
  IF p_status = 'published'
    AND NOT lavairan_private.ad_currently_paid(v_ad.id, v_owner)
    AND NOT EXISTS (
      SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.ad_id = v_ad.id AND g.owner_id = v_owner AND g.status = 'active'
        AND g.starts_at <= clock_timestamp() AND g.expires_at > clock_timestamp()
    ) THEN
    RAISE EXCEPTION 'An active verified payment or complimentary grant is required before publication'
      USING ERRCODE = '42501';
  END IF;
  UPDATE public.advertisements SET
    content_status = p_status,
    published_at = CASE WHEN p_status = 'published' THEN COALESCE(published_at, now()) ELSE NULL END
  WHERE id = v_ad.id;
  RETURN v_ad.id;
END
$$;
REVOKE ALL ON FUNCTION public.set_customer_ad_status(uuid, public.content_status)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_customer_ad_status(uuid, public.content_status)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.set_ad_auto_renewal(
  p_subscription_id uuid, p_enabled boolean,
  p_consent_version text DEFAULT NULL, p_amount_cents integer DEFAULT NULL
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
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
    IF EXISTS (SELECT 1 FROM public.advertisements
      WHERE id = s.ad_id AND content_status = 'suspended') THEN
      RAISE EXCEPTION 'An administrator-suspended advertisement cannot renew'
        USING ERRCODE = '42501';
    END IF;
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
    IF s.recurring_consent_at IS NOT NULL THEN
      INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
        VALUES (s.id, s.owner_id, 'revoked');
    END IF;
    UPDATE public.ad_reservations r SET status = 'cancelled'
    FROM public.ad_subscription_periods period
    JOIN public.ad_purchases p ON p.id = period.purchase_id
    WHERE period.subscription_id = s.id AND period.period_number > 1
      AND r.purchase_id = period.purchase_id AND r.status = 'held'
      AND NOT p.payment_verified
      AND NOT EXISTS (SELECT 1 FROM public.ad_payment_attempts attempt
        WHERE attempt.purchase_id = p.id
          AND attempt.status IN ('processing', 'uncertain', 'reconciliation_required'));
    UPDATE public.ad_purchases p SET is_active = false
    FROM public.ad_subscription_periods period
    JOIN public.ad_reservations r ON r.purchase_id = period.purchase_id
    WHERE period.subscription_id = s.id AND period.period_number > 1
      AND p.id = period.purchase_id AND NOT p.payment_verified
      AND r.status = 'cancelled';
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
GRANT EXECUTE ON FUNCTION public.set_ad_auto_renewal(uuid, boolean, text, integer)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.cancel_calendar_ad_subscription(p_subscription_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising cancellation requires read committed isolation'
      USING ERRCODE = '25001';
  END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND OR s.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.advertisements WHERE id = s.ad_id FOR UPDATE;
  PERFORM 1 FROM public.ad_positions pos WHERE pos.id IN (
    SELECT r.position_id FROM public.ad_reservations r
    JOIN public.ad_subscription_periods period ON period.purchase_id = r.purchase_id
    WHERE period.subscription_id = s.id AND r.status = 'held'
  ) ORDER BY pos.id FOR UPDATE;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id FOR UPDATE;
  IF s.state = 'cancelled' THEN RETURN; END IF;
  IF s.state NOT IN ('pending', 'active') THEN
    RAISE EXCEPTION 'Subscription cannot be cancelled' USING ERRCODE = 'P0003';
  END IF;

  PERFORM public.set_ad_auto_renewal(s.id, false, NULL, NULL);
  UPDATE public.ad_reservations r SET status = 'cancelled'
  FROM public.ad_subscription_periods period
  WHERE period.subscription_id = s.id AND period.purchase_id = r.purchase_id
    AND r.status = 'held'
    AND NOT EXISTS (SELECT 1 FROM public.ad_payment_attempts attempt
      WHERE attempt.purchase_id = r.purchase_id
        AND attempt.status IN ('processing', 'uncertain', 'reconciliation_required'));
  UPDATE public.ad_subscriptions SET state = 'cancelled',
    cancelled_at = COALESCE(cancelled_at, clock_timestamp())
  WHERE id = s.id;
  INSERT INTO public.audit_logs(actor_user_id, action, resource_type, resource_id)
    VALUES (s.owner_id, 'subscription_cancelled', 'ad_subscription', s.id);
END
$$;
REVOKE ALL ON FUNCTION public.cancel_calendar_ad_subscription(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_calendar_ad_subscription(uuid)
  TO authenticated;

CREATE FUNCTION public.cancel_calendar_ad_subscription_immediately(
  p_subscription_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
  v_now timestamptz := clock_timestamp();
BEGIN
  IF auth.uid() IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising cancellation requires read committed isolation'
      USING ERRCODE = '25001';
  END IF;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id;
  IF NOT FOUND OR s.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Subscription unavailable' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM public.advertisements WHERE id = s.ad_id FOR UPDATE;
  PERFORM 1 FROM public.ad_positions pos WHERE pos.id IN (
    SELECT r.position_id FROM public.ad_reservations r
    JOIN public.ad_subscription_periods period ON period.purchase_id = r.purchase_id
    WHERE period.subscription_id = s.id AND r.status IN ('held', 'confirmed')
  ) ORDER BY pos.id FOR UPDATE;
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id FOR UPDATE;
  IF s.state = 'cancelled' THEN
    RETURN jsonb_build_object('success', true, 'already_cancelled', true);
  END IF;
  IF s.state NOT IN ('pending', 'active') THEN
    RAISE EXCEPTION 'Subscription cannot be cancelled' USING ERRCODE = 'P0003';
  END IF;

  IF s.recurring_consent_at IS NOT NULL THEN
    INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
      VALUES (s.id, s.owner_id, 'revoked');
  END IF;
  UPDATE public.ad_reservations r SET status = 'cancelled'
  FROM public.ad_subscription_periods period
  WHERE period.subscription_id = s.id AND period.purchase_id = r.purchase_id
    AND (r.status = 'held' OR (r.status = 'confirmed' AND r.expires_at > v_now));
  UPDATE public.ad_purchases p SET is_active = false
  WHERE p.is_active AND EXISTS (
    SELECT 1 FROM public.ad_subscription_periods period
    JOIN public.ad_reservations r ON r.purchase_id = period.purchase_id
    WHERE period.subscription_id = s.id AND period.purchase_id = p.id
      AND r.status = 'cancelled' AND r.expires_at > v_now
  );
  UPDATE public.ad_subscriptions SET state = 'cancelled', cancelled_at = v_now,
    auto_renew = false, recurring_consent_at = NULL, recurring_consent_version = NULL,
    recurring_consent_amount_cents = NULL, recurring_consent_event_id = NULL
  WHERE id = s.id;
  UPDATE public.advertisements SET content_status = 'draft', published_at = NULL, updated_at = v_now
  WHERE id = s.ad_id AND content_status <> 'suspended'
    AND NOT lavairan_private.ad_currently_paid(s.ad_id, s.owner_id)
    AND NOT EXISTS (
      SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.ad_id = s.ad_id AND g.owner_id = s.owner_id AND g.status = 'active'
        AND g.starts_at <= v_now AND g.expires_at > v_now
    );
  INSERT INTO public.audit_logs(actor_user_id, action, resource_type, resource_id, details)
    VALUES (s.owner_id, 'subscription_cancelled_immediately', 'ad_subscription', s.id,
      jsonb_build_object('paid_entitlement_ends_at', v_now, 'refund_issued', false));
  RETURN jsonb_build_object('success', true, 'paid_entitlement_ends_at', v_now,
    'refund_issued', false);
END
$$;
REVOKE ALL ON FUNCTION public.cancel_calendar_ad_subscription_immediately(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_calendar_ad_subscription_immediately(uuid)
  TO authenticated;

CREATE FUNCTION public.start_complimentary_ad_conversion(
  p_grant_id uuid, p_plan_id uuid, p_cadence text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_owner uuid := auth.uid();
  v_ad public.advertisements%ROWTYPE;
  v_position public.ad_positions%ROWTYPE;
  v_grant public.complimentary_ad_grants%ROWTYPE;
  v_dimension public.ad_pricing_dimensions%ROWTYPE;
  v_plan public.pricing_plans%ROWTYPE;
  v_rate public.pricing%ROWTYPE;
  v_quote record;
  v_existing public.ad_purchases%ROWTYPE;
  v_existing_status text;
  v_start timestamptz := clock_timestamp();
  v_end timestamptz;
  v_price integer;
  v_hold integer;
  v_discount integer;
  v_purchase uuid;
  v_subscription uuid;
BEGIN
  IF v_owner IS NULL OR NOT lavairan_private.active_customer() THEN
    RAISE EXCEPTION 'Active customer required' USING ERRCODE = '42501';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Advertising reservations require read committed isolation'
      USING ERRCODE = '25001';
  END IF;
  SELECT * INTO v_grant FROM public.complimentary_ad_grants WHERE id = p_grant_id;
  IF NOT FOUND OR v_grant.owner_id IS DISTINCT FROM v_owner THEN
    RAISE EXCEPTION 'Complimentary placement unavailable' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_ad FROM public.advertisements WHERE id = v_grant.ad_id FOR UPDATE;
  SELECT * INTO v_position FROM public.ad_positions WHERE id = v_grant.position_id FOR UPDATE;
  SELECT * INTO v_grant FROM public.complimentary_ad_grants WHERE id = p_grant_id FOR UPDATE;
  IF NOT lavairan_private.active_customer() OR v_grant.owner_id IS DISTINCT FROM v_owner
    OR v_grant.status <> 'active' OR v_grant.starts_at > v_start OR v_grant.expires_at <= v_start
    OR v_ad.owner_id IS DISTINCT FROM v_owner OR v_ad.content_status = 'suspended'
    OR NOT v_position.enabled
    OR v_position.page IS DISTINCT FROM v_grant.page
    OR v_position.position_type IS DISTINCT FROM v_grant.position_type
    OR v_position.strategy IS DISTINCT FROM v_grant.strategy
    OR v_position.ad_size IS DISTINCT FROM v_grant.ad_size
    OR v_ad.placement_type::text IS DISTINCT FROM v_grant.page
    OR v_ad.ad_size IS DISTINCT FROM v_grant.ad_size
    OR v_ad.rotation_strategy IS DISTINCT FROM v_grant.strategy
    OR v_ad.category_id IS DISTINCT FROM v_grant.category_id
    OR v_ad.region_id IS DISTINCT FROM v_grant.region_id
    OR v_ad.state_id IS DISTINCT FROM v_grant.state_id
    OR v_ad.is_nationwide IS DISTINCT FROM (v_grant.coverage = 'nationwide') THEN
    RAISE EXCEPTION 'Complimentary placement is no longer eligible for conversion'
      USING ERRCODE = 'P0003';
  END IF;
  IF p_cadence IS NULL OR p_cadence NOT IN ('fixed', 'monthly', 'annual') THEN
    RAISE EXCEPTION 'Invalid paid advertising cadence' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_existing FROM public.ad_purchases
  WHERE source_complimentary_grant_id = p_grant_id
  ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF FOUND THEN
    IF v_existing.payment_verified THEN
      RAISE EXCEPTION 'Complimentary grant has already been converted'
        USING ERRCODE = '23505';
    END IF;
    SELECT attempt.status INTO v_existing_status
    FROM public.ad_payment_attempts attempt WHERE attempt.purchase_id = v_existing.id;
    IF v_existing_status IN ('uncertain', 'reconciliation_required', 'processing', 'pending', 'initializing') THEN
      RETURN v_existing.id;
    END IF;
    IF EXISTS (SELECT 1 FROM public.ad_reservations r
      WHERE r.purchase_id = v_existing.id AND r.status = 'held'
        AND r.hold_expires_at > v_start) AND v_existing_status IS NULL THEN
      RETURN v_existing.id;
    END IF;
    IF v_existing_status IN ('failed', 'declined', 'cancelled', 'expired')
      OR (v_existing_status IS NULL AND EXISTS (
        SELECT 1 FROM public.ad_reservations r
        WHERE r.purchase_id = v_existing.id AND r.status = 'held'
          AND r.hold_expires_at <= v_start
      )) THEN
      UPDATE public.ad_reservations SET status = 'cancelled'
      WHERE purchase_id = v_existing.id AND status = 'held';
      UPDATE public.ad_purchases SET is_active = false WHERE id = v_existing.id;
    END IF;
  END IF;

  SELECT * INTO v_plan FROM public.pricing_plans
  WHERE id = p_plan_id AND is_purchasable FOR SHARE;
  IF NOT FOUND OR NOT EXISTS (
    SELECT 1 FROM public.product_types pt
    WHERE pt.id = v_plan.product_type_id AND pt.name = 'Advertisement'
  ) THEN
    RAISE EXCEPTION 'No current paid plan matches this complimentary placement'
      USING ERRCODE = 'P0003';
  END IF;
  IF (v_plan.billing_model = 'fixed_days' AND p_cadence <> 'fixed')
    OR (v_plan.billing_model = 'calendar_month' AND p_cadence NOT IN ('monthly', 'annual')) THEN
    RAISE EXCEPTION 'Paid cadence does not match the configured plan'
      USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_dimension FROM public.ad_pricing_dimensions d
  WHERE d.plan_id = p_plan_id AND d.page = v_grant.page
    AND d.position_type = v_grant.position_type AND d.ad_size = v_grant.ad_size
    AND d.coverage = v_grant.coverage AND d.strategy = v_grant.strategy
    AND ((v_plan.billing_model = 'fixed_days' AND d.duration_days = v_plan.billing_period)
      OR (v_plan.billing_model = 'calendar_month' AND d.duration_days IS NULL));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No paid placement configuration matches this grant'
      USING ERRCODE = 'P0003';
  END IF;
  SELECT * INTO v_rate FROM public.pricing
  WHERE plan_id = p_plan_id AND valid_from <= v_start
    AND (valid_until IS NULL OR valid_until > v_start)
  ORDER BY valid_from DESC, created_at DESC, id DESC LIMIT 1 FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No current paid price is configured for this placement'
      USING ERRCODE = 'P0003';
  END IF;
  SELECT hold_seconds INTO STRICT v_hold FROM public.ad_checkout_settings WHERE singleton;
  IF v_plan.billing_model = 'fixed_days' THEN
    v_end := v_start + v_dimension.duration_days * interval '24 hours';
    v_price := v_rate.price_cents;
  ELSE
    IF p_cadence = 'annual' THEN
      SELECT discount_basis_points INTO v_discount
      FROM public.ad_annual_discount WHERE singleton FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Annual discount is not configured' USING ERRCODE = 'P0003';
      END IF;
    END IF;
    SELECT * INTO v_quote FROM lavairan_private.calendar_subscription_quote(
      v_start, v_rate.price_cents, p_cadence, v_discount);
    v_start := v_quote.starts_at;
    v_end := v_quote.expires_at;
    v_price := v_quote.price_cents;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.ad_reservations r
    WHERE r.position_id = v_position.id
      AND r.category_id IS NOT DISTINCT FROM v_grant.category_id
      AND r.starts_at < v_end AND r.expires_at > v_start
      AND (r.status = 'confirmed' OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
      AND lavairan_private.ad_capacity_conflicts(
        v_grant.coverage, v_grant.covered_states, v_grant.lane,
        r.coverage, r.covered_states, r.lane)
  ) OR EXISTS (
    SELECT 1 FROM public.complimentary_ad_grants other
    WHERE other.position_id = v_position.id AND other.id <> v_grant.id
      AND other.category_id IS NOT DISTINCT FROM v_grant.category_id
      AND other.status = 'active' AND other.starts_at < v_end AND other.expires_at > v_start
      AND lavairan_private.ad_capacity_conflicts(
        v_grant.coverage, v_grant.covered_states, v_grant.lane,
        other.coverage, other.covered_states, other.lane)
  ) THEN
    RAISE EXCEPTION 'Paid conversion capacity is no longer available'
      USING ERRCODE = 'P0003';
  END IF;

  IF v_plan.billing_model = 'calendar_month' THEN
    INSERT INTO public.ad_subscriptions(ad_id, owner_id, plan_id, cadence)
    VALUES (v_ad.id, v_owner, p_plan_id, p_cadence)
    RETURNING id INTO v_subscription;
  END IF;
  INSERT INTO public.ad_purchases(
    ad_id, owner_id, plan_id, price_cents_paid, quantity, starts_at, expires_at,
    inventory_managed, source_complimentary_grant_id
  ) VALUES (
    v_ad.id, v_owner, p_plan_id, v_price,
    1, v_start, v_end, true, v_grant.id
  ) RETURNING id INTO v_purchase;
  INSERT INTO public.ad_reservations(
    purchase_id, ad_id, owner_id, position_id, category_id, region_id, state_id,
    covered_states, lane, starts_at, expires_at, hold_expires_at, pricing_id,
    plan_id, price_cents, duration_days, page, position_type, ad_size, coverage,
    strategy, period_kind
  ) VALUES (
    v_purchase, v_ad.id, v_owner, v_position.id, v_grant.category_id,
    v_grant.region_id, v_grant.state_id, v_grant.covered_states, v_grant.lane,
    v_start, v_end, clock_timestamp() + make_interval(secs => v_hold), v_rate.id,
    p_plan_id, v_price,
    v_dimension.duration_days, v_grant.page, v_grant.position_type, v_grant.ad_size,
    v_grant.coverage, v_grant.strategy,
    CASE WHEN v_plan.billing_model = 'fixed_days' THEN 'fixed_days' ELSE p_cadence END
  );
  IF v_subscription IS NOT NULL THEN
    INSERT INTO public.ad_subscription_periods(
      purchase_id, subscription_id, period_number, discount_basis_points
    ) VALUES (v_purchase, v_subscription, 1, v_discount);
  END IF;
  RETURN v_purchase;
END
$$;
REVOKE ALL ON FUNCTION public.start_complimentary_ad_conversion(uuid, uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.start_complimentary_ad_conversion(uuid, uuid, text)
  TO authenticated;

CREATE FUNCTION public.claim_ad_renewal_charge(p_attempt_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_attempt public.ad_payment_attempts%ROWTYPE;
  v_subscription public.ad_subscriptions%ROWTYPE;
BEGIN
  SELECT * INTO v_attempt FROM public.ad_payment_attempts
  WHERE id = p_attempt_id FOR UPDATE;
  IF NOT FOUND OR v_attempt.operation <> 'renewal' OR v_attempt.status <> 'processing'
    OR v_attempt.subscription_id IS NULL THEN
    RAISE EXCEPTION 'Renewal attempt is unavailable' USING ERRCODE = 'P0003';
  END IF;
  PERFORM 1 FROM public.advertisements
  WHERE id = (SELECT ad_id FROM public.ad_subscriptions WHERE id = v_attempt.subscription_id)
  FOR UPDATE;
  SELECT * INTO v_subscription FROM public.ad_subscriptions
  WHERE id = v_attempt.subscription_id FOR UPDATE;
  IF v_subscription.state <> 'active' OR NOT v_subscription.auto_renew
    OR v_subscription.recurring_consent_at IS NULL
    OR NOT lavairan_private.profile_active(v_subscription.owner_id)
    OR NOT EXISTS (SELECT 1 FROM public.advertisements a
      WHERE a.id = v_subscription.ad_id AND a.owner_id = v_subscription.owner_id
        AND a.content_status <> 'suspended')
    OR NOT EXISTS (SELECT 1 FROM public.ad_reservations r
      JOIN public.ad_subscription_periods period ON period.purchase_id = r.purchase_id
      WHERE period.subscription_id = v_subscription.id
        AND period.purchase_id = v_attempt.purchase_id
        AND period.period_number > 1 AND r.status = 'held'
        AND r.hold_expires_at > clock_timestamp()) THEN
    UPDATE public.ad_payment_attempts SET status = 'cancelled',
      failure_code = 'renewal_cancelled_before_provider_charge',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = v_attempt.id AND status = 'processing';
    RETURN false;
  END IF;
  BEGIN
    PERFORM public.get_calendar_ad_charge(v_attempt.purchase_id);
  EXCEPTION WHEN SQLSTATE 'P0003' THEN
    UPDATE public.ad_payment_attempts SET status = 'cancelled',
      failure_code = 'renewal_not_authorized_before_provider_charge',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = p_attempt_id AND status = 'processing';
    RETURN false;
  END;
  RETURN true;
END
$$;
REVOKE ALL ON FUNCTION public.claim_ad_renewal_charge(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.claim_ad_renewal_charge(uuid) TO service_role;

CREATE FUNCTION public.flag_stale_ad_payment_attempts()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_count integer;
BEGIN
  WITH stale AS (
    SELECT id FROM public.ad_payment_attempts
    WHERE (status = 'pending' AND session_expires_at <= clock_timestamp())
      OR (status = 'processing' AND operation = 'renewal'
        AND created_at <= clock_timestamp() - interval '5 minutes')
    ORDER BY created_at
    FOR UPDATE SKIP LOCKED
    LIMIT 200
  )
  UPDATE public.ad_payment_attempts attempt SET
    status = 'uncertain',
    failure_code = CASE WHEN attempt.operation = 'renewal'
      THEN 'renewal_processing_timeout' ELSE 'checkout_session_expired_unconfirmed' END,
    updated_at = clock_timestamp()
  FROM stale WHERE attempt.id = stale.id;
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END
$$;
REVOKE ALL ON FUNCTION public.flag_stale_ad_payment_attempts()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.flag_stale_ad_payment_attempts() TO postgres;
SELECT cron.schedule(
  'lavairan-stale-ad-payment-attempts',
  '* * * * *',
  'SELECT public.flag_stale_ad_payment_attempts();'
);

CREATE OR REPLACE FUNCTION public.finalize_ad_payment(
  p_attempt_id uuid,
  p_transaction_id text,
  p_transaction_status text,
  p_transaction_type text,
  p_invoice_number text,
  p_amount_cents integer,
  p_currency text,
  p_card_token text,
  p_customer_code text,
  p_card_brand text,
  p_card_last_four text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  a public.ad_payment_attempts%ROWTYPE;
  s public.ad_subscriptions%ROWTYPE;
  result jsonb;
  v_intent text;
BEGIN
  IF p_attempt_id IS NULL OR p_transaction_id IS NULL
    OR p_transaction_id !~ '^[0-9]{1,30}$'
    OR p_transaction_status IS NULL OR p_transaction_status NOT IN ('APPROVED', 'DECLINED')
    OR p_transaction_type IS NULL OR p_invoice_number IS NULL THEN
    RAISE EXCEPTION 'Invalid verified payment result' USING ERRCODE = '22023';
  END IF;
  IF p_card_token IS NOT NULL AND (char_length(p_card_token) > 256 OR p_card_token ~ '[[:space:]]')
    OR p_card_last_four IS NOT NULL AND p_card_last_four !~ '^[0-9]{4}$' THEN
    RAISE EXCEPTION 'Invalid payment method metadata' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO a FROM public.ad_payment_attempts WHERE id = p_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment attempt unavailable' USING ERRCODE = 'P0002'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.ad_purchases p
      WHERE p.id = a.purchase_id AND p.owner_id = a.owner_id)
    OR a.subscription_id IS DISTINCT FROM (
      SELECT period.subscription_id FROM public.ad_subscription_periods period
      WHERE period.purchase_id = a.purchase_id
    ) THEN
    RAISE EXCEPTION 'Payment attempt does not match its purchase' USING ERRCODE = '23514';
  END IF;
  IF a.provider_transaction_id IS NOT NULL AND a.provider_transaction_id <> p_transaction_id THEN
    RAISE EXCEPTION 'Payment attempt already has a different transaction' USING ERRCODE = '23505';
  END IF;
  IF a.status = 'approved' THEN
    IF a.provider_transaction_id = p_transaction_id THEN
      RETURN jsonb_build_object('success', true, 'status', 'approved', 'idempotent', true);
    END IF;
    RAISE EXCEPTION 'Payment attempt already finalized' USING ERRCODE = '23505';
  END IF;
  IF a.status NOT IN ('initializing', 'pending', 'processing', 'declined',
    'cancelled', 'expired', 'uncertain', 'reconciliation_required') THEN
    RAISE EXCEPTION 'Payment attempt cannot be finalized' USING ERRCODE = 'P0003';
  END IF;
  IF p_transaction_status = 'DECLINED' THEN
    IF a.subscription_id IS NOT NULL THEN
      SELECT * INTO s FROM public.ad_subscriptions WHERE id = a.subscription_id FOR UPDATE;
      UPDATE public.ad_subscriptions SET
        state = CASE WHEN EXISTS (
          SELECT 1 FROM public.ad_subscription_periods period
          WHERE period.purchase_id = a.purchase_id AND period.period_number = 1
        ) THEN 'cancelled' ELSE state END,
        cancelled_at = CASE WHEN EXISTS (
          SELECT 1 FROM public.ad_subscription_periods period
          WHERE period.purchase_id = a.purchase_id AND period.period_number = 1
        ) THEN clock_timestamp() ELSE cancelled_at END,
        auto_renew = false,
        recurring_consent_at = NULL,
        recurring_consent_version = NULL,
        recurring_consent_amount_cents = NULL,
        recurring_consent_event_id = NULL
        WHERE id = s.id;
      IF s.recurring_consent_event_id IS NOT NULL THEN
        INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
          VALUES (s.id, s.owner_id, 'revoked');
      END IF;
    END IF;
    UPDATE public.ad_reservations SET status = 'cancelled'
      WHERE purchase_id = a.purchase_id AND status = 'held';
    UPDATE public.ad_payment_attempts SET status = 'declined',
      provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
      checkout_token = NULL, secret_token = NULL, failure_code = 'provider_declined',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
      WHERE id = a.id;
    RETURN jsonb_build_object('success', false, 'status', 'declined');
  END IF;

  v_intent := a.provider || ':' || p_transaction_id;
  IF p_transaction_type <> 'purchase' OR p_invoice_number IS DISTINCT FROM a.invoice_number
    OR p_amount_cents IS DISTINCT FROM a.amount_cents
    OR p_currency IS DISTINCT FROM a.currency THEN
    UPDATE public.ad_purchases SET payment_intent_id = v_intent WHERE id = a.purchase_id;
    INSERT INTO public.ad_payment_reconciliation(purchase_id, idempotency_key, payment_intent_id)
      VALUES (a.purchase_id, a.idempotency_key, v_intent)
      ON CONFLICT (purchase_id) DO NOTHING;
    UPDATE public.ad_payment_attempts SET status = 'reconciliation_required',
      provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
      checkout_token = NULL, secret_token = NULL, failure_code = 'transaction_mismatch',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
      WHERE id = a.id;
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required');
  END IF;

  UPDATE public.ad_purchases SET payment_intent_id = v_intent WHERE id = a.purchase_id;
  result := public.verify_ad_purchase(a.purchase_id, a.idempotency_key);
  IF COALESCE((result->>'success')::boolean, false) IS NOT TRUE THEN
    UPDATE public.ad_payment_attempts SET status = 'reconciliation_required',
      provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
      checkout_token = NULL, secret_token = NULL, failure_code = 'reservation_reconciliation',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
      WHERE id = a.id;
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required');
  END IF;

  IF a.subscription_id IS NOT NULL AND p_card_token IS NOT NULL THEN
    INSERT INTO public.ad_payment_methods(owner_id, provider, customer_code, card_token,
      card_brand, card_last_four, customer_ip)
      VALUES (a.owner_id, a.provider, NULLIF(p_customer_code, ''), p_card_token,
        NULLIF(p_card_brand, ''), p_card_last_four, a.customer_ip)
      ON CONFLICT (owner_id) DO UPDATE SET provider = EXCLUDED.provider,
        customer_code = COALESCE(EXCLUDED.customer_code, public.ad_payment_methods.customer_code),
        card_token = EXCLUDED.card_token,
        card_brand = COALESCE(EXCLUDED.card_brand, public.ad_payment_methods.card_brand),
        card_last_four = COALESCE(EXCLUDED.card_last_four, public.ad_payment_methods.card_last_four),
        customer_ip = EXCLUDED.customer_ip, updated_at = clock_timestamp();
  ELSIF a.subscription_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.ad_payment_methods WHERE owner_id = a.owner_id
  ) THEN
    SELECT * INTO s FROM public.ad_subscriptions WHERE id = a.subscription_id FOR UPDATE;
    IF s.recurring_consent_event_id IS NOT NULL THEN
      UPDATE public.ad_subscriptions SET auto_renew = false,
        recurring_consent_at = NULL, recurring_consent_version = NULL,
        recurring_consent_amount_cents = NULL, recurring_consent_event_id = NULL
        WHERE id = s.id;
      INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
        VALUES (s.id, s.owner_id, 'revoked');
    END IF;
  END IF;

  UPDATE public.ad_payment_attempts SET status = 'approved',
    provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
    card_brand = NULLIF(p_card_brand, ''), card_last_four = p_card_last_four,
    checkout_token = NULL, secret_token = NULL, failure_code = NULL,
    completed_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = a.id;
  RETURN jsonb_build_object('success', true, 'status', 'approved',
    'purchase_id', a.purchase_id, 'verification', result);
END
$$;
REVOKE ALL ON FUNCTION public.finalize_ad_payment(
  uuid, text, text, text, text, integer, text, text, text, text, text
) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.finalize_ad_payment(
  uuid, text, text, text, text, integer, text, text, text, text, text
) TO service_role;

COMMIT;
