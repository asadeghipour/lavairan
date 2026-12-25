BEGIN;

CREATE EXTENSION IF NOT EXISTS pg_cron;

CREATE TABLE public.admin_customer_lifecycle_suspensions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  resource_type text NOT NULL CHECK (resource_type IN (
    'account', 'business', 'business_listing', 'event', 'advertisement'
  )),
  resource_id uuid NOT NULL,
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 1 AND 500),
  content_status_before public.content_status,
  serious_violation boolean NOT NULL DEFAULT false,
  created_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  released_at timestamptz,
  released_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  release_reason text,
  CHECK ((released_at IS NULL) = (released_by IS NULL))
);
CREATE UNIQUE INDEX admin_customer_lifecycle_one_active_suspension
  ON public.admin_customer_lifecycle_suspensions(resource_type, resource_id)
  WHERE released_at IS NULL;
CREATE INDEX admin_customer_lifecycle_customer_history
  ON public.admin_customer_lifecycle_suspensions(customer_user_id, created_at DESC);
ALTER TABLE public.admin_customer_lifecycle_suspensions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_customer_lifecycle_suspensions
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.admin_customer_lifecycle_suspensions TO authenticated;
CREATE POLICY admin_customer_lifecycle_suspensions_admin_read
  ON public.admin_customer_lifecycle_suspensions FOR SELECT TO authenticated
  USING (public.get_current_admin() IS NOT NULL);

CREATE TABLE public.admin_customer_lifecycle_snapshots (
  suspension_id uuid NOT NULL REFERENCES public.admin_customer_lifecycle_suspensions(id) ON DELETE RESTRICT,
  record_type text NOT NULL CHECK (record_type IN (
    'business', 'business_listing', 'event', 'advertisement', 'ad_purchase', 'listing_purchase'
  )),
  resource_id uuid NOT NULL,
  content_status_before public.content_status,
  was_active boolean,
  PRIMARY KEY (suspension_id, record_type, resource_id),
  CHECK (
    (record_type IN ('business', 'business_listing', 'event', 'advertisement')
      AND content_status_before IS NOT NULL AND was_active IS NULL)
    OR (record_type IN ('ad_purchase', 'listing_purchase')
      AND content_status_before IS NULL AND was_active IS NOT NULL)
  )
);
ALTER TABLE public.admin_customer_lifecycle_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_customer_lifecycle_snapshots
  FROM PUBLIC, anon, authenticated, service_role;

ALTER TABLE public.ad_reservations
  ADD COLUMN lifecycle_suspension_id uuid REFERENCES public.admin_customer_lifecycle_suspensions(id) ON DELETE RESTRICT,
  ADD COLUMN lifecycle_release_at timestamptz,
  ADD COLUMN lifecycle_released_at timestamptz,
  ADD COLUMN lifecycle_release_cancelled_at timestamptz,
  ADD COLUMN lifecycle_release_reason text,
  ADD CONSTRAINT ad_reservations_lifecycle_release_check
    CHECK (lifecycle_release_at IS NULL OR lifecycle_suspension_id IS NOT NULL);
CREATE INDEX ad_reservations_lifecycle_release_idx
  ON public.ad_reservations(lifecycle_release_at)
  WHERE lifecycle_release_at IS NOT NULL AND lifecycle_released_at IS NULL
    AND lifecycle_release_cancelled_at IS NULL;

CREATE TABLE public.complimentary_ad_grants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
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
  page text NOT NULL CHECK (page IN ('homepage', 'directory', 'category', 'events')),
  position_type text NOT NULL CHECK (position_type IN ('top_banner', 'left_sidebar', 'right_sidebar')),
  ad_size public.ad_size NOT NULL,
  coverage text NOT NULL CHECK (coverage IN ('nationwide', 'regional', 'state')),
  strategy public.ad_rotation_strategy NOT NULL,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'expired', 'cancelled')),
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 1 AND 500),
  granted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expired_at timestamptz,
  cancelled_at timestamptz,
  cancellation_reason text,
  CHECK (expires_at > starts_at),
  CHECK (strategy = 'rotating' OR lane = 1),
  CHECK (strategy <> 'rotating' OR lane <= 3),
  CHECK (
    (coverage = 'nationwide' AND region_id IS NULL AND state_id IS NULL AND covered_states IS NULL)
    OR (coverage = 'regional' AND region_id IS NOT NULL AND state_id IS NULL
      AND covered_states IS NOT NULL AND cardinality(covered_states) > 0)
    OR (coverage = 'state' AND region_id IS NULL AND state_id IS NOT NULL
      AND covered_states IS NOT NULL AND covered_states = ARRAY[state_id])
  ),
  CHECK ((status = 'expired') = (expired_at IS NOT NULL)),
  CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL))
);
CREATE INDEX complimentary_ad_grants_capacity_idx
  ON public.complimentary_ad_grants(position_id, category_id, starts_at, expires_at, lane)
  WHERE status = 'active';
CREATE INDEX complimentary_ad_grants_owner_idx
  ON public.complimentary_ad_grants(owner_id, created_at DESC);
ALTER TABLE public.complimentary_ad_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.complimentary_ad_grants
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.complimentary_ad_grants TO authenticated;
CREATE POLICY complimentary_ad_grants_read
  ON public.complimentary_ad_grants FOR SELECT TO authenticated
  USING ((owner_id = auth.uid() AND lavairan_private.active_customer())
    OR public.get_current_admin() IS NOT NULL);

CREATE TABLE public.admin_customer_payment_reconciliation (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  payment_attempt_id uuid NOT NULL REFERENCES public.ad_payment_attempts(id) ON DELETE RESTRICT,
  flag_type text NOT NULL CHECK (flag_type IN ('uncertain', 'late', 'disputed')),
  reason text NOT NULL CHECK (char_length(btrim(reason)) BETWEEN 1 AND 500),
  flagged_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  flagged_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  resolved_at timestamptz,
  resolved_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
  resolution_note text,
  CHECK ((resolved_at IS NULL) = (resolved_by IS NULL)),
  CHECK ((resolved_at IS NULL) = (resolution_note IS NULL))
);
CREATE UNIQUE INDEX admin_customer_payment_reconciliation_open
  ON public.admin_customer_payment_reconciliation(payment_attempt_id, flag_type)
  WHERE resolved_at IS NULL;
CREATE INDEX admin_customer_payment_reconciliation_customer
  ON public.admin_customer_payment_reconciliation(customer_user_id, flagged_at DESC);
ALTER TABLE public.admin_customer_payment_reconciliation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_customer_payment_reconciliation
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.admin_customer_payment_reconciliation TO authenticated;
CREATE POLICY admin_customer_payment_reconciliation_admin_read
  ON public.admin_customer_payment_reconciliation FOR SELECT TO authenticated
  USING (public.get_current_admin() IS NOT NULL);

CREATE TABLE public.admin_customer_lifecycle_notification_events (
  event_key text PRIMARY KEY CHECK (char_length(event_key) BETWEEN 1 AND 160),
  customer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.admin_customer_lifecycle_notification_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_customer_lifecycle_notification_events
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION lavairan_private.guard_reservation_complimentary_capacity()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF NEW.status IN ('held', 'confirmed') THEN
    PERFORM 1 FROM public.ad_positions WHERE id = NEW.position_id FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.position_id = NEW.position_id
        AND g.category_id IS NOT DISTINCT FROM NEW.category_id
        AND g.status = 'active'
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
CREATE TRIGGER guard_reservation_complimentary_capacity
  BEFORE INSERT OR UPDATE OF position_id, category_id, coverage, covered_states, lane, starts_at, expires_at, status
  ON public.ad_reservations
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_reservation_complimentary_capacity();

CREATE FUNCTION lavairan_private.guard_complimentary_grant_capacity()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF NEW.status = 'active' THEN
    PERFORM 1 FROM public.ad_positions WHERE id = NEW.position_id FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.ad_reservations r
      WHERE r.position_id = NEW.position_id
        AND r.category_id IS NOT DISTINCT FROM NEW.category_id
        AND r.expires_at > clock_timestamp()
        AND r.starts_at < NEW.expires_at AND r.expires_at > NEW.starts_at
        AND (r.status = 'confirmed'
          OR (r.status = 'held' AND r.hold_expires_at > clock_timestamp()))
        AND lavairan_private.ad_capacity_conflicts(
          NEW.coverage, NEW.covered_states, NEW.lane,
          r.coverage, r.covered_states, r.lane
        )
    ) OR EXISTS (
      SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.id <> NEW.id AND g.position_id = NEW.position_id
        AND g.category_id IS NOT DISTINCT FROM NEW.category_id
        AND g.status = 'active' AND g.starts_at < NEW.expires_at AND g.expires_at > NEW.starts_at
        AND lavairan_private.ad_capacity_conflicts(
          NEW.coverage, NEW.covered_states, NEW.lane,
          g.coverage, g.covered_states, g.lane
        )
    ) THEN
      RAISE EXCEPTION 'Advertising capacity is already occupied'
        USING ERRCODE = 'P0003';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER guard_complimentary_grant_capacity
  BEFORE INSERT OR UPDATE OF position_id, category_id, coverage, covered_states, lane, starts_at, expires_at, status
  ON public.complimentary_ad_grants
  FOR EACH ROW EXECUTE FUNCTION lavairan_private.guard_complimentary_grant_capacity();

