-- Run only against an isolated local database after migration 007 is approved.
-- Synthetic users and prices are rolled back.
\set ON_ERROR_STOP on
\pset pager off
BEGIN;

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR (inet_server_addr() IS NOT NULL AND inet_server_addr() NOT IN ('127.0.0.1'::inet, '::1'::inet))
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '007') THEN
    RAISE EXCEPTION 'Run only as postgres on the local database with migration 007 applied';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f7000000-0000-4000-8000-%')
    OR EXISTS (SELECT 1 FROM public.ad_purchases WHERE NOT inventory_managed AND expires_at > now())
    OR EXISTS (SELECT 1 FROM public.ad_slots WHERE current_ad_id IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.ad_reservations
      WHERE status = 'confirmed' AND expires_at > now()) THEN
    RAISE EXCEPTION 'Test IDs or active advertising inventory already exist';
  END IF;
END
$guard$;

CREATE FUNCTION pg_temp.assert_true(p_ok boolean, p_label text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_ok IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FAIL: %', p_label;
  END IF;
  RAISE NOTICE 'PASS: %', p_label;
END
$$;

SELECT pg_temp.assert_true(
  (SELECT starts_at = '2024-01-31 14:00:00+00'::timestamptz
    AND expires_at = '2024-02-01 05:00:00+00'::timestamptz AND price_cents = 48
   FROM lavairan_private.calendar_subscription_quote('2024-01-31 14:00:00+00', 1500, 'monthly')),
  'January final-day charge rounds to nearest cent');

SELECT pg_temp.assert_true(
  (SELECT expires_at = '2024-03-01 05:00:00+00'::timestamptz AND price_cents = 100
   FROM lavairan_private.calendar_subscription_quote('2024-02-29 17:00:00+00', 2900, 'monthly')),
  'leap-day proration includes the activation day');

SELECT pg_temp.assert_true(
  (SELECT expires_at = '2024-04-01 04:00:00+00'::timestamptz AND price_cents = 3100
   FROM lavairan_private.calendar_subscription_quote('2024-03-01 05:00:00+00', 3100, 'monthly')),
  'monthly boundary follows Eastern daylight saving time');

SELECT pg_temp.assert_true(
  (SELECT expires_at = '2024-05-01 04:00:00+00'::timestamptz AND price_cents = 51
   FROM lavairan_private.calendar_subscription_quote('2024-04-16 12:00:00+00', 101, 'monthly')),
  'half-cent proration rounds up');

SELECT pg_temp.assert_true(
  (SELECT expires_at = '2025-03-10 05:30:00+00'::timestamptz AND price_cents = 114000
   FROM lavairan_private.calendar_subscription_quote('2024-03-10 06:30:00+00', 10000, 'annual', 500)),
  'annual discount and Eastern anniversary');

DO $$
BEGIN
  BEGIN
    PERFORM * FROM lavairan_private.calendar_subscription_quote(now(), 100, 'annual');
    RAISE EXCEPTION 'FAIL: missing annual discount accepted';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    RAISE NOTICE 'PASS: missing annual discount rejected';
  END;
  BEGIN
    PERFORM * FROM lavairan_private.calendar_subscription_quote(now(), 100, 'annual', 10001);
    RAISE EXCEPTION 'FAIL: invalid annual discount accepted';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    RAISE NOTICE 'PASS: invalid annual discount rejected';
  END;
  BEGIN
    PERFORM * FROM lavairan_private.calendar_subscription_quote('2024-01-31 14:00:00+00', 1, 'monthly');
    RAISE EXCEPTION 'FAIL: zero-cent purchase accepted';
  EXCEPTION WHEN SQLSTATE '22003' THEN
    RAISE NOTICE 'PASS: zero-cent purchase rejected';
  END;
END
$$;

CREATE FUNCTION pg_temp.expect_error(p_sql text, p_state text, p_label text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
    IF v_state = p_state THEN RAISE NOTICE 'PASS: %', p_label; RETURN; END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'FAIL: % (expected %)', p_label, p_state;
END
$$;

DO $$
DECLARE v_schema name;
BEGIN
  SELECT nspname INTO STRICT v_schema FROM pg_catalog.pg_namespace WHERE oid = pg_catalog.pg_my_temp_schema();
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO authenticated, service_role', v_schema);
END
$$;
CREATE TEMP TABLE billing_test_ids(label text PRIMARY KEY, id uuid NOT NULL);
GRANT SELECT, INSERT ON billing_test_ids TO authenticated, service_role;

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
SELECT ('f7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'authenticated', 'authenticated', 'calendar-' || n || '@example.invalid', now(), now(), now()
FROM generate_series(1, 2) n;
INSERT INTO public.profiles(id, full_name, role, account_status)
SELECT ('f7000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Calendar test', 'customer', 'active'
FROM generate_series(1, 2) n
ON CONFLICT(id) DO UPDATE SET role = EXCLUDED.role, account_status = EXCLUDED.account_status;
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f7000000-0000-4000-8000-000000000101', id, 'Calendar fixture', NULL, 'calendar_month', true
FROM public.product_types WHERE name = 'Advertisement';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES ('f7000000-0000-4000-8000-000000000102',
  'f7000000-0000-4000-8000-000000000101', 3000, '2000-01-01 00:00:00+00');
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, is_purchasable)
SELECT 'f7000000-0000-4000-8000-000000000103', id, 'Fixed day fixture', 30, true
FROM public.product_types WHERE name = 'Advertisement';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES ('f7000000-0000-4000-8000-000000000104',
  'f7000000-0000-4000-8000-000000000103', 2500, now() - interval '1 day');
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f7000000-0000-4000-8000-000000000106', id, 'Calendar failure fixture', NULL, 'calendar_month', true
FROM public.product_types WHERE name = 'Advertisement';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES ('f7000000-0000-4000-8000-000000000107',
  'f7000000-0000-4000-8000-000000000106', 3000, '2000-01-01 00:00:00+00');
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES ('f7000000-0000-4000-8000-000000000101', NULL, 'homepage', 'left_sidebar', 'small', 'nationwide', 'fixed');
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES ('f7000000-0000-4000-8000-000000000103', 30, 'homepage', 'top_banner', 'small', 'nationwide', 'fixed');
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES ('f7000000-0000-4000-8000-000000000106', NULL, 'homepage', 'right_sidebar', 'small', 'nationwide', 'fixed');
INSERT INTO public.ad_annual_discount(singleton, discount_basis_points) VALUES (true, 500)
ON CONFLICT(singleton) DO UPDATE SET discount_basis_points = EXCLUDED.discount_basis_points;
INSERT INTO public.ad_recurring_terms(version, terms, active)
VALUES ('terms-v1', 'Charge the agreed amount at the agreed billing frequency.', true);
UPDATE public.ad_positions SET ad_size = 'small', enabled = (position_number = 1)
WHERE page = 'homepage' AND position_type = 'left_sidebar' AND coverage = 'nationwide';
UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 1;
UPDATE public.ad_positions SET ad_size = 'small', enabled = (position_number = 1)
WHERE page = 'homepage' AND position_type = 'right_sidebar' AND coverage = 'nationwide';
INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, rotation_strategy, is_nationwide, landing_url)
VALUES
('f7000000-0000-4000-8000-000000000201', 'f7000000-0000-4000-8000-000000000001',
  'Monthly fixture', 'homepage', 'small', 'fixed', true, 'https://example.invalid/'),
('f7000000-0000-4000-8000-000000000202', 'f7000000-0000-4000-8000-000000000002',
  'Annual fixture', 'homepage', 'small', 'fixed', true, 'https://example.invalid/'),
('f7000000-0000-4000-8000-000000000203', 'f7000000-0000-4000-8000-000000000001',
  'Fixed day fixture', 'homepage', 'small', 'fixed', true, 'https://example.invalid/'),
('f7000000-0000-4000-8000-000000000204', 'f7000000-0000-4000-8000-000000000001',
  'Stale and failed renewal fixture', 'homepage', 'small', 'fixed', true, 'https://example.invalid/'),
('f7000000-0000-4000-8000-000000000205', 'f7000000-0000-4000-8000-000000000002',
  'Reallocated initial hold fixture', 'homepage', 'small', 'fixed', true, 'https://example.invalid/');

SELECT pg_temp.assert_true(
  NOT has_function_privilege('authenticated', 'public.verify_ad_purchase(uuid,text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.verify_ad_purchase(uuid,text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.reserve_calendar_ad_renewal(uuid)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'lavairan_private.verify_ad_purchase_006(uuid,text)', 'EXECUTE'),
  'trusted verification and renewal grants');

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f7000000-0000-4000-8000-000000000001"}', true);
SELECT set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000001', true);
SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('fixed_reservation', public.reserve_ad_position(
  'f7000000-0000-4000-8000-000000000203', 'f7000000-0000-4000-8000-000000000103', 'top_banner'));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT period_kind = 'fixed_days' AND duration_days = 30
      AND expires_at = starts_at + 30 * interval '24 hours'
   FROM public.ad_reservations WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'fixed_reservation')),
  'existing fixed-day reservation retains its duration');
INSERT INTO billing_test_ids
SELECT 'fixed_purchase', purchase_id FROM public.ad_reservations
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'fixed_reservation');
UPDATE public.ad_purchases SET payment_intent_id = 'calendar-fixed'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'fixed_purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'fixed_purchase'), 'calendar-fixed-key')->>'success')::boolean,
  'fixed-day verification delegates to the existing verifier');
RESET ROLE;
SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('monthly', public.start_calendar_ad_subscription(
  'f7000000-0000-4000-8000-000000000201', 'f7000000-0000-4000-8000-000000000101', 'left_sidebar', 'monthly'));
SELECT pg_temp.assert_true(
  (SELECT state = 'pending' AND auto_renew AND recurring_consent_at IS NULL
   FROM public.ad_subscriptions WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'renewal preference does not grant recurring-payment consent');
SELECT pg_temp.expect_error(
  format('SELECT public.set_ad_auto_renewal(%L::uuid, true, NULL)', (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  '22023', 'enabling renewal requires explicit consent');
RESET ROLE;

INSERT INTO billing_test_ids
SELECT 'initial_purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'monthly');
UPDATE public.ad_purchases SET payment_intent_id = 'calendar-initial'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'initial_purchase'), 'calendar-initial-key')->>'success')::boolean,
  'trusted payment activates monthly subscription');
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'initial_purchase'), 'calendar-initial-key')->>'idempotent')::boolean,
  'activation verification is idempotent');