CREATE FUNCTION lavairan_private.restore_customer_lifecycle_snapshot(p_suspension_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  UPDATE public.businesses b SET content_status = s.content_status_before,
    updated_at = clock_timestamp()
  FROM public.admin_customer_lifecycle_snapshots s
  WHERE s.suspension_id = p_suspension_id AND s.record_type = 'business'
    AND s.resource_id = b.id AND b.content_status = 'suspended'
    AND s.content_status_before <> 'suspended'
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business' AND active.resource_id = b.id
        AND active.released_at IS NULL
    );

  UPDATE public.business_listings bl SET content_status =
    CASE WHEN s.content_status_before = 'published' AND bl.tier = 'premium'
      AND NOT EXISTS (
        SELECT 1 FROM public.listing_purchases lp
        WHERE lp.business_id = bl.business_id AND lp.payment_verified
          AND lp.starts_at <= clock_timestamp()
          AND (lp.expires_at IS NULL OR lp.expires_at > clock_timestamp())
      ) THEN 'draft'::public.content_status
      ELSE s.content_status_before END,
    updated_at = clock_timestamp()
  FROM public.admin_customer_lifecycle_snapshots s
  WHERE s.suspension_id = p_suspension_id AND s.record_type = 'business_listing'
    AND s.resource_id = bl.id AND bl.content_status = 'suspended'
    AND s.content_status_before <> 'suspended'
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business_listing' AND active.resource_id = bl.id
        AND active.released_at IS NULL
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business' AND active.resource_id = bl.business_id
        AND active.released_at IS NULL
    );

  UPDATE public.events e SET content_status = s.content_status_before,
    updated_at = clock_timestamp()
  FROM public.admin_customer_lifecycle_snapshots s
  WHERE s.suspension_id = p_suspension_id AND s.record_type = 'event'
    AND s.resource_id = e.id AND e.content_status = 'suspended'
    AND s.content_status_before <> 'suspended'
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'event' AND active.resource_id = e.id
        AND active.released_at IS NULL
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business' AND active.resource_id = e.business_id
        AND active.released_at IS NULL
    );

  UPDATE public.advertisements a SET content_status =
    CASE WHEN s.content_status_before = 'published'
      AND NOT (
        EXISTS (
          SELECT 1 FROM public.ad_purchases p
          JOIN public.ad_reservations r ON r.purchase_id = p.id
          WHERE p.ad_id = a.id AND p.payment_verified
            AND p.starts_at <= clock_timestamp()
            AND (p.expires_at IS NULL OR p.expires_at > clock_timestamp())
            AND r.status = 'confirmed' AND r.expires_at > clock_timestamp()
            AND (r.lifecycle_release_at IS NULL OR r.lifecycle_release_cancelled_at IS NOT NULL)
        )
        OR EXISTS (
          SELECT 1 FROM public.complimentary_ad_grants g
          WHERE g.ad_id = a.id AND g.status = 'active'
            AND g.starts_at <= clock_timestamp() AND g.expires_at > clock_timestamp()
        )
      ) THEN 'draft'::public.content_status
      ELSE s.content_status_before END,
    updated_at = clock_timestamp()
  FROM public.admin_customer_lifecycle_snapshots s
  WHERE s.suspension_id = p_suspension_id AND s.record_type = 'advertisement'
    AND s.resource_id = a.id AND a.content_status = 'suspended'
    AND s.content_status_before <> 'suspended'
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'advertisement' AND active.resource_id = a.id
        AND active.released_at IS NULL
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business' AND active.resource_id = a.business_id
        AND active.released_at IS NULL
    );

  UPDATE public.ad_purchases p SET is_active = true
  FROM public.admin_customer_lifecycle_snapshots s
  WHERE s.suspension_id = p_suspension_id AND s.record_type = 'ad_purchase'
    AND s.resource_id = p.id AND s.was_active
    AND p.payment_verified AND p.expires_at > clock_timestamp()
    AND EXISTS (
      SELECT 1 FROM public.profiles profile
      WHERE profile.id = p.owner_id AND profile.account_status = 'active'
        AND profile.deletion_state IS DISTINCT FROM 'completed'
    )
    AND EXISTS (
      SELECT 1 FROM public.advertisements a
      WHERE a.id = p.ad_id AND a.content_status = 'published'
    )
    AND (
      NOT p.inventory_managed OR EXISTS (
        SELECT 1 FROM public.ad_reservations r
        WHERE r.purchase_id = p.id AND r.status = 'confirmed'
          AND r.expires_at > clock_timestamp()
          AND (r.lifecycle_release_at IS NULL OR r.lifecycle_release_cancelled_at IS NOT NULL)
      )
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'advertisement' AND active.resource_id = p.ad_id
        AND active.released_at IS NULL
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.advertisements a
      JOIN public.admin_customer_lifecycle_suspensions active
        ON active.resource_type = 'business' AND active.resource_id = a.business_id
      WHERE a.id = p.ad_id AND active.released_at IS NULL
    );

  UPDATE public.listing_purchases lp SET is_active = true
  FROM public.admin_customer_lifecycle_snapshots s, public.business_listings bl
  WHERE s.suspension_id = p_suspension_id AND s.record_type = 'listing_purchase'
    AND s.resource_id = lp.id AND s.was_active
    AND bl.business_id = lp.business_id
    AND lp.payment_verified
    AND (lp.expires_at IS NULL OR lp.expires_at > clock_timestamp())
    AND bl.content_status = 'published' AND bl.tier = 'premium'
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business_listing' AND active.resource_id = bl.id
        AND active.released_at IS NULL
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_customer_lifecycle_suspensions active
      WHERE active.resource_type = 'business' AND active.resource_id = bl.business_id
        AND active.released_at IS NULL
    );
END
$$;
REVOKE ALL ON FUNCTION lavairan_private.guard_reservation_complimentary_capacity(),
  lavairan_private.guard_complimentary_grant_capacity(),
  lavairan_private.restore_customer_lifecycle_snapshot(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.admin_suspend_customer_account(
  p_customer_user_id uuid,
  p_reason text,
  p_serious_violation boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_suspension uuid;
  v_now timestamptz := clock_timestamp();
  v_retained integer;
  v_released integer;
  v_cancelled_grants integer;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_customer_user_id IS NULL OR p_serious_violation IS NULL
    OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Customer, suspension reason, and release selection are required'
      USING ERRCODE = '22023';
  END IF;

  PERFORM 1 FROM public.profiles
  WHERE id = p_customer_user_id AND role = 'customer'
    AND account_status = 'active' AND deletion_state IS DISTINCT FROM 'completed'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active customer account not found or already suspended'
      USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.admin_customer_lifecycle_suspensions(
    customer_user_id, resource_type, resource_id, reason, serious_violation, created_by
  ) VALUES (
    p_customer_user_id, 'account', p_customer_user_id, btrim(p_reason), p_serious_violation, v_admin
  ) RETURNING id INTO v_suspension;

  INSERT INTO public.admin_customer_lifecycle_snapshots(
    suspension_id, record_type, resource_id, content_status_before
  )
  SELECT v_suspension, 'business', b.id, b.content_status
  FROM public.businesses b WHERE b.owner_id = p_customer_user_id
  UNION ALL
  SELECT v_suspension, 'business_listing', bl.id, bl.content_status
  FROM public.business_listings bl
  JOIN public.businesses b ON b.id = bl.business_id
  WHERE b.owner_id = p_customer_user_id
  UNION ALL
  SELECT v_suspension, 'event', e.id, e.content_status
  FROM public.events e WHERE e.owner_id = p_customer_user_id
  UNION ALL
  SELECT v_suspension, 'advertisement', a.id, a.content_status
  FROM public.advertisements a WHERE a.owner_id = p_customer_user_id;

  INSERT INTO public.admin_customer_lifecycle_snapshots(
    suspension_id, record_type, resource_id, was_active
  )
  SELECT v_suspension, 'ad_purchase', p.id, p.is_active
  FROM public.ad_purchases p
  WHERE p.owner_id = p_customer_user_id AND p.is_active
  UNION ALL
  SELECT v_suspension, 'listing_purchase', p.id, p.is_active
  FROM public.listing_purchases p
  WHERE p.owner_id = p_customer_user_id AND p.is_active;

  UPDATE public.ad_reservations r SET
    lifecycle_suspension_id = v_suspension,
    lifecycle_release_reason = btrim(p_reason),
    lifecycle_release_at = CASE
      WHEN NOT p_serious_violation AND r.strategy = 'fixed' AND p.payment_verified AND p.is_active
        THEN LEAST(v_now + interval '30 days', r.expires_at)
      ELSE v_now
    END,
    lifecycle_released_at = CASE
      WHEN NOT p_serious_violation AND r.strategy = 'fixed' AND p.payment_verified AND p.is_active
        THEN NULL
      ELSE v_now
    END,
    status = CASE
      WHEN NOT p_serious_violation AND r.strategy = 'fixed' AND p.payment_verified AND p.is_active
        THEN r.status
      ELSE 'cancelled'
    END
  FROM public.ad_purchases p
  WHERE p.id = r.purchase_id AND r.owner_id = p_customer_user_id
    AND r.status IN ('held', 'confirmed') AND r.expires_at > v_now;
  GET DIAGNOSTICS v_released = ROW_COUNT;

  SELECT count(*)::integer INTO v_retained
  FROM public.ad_reservations r
  WHERE r.lifecycle_suspension_id = v_suspension
    AND r.status = 'confirmed' AND r.lifecycle_released_at IS NULL;

  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  VALUES (
    p_customer_user_id, 'account_suspended', 'Account suspended',
    'Your account and public content have been suspended. ' ||
      CASE WHEN p_serious_violation THEN 'Advertising reservations were released immediately.'
        ELSE 'Eligible fixed advertising reservations are retained only until their scheduled release date.' END,
    btrim(p_reason)
  );
  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  SELECT p_customer_user_id, 'reservation_release_scheduled', 'Advertising reservation release scheduled',
    'A fixed advertising reservation for "' || a.title || '" is scheduled to release on ' ||
      to_char(r.lifecycle_release_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI "UTC"') || '.',
    btrim(p_reason)
  FROM public.ad_reservations r
  JOIN public.advertisements a ON a.id = r.ad_id
  WHERE r.lifecycle_suspension_id = v_suspension
    AND r.status = 'confirmed' AND r.lifecycle_release_at > v_now;
  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  SELECT p_customer_user_id, 'complimentary_advertising_cancelled', 'Complimentary advertising ended',
    'Complimentary advertising for "' || a.title || '" ended with the account suspension.',
    btrim(p_reason)
  FROM public.complimentary_ad_grants g
  JOIN public.advertisements a ON a.id = g.ad_id
  WHERE g.owner_id = p_customer_user_id AND g.status = 'active'
    AND g.expires_at > v_now;

  UPDATE public.complimentary_ad_grants SET
    status = 'cancelled', cancelled_at = v_now,
    cancellation_reason = 'Customer account suspended: ' || btrim(p_reason)
  WHERE owner_id = p_customer_user_id AND status = 'active' AND expires_at > v_now;
  GET DIAGNOSTICS v_cancelled_grants = ROW_COUNT;

  INSERT INTO public.admin_customer_payment_reconciliation(
    customer_user_id, payment_attempt_id, flag_type, reason, flagged_by
  )
  SELECT DISTINCT p_customer_user_id, attempt.id, 'uncertain',
    'Account suspension occurred while this payment attempt required review.',
    v_admin
  FROM public.ad_payment_attempts attempt
  WHERE attempt.owner_id = p_customer_user_id
    AND attempt.status IN ('processing', 'uncertain', 'reconciliation_required')
  ON CONFLICT DO NOTHING;

  INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
  SELECT s.id, s.owner_id, 'revoked'
  FROM public.ad_subscriptions s
  WHERE s.owner_id = p_customer_user_id AND s.recurring_consent_at IS NOT NULL;
  UPDATE public.ad_subscriptions SET
    state = CASE WHEN state IN ('pending', 'active') THEN 'cancelled' ELSE state END,
    auto_renew = false,
    cancelled_at = CASE WHEN state IN ('pending', 'active') THEN COALESCE(cancelled_at, v_now) ELSE cancelled_at END,
    recurring_consent_at = NULL,
    recurring_consent_version = NULL,
    recurring_consent_amount_cents = NULL,
    recurring_consent_event_id = NULL
  WHERE owner_id = p_customer_user_id
    AND (state IN ('pending', 'active') OR auto_renew OR recurring_consent_at IS NOT NULL);

  UPDATE public.profiles SET account_status = 'suspended', updated_at = v_now
  WHERE id = p_customer_user_id;
  UPDATE public.businesses SET content_status = 'suspended', suspended_at = v_now, updated_at = v_now
  WHERE owner_id = p_customer_user_id;
  UPDATE public.business_listings SET content_status = 'suspended', updated_at = v_now
  WHERE business_id IN (SELECT id FROM public.businesses WHERE owner_id = p_customer_user_id);
  UPDATE public.events SET content_status = 'suspended', suspended_at = v_now, updated_at = v_now
  WHERE owner_id = p_customer_user_id;
  UPDATE public.advertisements SET content_status = 'suspended', suspended_at = v_now, updated_at = v_now
  WHERE owner_id = p_customer_user_id;
  UPDATE public.ad_purchases SET is_active = false WHERE owner_id = p_customer_user_id AND is_active;
  UPDATE public.listing_purchases SET is_active = false WHERE owner_id = p_customer_user_id AND is_active;

  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'suspend_customer_account', 'account', p_customer_user_id,
    btrim(p_reason), jsonb_build_object(
      'customer_user_id', p_customer_user_id,
      'suspension_id', v_suspension,
      'serious_violation', p_serious_violation,
      'retained_fixed_reservations', v_retained,
      'processed_reservations', v_released,
      'cancelled_complimentary_grants', v_cancelled_grants
    )
  );
  RETURN jsonb_build_object('success', true, 'suspension_id', v_suspension);
END
$$;

CREATE FUNCTION public.admin_reactivate_customer_account(
  p_customer_user_id uuid,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_suspension public.admin_customer_lifecycle_suspensions%ROWTYPE;
  v_now timestamptz := clock_timestamp();
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_customer_user_id IS NULL OR p_reason IS NULL
    OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Customer and reactivation reason are required' USING ERRCODE = '22023';
  END IF;

  PERFORM 1 FROM public.profiles
  WHERE id = p_customer_user_id AND role = 'customer'
    AND account_status = 'suspended' AND deletion_state IS DISTINCT FROM 'completed'
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Suspended, non-deleted customer account not found' USING ERRCODE = 'P0002';
  END IF;
  SELECT * INTO v_suspension
  FROM public.admin_customer_lifecycle_suspensions
  WHERE customer_user_id = p_customer_user_id AND resource_type = 'account'
    AND resource_id = p_customer_user_id AND released_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active lifecycle suspension exists for this account'
      USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.admin_customer_lifecycle_suspensions SET
    released_at = v_now, released_by = v_admin, release_reason = btrim(p_reason)
  WHERE id = v_suspension.id;
  UPDATE public.profiles SET account_status = 'active', updated_at = v_now
  WHERE id = p_customer_user_id;
  UPDATE public.ad_reservations SET lifecycle_release_cancelled_at = v_now
  WHERE lifecycle_suspension_id = v_suspension.id
    AND status = 'confirmed' AND lifecycle_release_at > v_now
    AND lifecycle_released_at IS NULL AND lifecycle_release_cancelled_at IS NULL;

  PERFORM lavairan_private.restore_customer_lifecycle_snapshot(v_suspension.id);
  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  VALUES (
    p_customer_user_id, 'account_reactivated', 'Account reactivated',
    'Your account has been reactivated. Existing paid periods remain subject to their recorded expiration dates; automatic renewals remain disabled.',
    btrim(p_reason)
  );
  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'reactivate_customer_account', 'account', p_customer_user_id,
    btrim(p_reason), jsonb_build_object(
      'customer_user_id', p_customer_user_id,
      'suspension_id', v_suspension.id,
      'automatic_renewals_restored', false
    )
  );
  RETURN jsonb_build_object('success', true, 'customer_user_id', p_customer_user_id);
END
$$;

CREATE FUNCTION public.admin_suspend_customer_content(
  p_resource_type text,
  p_resource_id uuid,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_owner uuid;
  v_status public.content_status;
  v_restore_status public.content_status;
  v_suspension uuid;
  v_account_suspension uuid;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_resource_type IS NULL OR p_resource_type NOT IN (
    'business', 'business_listing', 'event', 'advertisement'
  )
    OR p_resource_id IS NULL OR p_reason IS NULL
    OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'A supported resource, identifier, and suspension reason are required'
      USING ERRCODE = '22023';
  END IF;

  IF p_resource_type = 'business' THEN
    SELECT owner_id, content_status INTO v_owner, v_status
    FROM public.businesses WHERE id = p_resource_id FOR UPDATE;
  ELSIF p_resource_type = 'business_listing' THEN
    SELECT b.owner_id, bl.content_status INTO v_owner, v_status
    FROM public.business_listings bl JOIN public.businesses b ON b.id = bl.business_id
    WHERE bl.id = p_resource_id FOR UPDATE OF bl, b;
  ELSIF p_resource_type = 'event' THEN
    SELECT owner_id, content_status INTO v_owner, v_status
    FROM public.events WHERE id = p_resource_id FOR UPDATE;
  ELSE
    SELECT owner_id, content_status INTO v_owner, v_status
    FROM public.advertisements WHERE id = p_resource_id FOR UPDATE;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Customer content not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = v_owner AND p.role = 'customer' AND p.deletion_state IS DISTINCT FROM 'completed'
  ) THEN
    RAISE EXCEPTION 'Customer content is unavailable' USING ERRCODE = '42501';
  END IF;

  SELECT s.id INTO v_account_suspension
  FROM public.admin_customer_lifecycle_suspensions s
  WHERE s.customer_user_id = v_owner AND s.resource_type = 'account'
    AND s.released_at IS NULL;
  v_restore_status := v_status;
  IF v_account_suspension IS NOT NULL THEN
    SELECT snapshot.content_status_before INTO v_restore_status
    FROM public.admin_customer_lifecycle_snapshots snapshot
    WHERE snapshot.suspension_id = v_account_suspension
      AND snapshot.record_type = p_resource_type AND snapshot.resource_id = p_resource_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Customer lifecycle snapshot is unavailable'
        USING ERRCODE = 'P0002';
    END IF;
  ELSIF v_status = 'suspended' THEN
    RAISE EXCEPTION 'Content is already suspended outside this lifecycle workflow'
      USING ERRCODE = 'P0003';
  END IF;

  INSERT INTO public.admin_customer_lifecycle_suspensions(
    customer_user_id, resource_type, resource_id, reason, content_status_before, created_by
  ) VALUES (
    v_owner, p_resource_type, p_resource_id, btrim(p_reason), v_restore_status, v_admin
  ) RETURNING id INTO v_suspension;

  IF p_resource_type = 'business' THEN
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, content_status_before
    )
    VALUES (v_suspension, 'business', p_resource_id, v_restore_status);
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, content_status_before
    )
    SELECT v_suspension, 'business_listing', bl.id, bl.content_status
    FROM public.business_listings bl WHERE bl.business_id = p_resource_id
    UNION ALL
    SELECT v_suspension, 'event', e.id, e.content_status
    FROM public.events e WHERE e.business_id = p_resource_id
    UNION ALL
    SELECT v_suspension, 'advertisement', a.id, a.content_status
    FROM public.advertisements a WHERE a.business_id = p_resource_id;
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, was_active
    )
    SELECT v_suspension, 'listing_purchase', lp.id,
      COALESCE(account_snapshot.was_active, lp.is_active)
    FROM public.listing_purchases lp
    LEFT JOIN public.admin_customer_lifecycle_snapshots account_snapshot
      ON account_snapshot.record_type = 'listing_purchase'
      AND account_snapshot.resource_id = lp.id
      AND account_snapshot.suspension_id = v_account_suspension
    WHERE lp.business_id = p_resource_id;
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, was_active
    )
    SELECT v_suspension, 'ad_purchase', ap.id,
      COALESCE(account_snapshot.was_active, ap.is_active)
    FROM public.ad_purchases ap
    JOIN public.advertisements a ON a.id = ap.ad_id
    LEFT JOIN public.admin_customer_lifecycle_snapshots account_snapshot
      ON account_snapshot.record_type = 'ad_purchase'
      AND account_snapshot.resource_id = ap.id
      AND account_snapshot.suspension_id = v_account_suspension
    WHERE a.business_id = p_resource_id;
    INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
    SELECT s.id, s.owner_id, 'revoked'
    FROM public.ad_subscriptions s
    WHERE s.ad_id IN (SELECT id FROM public.advertisements WHERE business_id = p_resource_id)
      AND s.recurring_consent_at IS NOT NULL;
    UPDATE public.ad_subscriptions s SET
      state = CASE WHEN s.state IN ('pending', 'active') THEN 'cancelled' ELSE s.state END,
      auto_renew = false,
      cancelled_at = CASE WHEN s.state IN ('pending', 'active')
        THEN COALESCE(s.cancelled_at, clock_timestamp()) ELSE s.cancelled_at END,
      recurring_consent_at = NULL,
      recurring_consent_version = NULL,
      recurring_consent_amount_cents = NULL,
      recurring_consent_event_id = NULL
    WHERE s.ad_id IN (SELECT id FROM public.advertisements WHERE business_id = p_resource_id)
      AND (s.state IN ('pending', 'active') OR s.auto_renew OR s.recurring_consent_at IS NOT NULL);
    UPDATE public.businesses SET content_status = 'suspended',
      suspended_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = p_resource_id;
    UPDATE public.business_listings SET content_status = 'suspended', updated_at = clock_timestamp()
    WHERE business_id = p_resource_id;
    UPDATE public.events SET content_status = 'suspended',
      suspended_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE business_id = p_resource_id;
    UPDATE public.advertisements SET content_status = 'suspended',
      suspended_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE business_id = p_resource_id;
    UPDATE public.complimentary_ad_grants SET
      status = 'cancelled', cancelled_at = clock_timestamp(),
      cancellation_reason = 'Associated business suspended: ' || btrim(p_reason)
    WHERE ad_id IN (SELECT id FROM public.advertisements WHERE business_id = p_resource_id)
      AND status = 'active';
    UPDATE public.ad_purchases SET is_active = false
    WHERE ad_id IN (SELECT id FROM public.advertisements WHERE business_id = p_resource_id);
    UPDATE public.listing_purchases SET is_active = false WHERE business_id = p_resource_id;
  ELSIF p_resource_type = 'business_listing' THEN
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, content_status_before
    ) VALUES (v_suspension, 'business_listing', p_resource_id, v_restore_status);
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, was_active
    )
    SELECT v_suspension, 'listing_purchase', lp.id,
      COALESCE(account_snapshot.was_active, lp.is_active)
    FROM public.listing_purchases lp
    JOIN public.business_listings bl ON bl.business_id = lp.business_id
    LEFT JOIN public.admin_customer_lifecycle_snapshots account_snapshot
      ON account_snapshot.record_type = 'listing_purchase'
      AND account_snapshot.resource_id = lp.id
      AND account_snapshot.suspension_id = v_account_suspension
    WHERE bl.id = p_resource_id;
    UPDATE public.business_listings SET content_status = 'suspended', updated_at = clock_timestamp()
    WHERE id = p_resource_id;
    UPDATE public.listing_purchases SET is_active = false
    WHERE business_id = (SELECT business_id FROM public.business_listings WHERE id = p_resource_id);
  ELSIF p_resource_type = 'event' THEN
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, content_status_before
    ) VALUES (v_suspension, 'event', p_resource_id, v_restore_status);
    UPDATE public.events SET content_status = 'suspended',
      suspended_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = p_resource_id;
  ELSE
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, content_status_before
    ) VALUES (v_suspension, 'advertisement', p_resource_id, v_restore_status);
    INSERT INTO public.admin_customer_lifecycle_snapshots(
      suspension_id, record_type, resource_id, was_active
    )
    SELECT v_suspension, 'ad_purchase', ap.id,
      COALESCE(account_snapshot.was_active, ap.is_active)
    FROM public.ad_purchases ap
    LEFT JOIN public.admin_customer_lifecycle_snapshots account_snapshot
      ON account_snapshot.record_type = 'ad_purchase'
      AND account_snapshot.resource_id = ap.id
      AND account_snapshot.suspension_id = v_account_suspension
    WHERE ap.ad_id = p_resource_id;
    INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
    SELECT s.id, s.owner_id, 'revoked'
    FROM public.ad_subscriptions s
    WHERE s.ad_id = p_resource_id AND s.recurring_consent_at IS NOT NULL;
    UPDATE public.ad_subscriptions SET
      state = CASE WHEN state IN ('pending', 'active') THEN 'cancelled' ELSE state END,
      auto_renew = false,
      cancelled_at = CASE WHEN state IN ('pending', 'active') THEN
        COALESCE(cancelled_at, clock_timestamp()) ELSE cancelled_at END,
      recurring_consent_at = NULL,
      recurring_consent_version = NULL,
      recurring_consent_amount_cents = NULL,
      recurring_consent_event_id = NULL
    WHERE ad_id = p_resource_id
      AND (state IN ('pending', 'active') OR auto_renew OR recurring_consent_at IS NOT NULL);
    UPDATE public.advertisements SET content_status = 'suspended',
      suspended_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = p_resource_id;
    UPDATE public.complimentary_ad_grants SET
      status = 'cancelled', cancelled_at = clock_timestamp(),
      cancellation_reason = 'Advertisement suspended: ' || btrim(p_reason)
    WHERE ad_id = p_resource_id AND status = 'active';
  END IF;

  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  VALUES (
    v_owner, p_resource_type || '_suspended',
    CASE p_resource_type
      WHEN 'business' THEN 'Business suspended'
      WHEN 'business_listing' THEN 'Business listing suspended'
      WHEN 'event' THEN 'Event suspended'
      ELSE 'Advertisement suspended'
    END,
    CASE p_resource_type
      WHEN 'business' THEN 'Your business and associated content have been suspended.'
      WHEN 'business_listing' THEN 'Your business listing has been suspended.'
      WHEN 'event' THEN 'Your event has been suspended.'
      ELSE 'Your advertisement has been suspended. Existing paid periods remain recorded; automatic renewals are disabled.'
    END,
    btrim(p_reason)
  );
  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'suspend_customer_' || p_resource_type, p_resource_type, p_resource_id,
    btrim(p_reason), jsonb_build_object(
      'customer_user_id', v_owner,
      'suspension_id', v_suspension,
      'content_status_before', v_restore_status,
      'account_suspension_id', v_account_suspension
    )
  );
  RETURN jsonb_build_object(
    'success', true, 'suspension_id', v_suspension,
    'customer_user_id', v_owner, 'resource_type', p_resource_type, 'resource_id', p_resource_id
  );