SELECT pg_temp.expect_error(
  format('SELECT public.reserve_calendar_ad_renewal(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'P0003', 'renewal denied without recorded consent');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT s.state = 'active' AND s.paid_through = r.expires_at AND r.status = 'confirmed'
      AND r.period_kind = 'monthly' AND r.duration_days IS NULL
   FROM public.ad_subscriptions s JOIN public.ad_subscription_periods sp ON sp.subscription_id = s.id
   JOIN public.ad_reservations r ON r.purchase_id = sp.purchase_id WHERE s.id = (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'activation records confirmed calendar period');

SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'monthly'), true, 'terms-v1', 3000);
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'monthly'), false);
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.reserve_calendar_ad_renewal(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'P0003', 'disabled auto-renewal blocks renewal');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'monthly'), true, 'terms-v1', 3000);
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO billing_test_ids VALUES ('renewal_purchase',
  public.reserve_calendar_ad_renewal((SELECT id FROM billing_test_ids WHERE label = 'monthly')));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT r1.expires_at = r2.starts_at AND r1.position_id = r2.position_id AND r1.lane = r2.lane
      AND r2.price_cents = 3000
   FROM public.ad_reservations r1 CROSS JOIN public.ad_reservations r2
   WHERE r1.purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase')
     AND r2.purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase')),
  'renewal reserves the adjacent period on the same position and lane at full monthly price');
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.get_calendar_ad_charge(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase')),
  'P0003', 'renewal cannot be charged before its billing boundary');