END
$$;

CREATE FUNCTION public.admin_reactivate_customer_content(
  p_resource_type text,
  p_resource_id uuid,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_suspension public.admin_customer_lifecycle_suspensions%ROWTYPE;
  v_status text;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_resource_type IS NULL OR p_resource_type NOT IN (
    'business', 'business_listing', 'event', 'advertisement'
  )
    OR p_resource_id IS NULL OR p_reason IS NULL
    OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'A supported resource, identifier, and reactivation reason are required'
      USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_suspension
  FROM public.admin_customer_lifecycle_suspensions
  WHERE resource_type = p_resource_type AND resource_id = p_resource_id
    AND released_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'No active lifecycle suspension exists for this content'
    USING ERRCODE = 'P0002'; END IF;
  SELECT account_status::text INTO v_status FROM public.profiles
  WHERE id = v_suspension.customer_user_id AND role = 'customer'
    AND deletion_state IS DISTINCT FROM 'completed' FOR UPDATE;
  IF NOT FOUND OR v_status <> 'active' THEN
    RAISE EXCEPTION 'Reactivate the customer account before individual content'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.admin_customer_lifecycle_suspensions SET
    released_at = clock_timestamp(), released_by = v_admin, release_reason = btrim(p_reason)
  WHERE id = v_suspension.id;
  PERFORM lavairan_private.restore_customer_lifecycle_snapshot(v_suspension.id);

  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  VALUES (
    v_suspension.customer_user_id, p_resource_type || '_reactivated',
    CASE p_resource_type
      WHEN 'business' THEN 'Business reactivated'
      WHEN 'business_listing' THEN 'Business listing reactivated'
      WHEN 'event' THEN 'Event reactivated'
      ELSE 'Advertisement reactivated'
    END,
    CASE p_resource_type
      WHEN 'business' THEN 'Your business was reviewed for reactivation.'
      WHEN 'business_listing' THEN 'Your business listing was reviewed for reactivation.'
      WHEN 'event' THEN 'Your event was reviewed for reactivation.'
      ELSE 'Your advertisement was reviewed for reactivation. It is shown only while a valid paid reservation or complimentary grant remains active.'
    END,
    btrim(p_reason)
  );
  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'reactivate_customer_' || p_resource_type,
    p_resource_type, p_resource_id, btrim(p_reason),
    jsonb_build_object(
      'customer_user_id', v_suspension.customer_user_id,
      'suspension_id', v_suspension.id,
      'content_status_before', v_suspension.content_status_before
    )
  );
  RETURN jsonb_build_object('success', true, 'resource_type', p_resource_type, 'resource_id', p_resource_id);
END
$$;

CREATE FUNCTION public.admin_grant_complimentary_advertising(
  p_ad_id uuid,
  p_position_id bigint,
  p_starts_at timestamptz,
  p_expires_at timestamptz,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_now timestamptz := clock_timestamp();
  v_ad public.advertisements%ROWTYPE;
  v_position public.ad_positions%ROWTYPE;
  v_coverage text;
  v_states smallint[];
  v_category uuid;
  v_lane integer;
  v_grant uuid;
  v_subscription record;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_ad_id IS NULL OR p_position_id IS NULL
    OR p_starts_at IS NULL OR p_expires_at IS NULL
    OR p_expires_at <= p_starts_at OR p_expires_at <= v_now
    OR p_starts_at < v_now - interval '5 minutes'
    OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Advertisement, configured period, position, and reason are required'
      USING ERRCODE = '22023';
  END IF;
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RAISE EXCEPTION 'Complimentary advertising requires read committed isolation'
      USING ERRCODE = '25001';
  END IF;

  SELECT * INTO v_ad FROM public.advertisements WHERE id = p_ad_id FOR UPDATE;
  IF NOT FOUND OR v_ad.content_status = 'suspended'
    OR v_ad.landing_url IS NULL OR v_ad.landing_url !~* '^https?://[^/[:space:]]+'
    OR v_ad.landing_url ~ '[[:space:]]'
    OR (v_ad.rotation_strategy = 'rotating' AND v_ad.rotation_interval_seconds IS DISTINCT FROM 10)
    OR NOT EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = v_ad.owner_id AND p.role = 'customer' AND p.account_status = 'active'
        AND p.deletion_state IS DISTINCT FROM 'completed'
    ) THEN
    RAISE EXCEPTION 'Advertisement or customer is not eligible for a complimentary grant'
      USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_position FROM public.ad_positions
  WHERE id = p_position_id FOR UPDATE;
  IF NOT FOUND OR NOT v_position.enabled
    OR v_position.page <> v_ad.placement_type::text
    OR v_position.strategy <> v_ad.rotation_strategy
    OR v_position.ad_size IS DISTINCT FROM v_ad.ad_size
    OR NOT EXISTS (
      SELECT 1 FROM public.ad_size_requirements r WHERE r.ad_size = v_ad.ad_size
    ) THEN
    RAISE EXCEPTION 'Select an enabled, configured position matching the advertisement'
      USING ERRCODE = 'P0003';
  END IF;

  IF v_ad.is_nationwide AND v_ad.region_id IS NULL AND v_ad.state_id IS NULL THEN
    v_coverage := 'nationwide';
  ELSIF NOT v_ad.is_nationwide AND v_ad.region_id IS NOT NULL AND v_ad.state_id IS NULL THEN
    v_coverage := 'regional';
    SELECT array_agg(DISTINCT rgs.state_id ORDER BY rgs.state_id) INTO v_states
    FROM public.regional_group_states rgs WHERE rgs.region_id = v_ad.region_id;
    IF COALESCE(cardinality(v_states), 0) = 0 THEN
      RAISE EXCEPTION 'Advertisement region has no states' USING ERRCODE = '23514';
    END IF;
  ELSIF NOT v_ad.is_nationwide AND v_ad.region_id IS NULL AND v_ad.state_id IS NOT NULL THEN
    v_coverage := 'state';
    v_states := ARRAY[v_ad.state_id];
  ELSE
    RAISE EXCEPTION 'Advertisement must have exactly one configured coverage'
      USING ERRCODE = '23514';
  END IF;
  IF (v_coverage = 'nationwide' AND v_position.coverage NOT IN ('nationwide', 'flexible'))
    OR (v_coverage <> 'nationwide' AND v_position.coverage NOT IN ('regional', 'flexible')) THEN
    RAISE EXCEPTION 'Position does not support the advertisement coverage'
      USING ERRCODE = 'P0003';
  END IF;
  IF v_ad.placement_type::text = 'category' THEN
    IF v_ad.category_id IS NULL THEN
      RAISE EXCEPTION 'Category-specific advertisements require a category'
        USING ERRCODE = '23514';
    END IF;
    v_category := v_ad.category_id;
  ELSIF v_ad.category_id IS NOT NULL THEN
    RAISE EXCEPTION 'Only category advertisements may specify a category'
      USING ERRCODE = '23514';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM public.ad_pricing_dimensions d
    JOIN public.pricing_plans pp ON pp.id = d.plan_id
    JOIN public.pricing pr ON pr.plan_id = pp.id
    JOIN public.product_types pt ON pt.id = pp.product_type_id
    WHERE d.page = v_position.page AND d.position_type = v_position.position_type
      AND d.ad_size = v_ad.ad_size AND d.strategy = v_ad.rotation_strategy
      AND d.coverage = v_coverage AND pp.is_purchasable
      AND pt.name = 'Advertisement'
      AND pr.valid_from <= v_now AND (pr.valid_until IS NULL OR pr.valid_until > v_now)
      AND ((pp.billing_model = 'fixed_days' AND d.duration_days = pp.billing_period)
        OR (pp.billing_model = 'calendar_month' AND d.duration_days IS NULL))
  ) THEN
    RAISE EXCEPTION 'No current configured price matches the complimentary placement'
      USING ERRCODE = 'P0003';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.ad_reservations r
    WHERE r.ad_id = v_ad.id AND r.expires_at > p_starts_at
      AND r.starts_at < p_expires_at
      AND (r.status = 'confirmed'
        OR (r.status = 'held' AND r.hold_expires_at > v_now))
  ) OR EXISTS (
    SELECT 1 FROM public.complimentary_ad_grants g
    WHERE g.ad_id = v_ad.id AND g.status = 'active'
      AND g.starts_at < p_expires_at AND g.expires_at > p_starts_at
  ) THEN
    RAISE EXCEPTION 'Advertisement already has an overlapping paid or complimentary period'
      USING ERRCODE = '23505';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.ad_purchases p
    JOIN public.advertisements old_ad ON old_ad.id = p.ad_id
    WHERE NOT p.inventory_managed AND p.expires_at > p_starts_at
      AND (old_ad.placement_type::text = v_ad.placement_type::text
        OR (old_ad.placement_type::text = 'directory' AND v_ad.placement_type::text = 'category'))
  ) OR EXISTS (
    SELECT 1 FROM public.ad_slots s
    WHERE s.current_ad_id IS NOT NULL
      AND (s.placement_type::text = v_ad.placement_type::text
        OR (s.placement_type::text = 'directory' AND v_ad.placement_type::text = 'category'))
  ) THEN
    RAISE EXCEPTION 'Legacy advertising inventory requires reconciliation'
      USING ERRCODE = 'P0003';
  END IF;

  FOR v_lane IN 1..(CASE WHEN v_position.strategy = 'fixed' THEN 1 ELSE 3 END) LOOP
    IF NOT EXISTS (
      SELECT 1 FROM public.ad_reservations r
      WHERE r.position_id = v_position.id
        AND r.category_id IS NOT DISTINCT FROM v_category
        AND r.starts_at < p_expires_at AND r.expires_at > p_starts_at
        AND (r.status = 'confirmed'
          OR (r.status = 'held' AND r.hold_expires_at > v_now))
        AND lavairan_private.ad_capacity_conflicts(
          v_coverage, v_states, v_lane, r.coverage, r.covered_states, r.lane
        )
    ) AND NOT EXISTS (
      SELECT 1 FROM public.complimentary_ad_grants g
      WHERE g.position_id = v_position.id
        AND g.category_id IS NOT DISTINCT FROM v_category
        AND g.status = 'active'
        AND g.starts_at < p_expires_at AND g.expires_at > p_starts_at
        AND lavairan_private.ad_capacity_conflicts(
          v_coverage, v_states, v_lane, g.coverage, g.covered_states, g.lane
        )
    ) THEN
      INSERT INTO public.complimentary_ad_grants(
        ad_id, owner_id, position_id, category_id, region_id, state_id, covered_states,
        lane, starts_at, expires_at, page, position_type, ad_size, coverage, strategy,
        reason, granted_by
      ) VALUES (
        v_ad.id, v_ad.owner_id, v_position.id, v_category, v_ad.region_id, v_ad.state_id,
        v_states, v_lane, p_starts_at, p_expires_at, v_position.page, v_position.position_type,
        v_ad.ad_size, v_coverage, v_ad.rotation_strategy, btrim(p_reason), v_admin
      ) RETURNING id INTO v_grant;
      EXIT;
    END IF;
  END LOOP;
  IF v_grant IS NULL THEN
    RAISE EXCEPTION 'No advertising capacity available for the requested period'
      USING ERRCODE = 'P0003';
  END IF;

  FOR v_subscription IN
    SELECT s.id, s.owner_id, s.recurring_consent_at
    FROM public.ad_subscriptions s
    WHERE s.ad_id = v_ad.id AND (s.state IN ('pending', 'active')
      OR s.auto_renew OR s.recurring_consent_at IS NOT NULL)
    FOR UPDATE
  LOOP
    IF v_subscription.recurring_consent_at IS NOT NULL THEN
      INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
      VALUES (v_subscription.id, v_subscription.owner_id, 'revoked');
    END IF;
  END LOOP;
  UPDATE public.ad_subscriptions SET
    state = CASE WHEN state IN ('pending', 'active') THEN 'cancelled' ELSE state END,
    auto_renew = false,
    cancelled_at = CASE WHEN state IN ('pending', 'active')
      THEN COALESCE(cancelled_at, v_now) ELSE cancelled_at END,
    recurring_consent_at = NULL,
    recurring_consent_version = NULL,
    recurring_consent_amount_cents = NULL,
    recurring_consent_event_id = NULL
  WHERE ad_id = v_ad.id
    AND (state IN ('pending', 'active') OR auto_renew OR recurring_consent_at IS NOT NULL);

  UPDATE public.advertisements SET content_status = 'published',
    published_at = COALESCE(published_at, v_now), updated_at = v_now
  WHERE id = v_ad.id AND content_status = 'draft';

  INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
  VALUES (
    v_ad.owner_id, 'complimentary_advertising_granted', 'Complimentary advertising granted',
    'Your advertisement "' || v_ad.title || '" is scheduled for a complimentary placement through ' ||
      to_char(p_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI "UTC"') ||
      '. This grant creates no charge and does not renew automatically.',
    btrim(p_reason)
  );
  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'grant_complimentary_advertising', 'complimentary_ad_grant', v_grant,
    btrim(p_reason), jsonb_build_object(
      'customer_user_id', v_ad.owner_id,
      'ad_id', v_ad.id,
      'position_id', v_position.id,
      'lane', v_lane,
      'starts_at', p_starts_at,
      'expires_at', p_expires_at,
      'automatic_billing', false
    )
  );
  RETURN jsonb_build_object(
    'success', true, 'grant_id', v_grant, 'position_id', v_position.id,
    'lane', v_lane, 'starts_at', p_starts_at, 'expires_at', p_expires_at
  );