RESET ROLE;

-- Move the two synthetic periods to the previous and current months so the
-- renewal is due without depending on the wall-clock day the test runs.
UPDATE public.ad_reservations SET
  starts_at = ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') - interval '1 month') AT TIME ZONE 'America/New_York'),
  expires_at = (date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York')
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase');
UPDATE public.ad_reservations SET
  starts_at = (date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York'),
  expires_at = ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') + interval '1 month') AT TIME ZONE 'America/New_York')
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase');
UPDATE public.ad_purchases p SET starts_at = r.starts_at, expires_at = r.expires_at
FROM public.ad_reservations r WHERE r.purchase_id = p.id AND p.id IN (
  SELECT id FROM billing_test_ids WHERE label IN ('initial_purchase', 'renewal_purchase'));
UPDATE public.ad_subscriptions SET paid_through = (
  SELECT starts_at FROM public.ad_reservations WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase'))
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'monthly');
UPDATE public.ad_purchases SET payment_intent_id = 'calendar-renewal'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase');
SET LOCAL ROLE service_role;
SELECT public.expire_calendar_ad_subscriptions();
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT state = 'active' FROM public.ad_subscriptions WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'expiry preserves an unexpired renewal hold for payment verification');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.get_calendar_ad_charge((SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase'))->>'amount_cents')::integer = 3000,
  'renewal charge becomes available at its billing boundary');
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase'), 'calendar-renewal-key')->>'success')::boolean,
  'trusted payment confirms adjacent renewal');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.cancel_calendar_ad_subscription((SELECT id FROM billing_test_ids WHERE label = 'monthly'));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT s.state = 'cancelled' AND NOT s.auto_renew AND s.recurring_consent_at IS NULL
      AND s.paid_through = r.expires_at AND r.status = 'confirmed' AND p.is_active
   FROM public.ad_subscriptions s JOIN public.ad_reservations r ON r.purchase_id =
      (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase')
   JOIN public.ad_purchases p ON p.id = r.purchase_id WHERE s.id = (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'cancellation preserves the prepaid period');
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f7000000-0000-4000-8000-000000000002"}', true);
SELECT set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.start_calendar_ad_subscription('f7000000-0000-4000-8000-000000000202',
    'f7000000-0000-4000-8000-000000000101', 'left_sidebar', 'annual')$$,
  'P0003', 'cancellation does not release prepaid capacity');
SELECT pg_temp.expect_error(
  format('SELECT public.cancel_calendar_ad_subscription(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  '42501', 'another customer cannot cancel the subscription');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.reserve_calendar_ad_renewal(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'P0003', 'cancelled subscription cannot renew');
RESET ROLE;

-- Move only the synthetic purchase into the previous calendar month to exercise expiry.
UPDATE public.ad_reservations SET
  starts_at = ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') - interval '1 month') AT TIME ZONE 'America/New_York'),
  expires_at = (date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York')
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase');
UPDATE public.ad_purchases p SET starts_at = r.starts_at, expires_at = r.expires_at
FROM public.ad_reservations r WHERE r.purchase_id = p.id
  AND p.id = (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase');
UPDATE public.ad_reservations SET status = 'cancelled'
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase');
UPDATE public.ad_purchases SET is_active = false WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'renewal_purchase');
UPDATE public.ad_subscriptions SET paid_through = (
  SELECT expires_at FROM public.ad_reservations WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase'))
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'monthly');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(public.expire_calendar_ad_subscriptions() >= 1, 'expiry worker processes ended subscriptions');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT s.state = 'expired' AND r.status = 'expired' AND NOT p.is_active
   FROM public.ad_subscriptions s JOIN public.ad_reservations r ON r.purchase_id =
     (SELECT id FROM billing_test_ids WHERE label = 'initial_purchase')
   JOIN public.ad_purchases p ON p.id = r.purchase_id WHERE s.id = (SELECT id FROM billing_test_ids WHERE label = 'monthly')),
  'expiry releases the reservation and deactivates the purchase');

UPDATE public.pricing SET valid_until =
  ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') + interval '1 month') AT TIME ZONE 'America/New_York')
WHERE id = 'f7000000-0000-4000-8000-000000000102';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES ('f7000000-0000-4000-8000-000000000105', 'f7000000-0000-4000-8000-000000000101', 3700,
  ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') + interval '1 month') AT TIME ZONE 'America/New_York'));

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f7000000-0000-4000-8000-000000000002"}', true);
SELECT set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('annual', public.start_calendar_ad_subscription(
  'f7000000-0000-4000-8000-000000000202', 'f7000000-0000-4000-8000-000000000101', 'left_sidebar', 'annual'));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT r.price_cents = 34200 AND r.period_kind = 'annual' AND sp.discount_basis_points = 500
   FROM public.ad_subscription_periods sp JOIN public.ad_reservations r ON r.purchase_id = sp.purchase_id
   WHERE sp.subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'annual')),
  'annual quote snapshots the configured discount on twelve monthly prices');