END
$$;

CREATE OR REPLACE FUNCTION public.get_visible_ad_positions(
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
    OR (p_state_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.states s WHERE s.id = p_state_id
    )) THEN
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
  WITH candidates AS (
    SELECT pos.id AS pos_id, pos.position_type AS kind, pos.position_number AS number,
      a.id AS advertisement_id, a.title AS ad_title, a.content AS ad_content,
      a.image_url AS ad_image, a.landing_url AS ad_link, r.lane, r.id AS placement_id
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
        OR (p_region_id IS NOT NULL AND r.coverage = 'regional'
          AND v_region_states <@ r.covered_states))
    UNION ALL
    SELECT pos.id, pos.position_type, pos.position_number,
      a.id, a.title, a.content, a.image_url, a.landing_url, g.lane, g.id
    FROM public.ad_positions pos
    JOIN public.complimentary_ad_grants g ON g.position_id = pos.id
    JOIN public.advertisements a ON a.id = g.ad_id
    WHERE pos.page = p_page AND g.category_id IS NOT DISTINCT FROM p_category_id
      AND g.status = 'active' AND g.starts_at <= now() AND g.expires_at > now()
      AND a.content_status = 'published' AND lavairan_private.profile_active(a.owner_id)
      AND a.landing_url IS NOT NULL AND a.landing_url ~* '^https?://[^/[:space:]]+'
      AND a.landing_url !~ '[[:space:]]'
      AND (g.coverage = 'nationwide'
        OR (p_state_id IS NOT NULL AND p_state_id = ANY(g.covered_states))
        OR (p_region_id IS NOT NULL AND g.coverage = 'regional'
          AND v_region_states <@ g.covered_states))
  ), eligible AS (
    SELECT c.*,
      row_number() OVER (PARTITION BY c.pos_id ORDER BY c.lane, c.placement_id) - 1 AS choice,
      count(*) OVER (PARTITION BY c.pos_id) AS choices
    FROM candidates c
  )
  SELECT e.pos_id, e.kind, e.number, e.advertisement_id, e.ad_title,
    e.ad_content, e.ad_image, e.ad_link
  FROM eligible e
  WHERE e.choice = mod(floor(extract(epoch FROM statement_timestamp()) / 10)::bigint, e.choices)
  ORDER BY e.pos_id;
END
$$;

CREATE FUNCTION public.process_customer_lifecycle_expirations()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_now timestamptz := clock_timestamp();
  v_released integer;
  v_grants_expired integer;
  v_event_key text;
  v_item record;
BEGIN
  UPDATE public.ad_reservations r SET
    status = 'cancelled',
    lifecycle_released_at = v_now
  WHERE r.lifecycle_release_at <= v_now
    AND r.lifecycle_released_at IS NULL
    AND r.lifecycle_release_cancelled_at IS NULL
    AND r.status = 'confirmed';
  GET DIAGNOSTICS v_released = ROW_COUNT;

  UPDATE public.ad_purchases p SET is_active = false
  WHERE p.is_active AND EXISTS (
    SELECT 1 FROM public.ad_reservations r
    WHERE r.purchase_id = p.id AND r.lifecycle_released_at = v_now
  ) AND NOT EXISTS (
    SELECT 1 FROM public.ad_reservations r
    WHERE r.purchase_id = p.id AND r.status = 'confirmed'
      AND r.expires_at > v_now
      AND (r.lifecycle_release_at IS NULL OR r.lifecycle_release_cancelled_at IS NOT NULL)
  );

  UPDATE public.complimentary_ad_grants SET
    status = 'expired', expired_at = v_now
  WHERE status = 'active' AND expires_at <= v_now;
  GET DIAGNOSTICS v_grants_expired = ROW_COUNT;

  FOR v_item IN
    SELECT r.id, r.owner_id, r.ad_id, a.title, r.lifecycle_release_at
    FROM public.ad_reservations r JOIN public.advertisements a ON a.id = r.ad_id
    WHERE r.lifecycle_release_at > v_now
      AND r.lifecycle_release_at <= v_now + interval '3 days'
      AND r.lifecycle_released_at IS NULL
      AND r.lifecycle_release_cancelled_at IS NULL
      AND r.status = 'confirmed'
  LOOP
    v_event_key := 'reservation-release-reminder:' || v_item.id::text;
    INSERT INTO public.admin_customer_lifecycle_notification_events(event_key, customer_user_id)
    VALUES (v_event_key, v_item.owner_id) ON CONFLICT DO NOTHING;
    IF FOUND THEN
      INSERT INTO public.customer_notifications(user_id, notification_type, title, message)
      VALUES (
        v_item.owner_id, 'reservation_release_upcoming',
        'Advertising reservation release approaching',
        'The retained reservation for "' || v_item.title || '" is scheduled to release on ' ||
          to_char(v_item.lifecycle_release_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI "UTC"') || '.'
      );
    END IF;
  END LOOP;

  FOR v_item IN
    SELECT g.id, g.owner_id, a.title, g.expires_at, g.reason
    FROM public.complimentary_ad_grants g
    JOIN public.advertisements a ON a.id = g.ad_id
    WHERE g.status = 'active' AND g.expires_at > v_now
      AND g.expires_at <= v_now + interval '3 days'
  LOOP
    v_event_key := 'complimentary-grant-reminder:' || v_item.id::text;
    INSERT INTO public.admin_customer_lifecycle_notification_events(event_key, customer_user_id)
    VALUES (v_event_key, v_item.owner_id) ON CONFLICT DO NOTHING;
    IF FOUND THEN
      INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
      VALUES (
        v_item.owner_id, 'complimentary_advertising_expiring',
        'Complimentary advertising expires soon',
        'The complimentary placement for "' || v_item.title || '" expires on ' ||
          to_char(v_item.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI "UTC"') || '.',
        v_item.reason
      );
    END IF;
  END LOOP;

  FOR v_item IN
    SELECT g.id, g.owner_id, g.ad_id, a.title, g.reason
    FROM public.complimentary_ad_grants g
    JOIN public.advertisements a ON a.id = g.ad_id
    WHERE g.status = 'expired' AND g.expired_at = v_now
  LOOP
    v_event_key := 'complimentary-grant-expired:' || v_item.id::text;
    INSERT INTO public.admin_customer_lifecycle_notification_events(event_key, customer_user_id)
    VALUES (v_event_key, v_item.owner_id) ON CONFLICT DO NOTHING;
    IF FOUND THEN
      INSERT INTO public.customer_notifications(user_id, notification_type, title, message, reason)
      VALUES (
        v_item.owner_id, 'complimentary_advertising_expired',
        'Complimentary advertising ended',
        'The complimentary placement for "' || v_item.title || '" has ended.',
        v_item.reason
      );
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'reservations_released', v_released,
    'complimentary_grants_expired', v_grants_expired
  );
END
$$;

CREATE FUNCTION public.admin_get_customer_payment_reconciliation(p_customer_id uuid)
RETURNS TABLE(
  payment_attempt_id uuid,
  operation text,
  payment_status text,
  amount_cents integer,
  currency text,
  created_at timestamptz,
  completed_at timestamptz,
  flag_id uuid,
  flag_type text,
  flag_reason text,
  flagged_at timestamptz,
  resolved_at timestamptz,
  resolution_note text
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  PERFORM public.require_admin_access();
  IF p_customer_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = p_customer_id AND p.role = 'customer'
  ) THEN
    RAISE EXCEPTION 'Customer account unavailable' USING ERRCODE = 'P0002';
  END IF;
  RETURN QUERY
  SELECT a.id, a.operation, a.status, a.amount_cents, a.currency, a.created_at, a.completed_at,
    f.id, f.flag_type, f.reason, f.flagged_at, f.resolved_at, f.resolution_note
  FROM public.ad_payment_attempts a
  LEFT JOIN public.admin_customer_payment_reconciliation f
    ON f.payment_attempt_id = a.id
  WHERE a.owner_id = p_customer_id
  ORDER BY a.created_at DESC, f.flagged_at DESC;
END
$$;

CREATE FUNCTION public.admin_get_customer_lifecycle_history(p_customer_id uuid)
RETURNS TABLE(
  record_kind text,
  record_id uuid,
  resource_type text,
  resource_id uuid,
  action text,
  reason text,
  created_at timestamptz,
  released_at timestamptz,
  details jsonb
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  PERFORM public.require_admin_access();
  IF p_customer_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles p WHERE p.id = p_customer_id AND p.role = 'customer'
  ) THEN
    RAISE EXCEPTION 'Customer account unavailable' USING ERRCODE = 'P0002';
  END IF;
  RETURN QUERY
  SELECT 'suspension'::text, s.id, s.resource_type, s.resource_id,
    CASE WHEN s.released_at IS NULL THEN 'suspended' ELSE 'reactivated' END,
    COALESCE(s.release_reason, s.reason), s.created_at, s.released_at,
    jsonb_build_object(
      'serious_violation', s.serious_violation,
      'content_status_before', s.content_status_before,
      'created_by', s.created_by,
      'released_by', s.released_by
    )
  FROM public.admin_customer_lifecycle_suspensions s
  WHERE s.customer_user_id = p_customer_id
  UNION ALL
  SELECT 'audit'::text, l.id, l.resource_type, l.resource_id, l.action,
    l.reason, l.created_at, NULL::timestamptz,
    jsonb_build_object('admin_user_id', l.admin_user_id, 'actor_user_id', l.actor_user_id)
      || COALESCE(l.details, '{}'::jsonb)
  FROM public.audit_logs l
  WHERE (l.resource_id = p_customer_id OR l.details ->> 'customer_user_id' = p_customer_id::text)
    AND (
      l.action LIKE 'suspend_customer_%'
      OR l.action LIKE 'reactivate_customer_%'
      OR l.action = 'grant_complimentary_advertising'
      OR l.action LIKE '%customer_payment%'
    )
  ORDER BY 7 DESC, 1, 2;
END
$$;

CREATE FUNCTION public.admin_flag_customer_payment(
  p_payment_attempt_id uuid,
  p_flag_type text,
  p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_customer uuid;
  v_flag uuid;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_payment_attempt_id IS NULL OR p_flag_type IS NULL
    OR p_flag_type NOT IN ('uncertain', 'late', 'disputed')
    OR p_reason IS NULL OR char_length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Payment attempt, reconciliation flag, and reason are required'
      USING ERRCODE = '22023';
  END IF;
  SELECT owner_id INTO v_customer FROM public.ad_payment_attempts
  WHERE id = p_payment_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment attempt unavailable' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO public.admin_customer_payment_reconciliation(
    customer_user_id, payment_attempt_id, flag_type, reason, flagged_by
  ) VALUES (v_customer, p_payment_attempt_id, p_flag_type, btrim(p_reason), v_admin)
  ON CONFLICT (payment_attempt_id, flag_type) WHERE resolved_at IS NULL DO NOTHING
  RETURNING id INTO v_flag;
  IF v_flag IS NULL THEN
    SELECT id INTO v_flag FROM public.admin_customer_payment_reconciliation
    WHERE payment_attempt_id = p_payment_attempt_id AND flag_type = p_flag_type
      AND resolved_at IS NULL;
  END IF;
  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'flag_customer_payment_for_reconciliation',
    'payment_attempt', p_payment_attempt_id, btrim(p_reason),
    jsonb_build_object('customer_user_id', v_customer, 'flag_id', v_flag, 'flag_type', p_flag_type)
  );
  RETURN v_flag;