INSERT INTO billing_test_ids
SELECT 'annual_purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'annual');
UPDATE public.ad_purchases SET payment_intent_id = 'calendar-annual'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'annual_purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'annual_purchase'), 'calendar-annual-key')->>'success')::boolean,
  'trusted payment activates annual subscription');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT s.state = 'active' AND s.paid_through = r.expires_at AND r.status = 'confirmed'
   FROM public.ad_subscriptions s JOIN public.ad_subscription_periods sp ON sp.subscription_id = s.id
   JOIN public.ad_reservations r ON r.purchase_id = sp.purchase_id WHERE s.id = (SELECT id FROM billing_test_ids WHERE label = 'annual')),
  'annual subscription has a paid confirmed reservation');
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(
  (public.get_ad_renewal_quote((SELECT id FROM billing_test_ids WHERE label = 'annual'))->>'amount_cents')::integer = 42180,
  'renewal quote uses the price effective at the upcoming period');
SELECT pg_temp.expect_error(
  format('SELECT public.set_ad_auto_renewal(%L::uuid, true, %L, 34200)',
    (SELECT id FROM billing_test_ids WHERE label = 'annual'), 'terms-v1'),
  'P0003', 'consent for a different amount is rejected');
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual'), true, 'terms-v1', 42180);
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT e.amount_cents = 42180 AND e.cadence = 'annual'
      AND e.consent_version = 'terms-v1'
      AND e.terms_text = 'Charge the agreed amount at the agreed billing frequency.'
   FROM public.ad_recurring_consent_events e
   WHERE e.subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'annual') AND e.action = 'granted'),
  'consent records amount, frequency and accepted terms');
SELECT pg_temp.expect_error(
  $$UPDATE public.ad_recurring_terms SET terms = 'Changed terms' WHERE version = 'terms-v1'$$,
  '23514', 'accepted recurring terms are immutable');
UPDATE public.pricing SET price_cents = 3800 WHERE id = 'f7000000-0000-4000-8000-000000000105';
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.reserve_calendar_ad_renewal(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'annual')),
  'P0003', 'price changes require renewed consent');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual'), true, 'terms-v1', 43320);
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO billing_test_ids VALUES ('annual_renewal',
  public.reserve_calendar_ad_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual')));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT r1.expires_at = r2.starts_at AND r1.position_id = r2.position_id
      AND r1.lane = r2.lane AND r2.price_cents = 43320
   FROM public.ad_reservations r1 CROSS JOIN public.ad_reservations r2
   WHERE r1.purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'annual_purchase')
     AND r2.purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'annual_renewal')),
  'annual renewal is adjacent and uses the configured discount');
SELECT pg_temp.expect_error(
  $$UPDATE public.pricing SET price_cents = 3900 WHERE id = 'f7000000-0000-4000-8000-000000000105'$$,
  '23514', 'a reserved price snapshot cannot be changed');