END
$$;

CREATE FUNCTION public.admin_resolve_customer_payment_flag(
  p_flag_id uuid,
  p_resolution_note text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  v_admin uuid;
  v_attempt uuid;
  v_customer uuid;
BEGIN
  PERFORM public.require_admin_access();
  v_admin := public.get_current_admin();
  IF p_flag_id IS NULL OR p_resolution_note IS NULL
    OR char_length(btrim(p_resolution_note)) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Reconciliation flag and resolution note are required'
      USING ERRCODE = '22023';
  END IF;
  UPDATE public.admin_customer_payment_reconciliation
  SET resolved_at = clock_timestamp(), resolved_by = v_admin,
    resolution_note = btrim(p_resolution_note)
  WHERE id = p_flag_id AND resolved_at IS NULL
  RETURNING payment_attempt_id, customer_user_id INTO v_attempt, v_customer;
  IF NOT FOUND THEN RAISE EXCEPTION 'Open reconciliation flag not found' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO public.audit_logs(
    admin_user_id, actor_user_id, action, resource_type, resource_id, reason, details
  ) VALUES (
    v_admin, v_admin, 'resolve_customer_payment_reconciliation',
    'payment_attempt', v_attempt, btrim(p_resolution_note),
    jsonb_build_object('customer_user_id', v_customer, 'flag_id', p_flag_id)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.suspend_customer_account(p_user_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  RETURN public.admin_suspend_customer_account(p_user_id, p_reason, false);
END
$$;

CREATE OR REPLACE FUNCTION public.suspend_business(p_business_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE v_result jsonb;
BEGIN
  v_result := public.admin_suspend_customer_content('business', p_business_id, p_reason);
  RETURN jsonb_build_object('success', true, 'business_id', p_business_id,
    'suspension_id', v_result -> 'suspension_id');
END
$$;

CREATE OR REPLACE FUNCTION public.suspend_advertisement(p_ad_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  RETURN public.admin_suspend_customer_content('advertisement', p_ad_id, p_reason);
END
$$;

REVOKE ALL ON FUNCTION public.admin_suspend_customer_account(uuid, text, boolean),
  public.admin_reactivate_customer_account(uuid, text),
  public.admin_suspend_customer_content(text, uuid, text),
  public.admin_reactivate_customer_content(text, uuid, text),
  public.admin_grant_complimentary_advertising(uuid, bigint, timestamptz, timestamptz, text),
  public.admin_get_customer_payment_reconciliation(uuid),
  public.admin_get_customer_lifecycle_history(uuid),
  public.admin_flag_customer_payment(uuid, text, text),
  public.admin_resolve_customer_payment_flag(uuid, text),
  public.process_customer_lifecycle_expirations()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_suspend_customer_account(uuid, text, boolean),
  public.admin_reactivate_customer_account(uuid, text),
  public.admin_suspend_customer_content(text, uuid, text),
  public.admin_reactivate_customer_content(text, uuid, text),
  public.admin_grant_complimentary_advertising(uuid, bigint, timestamptz, timestamptz, text),
  public.admin_get_customer_payment_reconciliation(uuid),
  public.admin_get_customer_lifecycle_history(uuid),
  public.admin_flag_customer_payment(uuid, text, text),
  public.admin_resolve_customer_payment_flag(uuid, text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.process_customer_lifecycle_expirations() TO postgres;

REVOKE ALL ON FUNCTION public.get_visible_ad_positions(text, uuid, smallint, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_visible_ad_positions(text, uuid, smallint, uuid)
  TO anon, authenticated;

SELECT cron.schedule(
  'lavairan-customer-lifecycle-expirations',
  '*/5 * * * *',
  'SELECT public.process_customer_lifecycle_expirations();'
);

COMMIT;