SELECT pg_temp.expect_error(
  $$UPDATE public.pricing SET valid_until =
    ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') + interval '2 months') AT TIME ZONE 'America/New_York')
    WHERE id = 'f7000000-0000-4000-8000-000000000105'$$,
  '23514', 'a reserved price remains effective through its billing boundary');

UPDATE public.ad_reservations SET hold_expires_at = clock_timestamp() - interval '1 second'
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'annual_renewal');
UPDATE public.ad_purchases SET payment_intent_id = 'annual-expired-hold'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'annual_renewal');
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.get_calendar_ad_charge(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'annual_renewal')),
  'P0003', 'expired renewal hold cannot authorize a charge');
SELECT pg_temp.assert_true(
  public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'annual_renewal'), 'annual-expired-key')->>'status'
    = 'reconciliation_required',
  'payment received after an expired renewal hold requires reconciliation');
SELECT pg_temp.assert_true(
  public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'annual_renewal'), 'annual-expired-key')->>'status'
    = 'reconciliation_required',
  'late renewal reconciliation is idempotent');
INSERT INTO billing_test_ids VALUES ('annual_withdrawn',
  public.reserve_calendar_ad_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual')));
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual'), false);
RESET ROLE;
UPDATE public.ad_purchases SET payment_intent_id = 'annual-withdrawn'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'annual_withdrawn');
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.get_calendar_ad_charge(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'annual_withdrawn')),
  'P0003', 'withdrawn consent blocks an already reserved charge');
SELECT pg_temp.assert_true(
  public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'annual_withdrawn'), 'annual-withdrawn-key')->>'status'
    = 'reconciliation_required',
  'payment after consent withdrawal requires reconciliation');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual'), true, 'terms-v1', 43320);
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO billing_test_ids VALUES ('annual_cancelled',
  public.reserve_calendar_ad_renewal((SELECT id FROM billing_test_ids WHERE label = 'annual')));
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.cancel_calendar_ad_subscription((SELECT id FROM billing_test_ids WHERE label = 'annual'));
RESET ROLE;
UPDATE public.ad_purchases SET payment_intent_id = 'annual-cancelled'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'annual_cancelled');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'annual_cancelled'), 'annual-cancelled-key')->>'status'
    = 'reconciliation_required',
  'payment after cancellation requires reconciliation');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f7000000-0000-4000-8000-000000000001"}', true);
SELECT set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000001', true);
SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('stale_subscription', public.start_calendar_ad_subscription(
  'f7000000-0000-4000-8000-000000000204', 'f7000000-0000-4000-8000-000000000106', 'right_sidebar', 'monthly'));
RESET ROLE;
INSERT INTO billing_test_ids
SELECT 'stale_purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'stale_subscription');
UPDATE public.ad_reservations SET
  starts_at = (((clock_timestamp() AT TIME ZONE 'America/New_York')::date - 1)::timestamp
    AT TIME ZONE 'America/New_York'),
  expires_at = ((date_trunc('month', ((clock_timestamp() AT TIME ZONE 'America/New_York')::date - 1)::timestamp)
    + interval '1 month') AT TIME ZONE 'America/New_York')
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'stale_purchase');
UPDATE public.ad_purchases p SET starts_at = r.starts_at, expires_at = r.expires_at,
  payment_intent_id = 'stale-initial-payment'
FROM public.ad_reservations r WHERE r.purchase_id = p.id
  AND p.id = (SELECT id FROM billing_test_ids WHERE label = 'stale_purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.get_calendar_ad_charge(%L::uuid)', (SELECT id FROM billing_test_ids WHERE label = 'stale_purchase')),
  'P0003', 'stale initial quote cannot authorize a charge');
SELECT pg_temp.assert_true(
  public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'stale_purchase'), 'stale-initial-key')->>'status'
    = 'reconciliation_required',
  'payment received after the quote date changes requires reconciliation');
RESET ROLE;

SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('expired_initial_uncontested_subscription',
  public.start_calendar_ad_subscription(
    'f7000000-0000-4000-8000-000000000204', 'f7000000-0000-4000-8000-000000000106',
    'right_sidebar', 'monthly'));
RESET ROLE;
INSERT INTO billing_test_ids
SELECT 'expired_initial_uncontested_purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_uncontested_subscription');
UPDATE public.ad_reservations SET hold_expires_at = clock_timestamp() - interval '1 second'
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_uncontested_purchase');
UPDATE public.ad_purchases SET payment_intent_id = 'expired-initial-uncontested'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_uncontested_purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  public.verify_ad_purchase(
    (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_uncontested_purchase'),
    'expired-initial-uncontested-key')->>'status' = 'reconciliation_required',
  'payment for an expired uncontested initial hold requires reconciliation');
SELECT pg_temp.assert_true(
  public.verify_ad_purchase(
    (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_uncontested_purchase'),
    'expired-initial-uncontested-key')->>'status' = 'reconciliation_required',
  'duplicate callback for expired uncontested initial hold is idempotent');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT r.status = 'expired' AND s.state = 'pending'
      AND NOT p.payment_verified AND NOT p.is_active
      AND (SELECT count(*) = 1 FROM public.ad_payment_reconciliation recon
        WHERE recon.purchase_id = p.id AND recon.idempotency_key = 'expired-initial-uncontested-key')
   FROM public.ad_reservations r
   JOIN public.ad_purchases p ON p.id = r.purchase_id
   JOIN public.ad_subscription_periods sp ON sp.purchase_id = p.id
   JOIN public.ad_subscriptions s ON s.id = sp.subscription_id
   WHERE p.id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_uncontested_purchase')),
  'expired uncontested initial hold remains inactive with one reconciliation record');

SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('expired_initial_reallocated_subscription',
  public.start_calendar_ad_subscription(
    'f7000000-0000-4000-8000-000000000204', 'f7000000-0000-4000-8000-000000000106',
    'right_sidebar', 'monthly'));
RESET ROLE;
INSERT INTO billing_test_ids
SELECT 'expired_initial_reallocated_purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_reallocated_subscription');
UPDATE public.ad_reservations SET hold_expires_at = clock_timestamp() - interval '1 second'
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_reallocated_purchase');
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f7000000-0000-4000-8000-000000000002"}', true);
SELECT set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000002', true);
SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('replacement_initial_subscription',
  public.start_calendar_ad_subscription(
    'f7000000-0000-4000-8000-000000000205', 'f7000000-0000-4000-8000-000000000106',
    'right_sidebar', 'monthly'));
RESET ROLE;
INSERT INTO billing_test_ids
SELECT 'replacement_initial_purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'replacement_initial_subscription');
UPDATE public.ad_purchases SET payment_intent_id = 'expired-initial-reallocated'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_reallocated_purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  public.verify_ad_purchase(
    (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_reallocated_purchase'),
    'expired-initial-reallocated-key')->>'status' = 'reconciliation_required',
  'payment for an expired reallocated initial hold requires reconciliation');
SELECT pg_temp.assert_true(
  public.verify_ad_purchase(
    (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_reallocated_purchase'),
    'expired-initial-reallocated-key')->>'status' = 'reconciliation_required',
  'duplicate callback for expired reallocated initial hold is idempotent');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT old_r.status = 'expired' AND replacement_r.status = 'held'
      AND NOT old_p.payment_verified AND NOT old_p.is_active
      AND NOT replacement_p.payment_verified
      AND old_s.state = 'pending' AND replacement_s.state = 'pending'
      AND (SELECT count(*) = 1 FROM public.ad_payment_reconciliation recon
        WHERE recon.purchase_id = old_p.id AND recon.idempotency_key = 'expired-initial-reallocated-key')
   FROM public.ad_reservations old_r
   JOIN public.ad_purchases old_p ON old_p.id = old_r.purchase_id
   JOIN public.ad_subscription_periods old_sp ON old_sp.purchase_id = old_p.id
   JOIN public.ad_subscriptions old_s ON old_s.id = old_sp.subscription_id
   CROSS JOIN public.ad_reservations replacement_r
   JOIN public.ad_purchases replacement_p ON replacement_p.id = replacement_r.purchase_id
   JOIN public.ad_subscription_periods replacement_sp ON replacement_sp.purchase_id = replacement_p.id
   JOIN public.ad_subscriptions replacement_s ON replacement_s.id = replacement_sp.subscription_id
   WHERE old_p.id = (SELECT id FROM billing_test_ids WHERE label = 'expired_initial_reallocated_purchase')
     AND replacement_p.id = (SELECT id FROM billing_test_ids WHERE label = 'replacement_initial_purchase')),
  'expired reallocated initial hold reconciles without activating or displacing either subscription');
UPDATE public.ad_reservations SET status = 'cancelled'
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'replacement_initial_purchase');

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f7000000-0000-4000-8000-000000000001"}', true);
SELECT set_config('request.jwt.claim.sub', 'f7000000-0000-4000-8000-000000000001', true);
SET LOCAL ROLE authenticated;
INSERT INTO billing_test_ids VALUES ('failed_subscription', public.start_calendar_ad_subscription(
  'f7000000-0000-4000-8000-000000000204', 'f7000000-0000-4000-8000-000000000106', 'right_sidebar', 'monthly'));
RESET ROLE;
INSERT INTO billing_test_ids
SELECT 'failed_initial', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM billing_test_ids WHERE label = 'failed_subscription');
UPDATE public.ad_purchases SET payment_intent_id = 'failed-initial'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'failed_initial');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'failed_initial'), 'failed-initial-key')->>'success')::boolean,
  'failed-renewal fixture has a verified initial period');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM billing_test_ids WHERE label = 'failed_subscription'), true, 'terms-v1', 3000);
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO billing_test_ids VALUES ('failed_renewal',
  public.reserve_calendar_ad_renewal((SELECT id FROM billing_test_ids WHERE label = 'failed_subscription')));
RESET ROLE;
UPDATE public.ad_reservations SET
  starts_at = ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') - interval '1 month') AT TIME ZONE 'America/New_York'),
  expires_at = (date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York')
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'failed_initial');
UPDATE public.ad_reservations SET
  starts_at = (date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York'),
  expires_at = ((date_trunc('month', clock_timestamp() AT TIME ZONE 'America/New_York') + interval '1 month') AT TIME ZONE 'America/New_York'),
  hold_expires_at = clock_timestamp() - interval '1 second'
WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'failed_renewal');
UPDATE public.ad_purchases p SET starts_at = r.starts_at, expires_at = r.expires_at
FROM public.ad_reservations r WHERE r.purchase_id = p.id AND p.id IN (
  SELECT id FROM billing_test_ids WHERE label IN ('failed_initial', 'failed_renewal'));
UPDATE public.ad_subscriptions SET paid_through = (
  SELECT starts_at FROM public.ad_reservations WHERE purchase_id = (SELECT id FROM billing_test_ids WHERE label = 'failed_renewal'))
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'failed_subscription');
SET LOCAL ROLE service_role;
SELECT public.expire_calendar_ad_subscriptions();
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT s.state = 'expired' AND r.status = 'expired' AND NOT p.is_active
   FROM public.ad_subscriptions s JOIN public.ad_reservations r ON r.purchase_id =
     (SELECT id FROM billing_test_ids WHERE label = 'failed_renewal')
   JOIN public.ad_purchases p ON p.id = r.purchase_id
   WHERE s.id = (SELECT id FROM billing_test_ids WHERE label = 'failed_subscription')),
  'failed renewal expires the subscription and releases the unpaid hold');
UPDATE public.ad_purchases SET payment_intent_id = 'failed-renewal-late'
WHERE id = (SELECT id FROM billing_test_ids WHERE label = 'failed_renewal');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  public.verify_ad_purchase((SELECT id FROM billing_test_ids WHERE label = 'failed_renewal'), 'failed-renewal-late-key')->>'status'
    = 'reconciliation_required',
  'late payment after failed renewal requires reconciliation');
RESET ROLE;

ROLLBACK;
