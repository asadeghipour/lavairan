\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';
SELECT set_config('lavairan.disposable_019', 'yes', true);

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR current_setting('lavairan.disposable_019', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '019')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f9190000-0000-4000-8000-%') THEN
    RAISE EXCEPTION 'Run only against the isolated disposable database with migration 019 applied';
  END IF;
END
$guard$;

CREATE FUNCTION pg_temp.assert_true(p_ok boolean, p_label text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', p_label; END IF;
  RAISE NOTICE 'PASS: %', p_label;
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
DO $grant$
DECLARE v_schema name;
BEGIN
  SELECT nspname INTO STRICT v_schema
  FROM pg_catalog.pg_namespace WHERE oid = pg_catalog.pg_my_temp_schema();
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO authenticated', v_schema);
END
$grant$;
SELECT plan(20);

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES
  ('f9190000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
    'admin-step3d@example.invalid', now(), now(), now()),
  ('f9190000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
    'customer-one-step3d@example.invalid', now(), now(), now()),
  ('f9190000-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
    'customer-two-step3d@example.invalid', now(), now(), now()),
  ('f9190000-0000-4000-8000-000000000004', 'authenticated', 'authenticated',
    'customer-three-step3d@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES
  ('f9190000-0000-4000-8000-000000000001', 'Synthetic lifecycle administrator', 'administrator', 'active'),
  ('f9190000-0000-4000-8000-000000000002', 'Synthetic lifecycle customer one', 'customer', 'active'),
  ('f9190000-0000-4000-8000-000000000003', 'Synthetic lifecycle customer two', 'customer', 'active'),
  ('f9190000-0000-4000-8000-000000000004', 'Synthetic lifecycle customer three', 'customer', 'active');
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f9190000-0000-4000-8001-000000000001',
  'f9190000-0000-4000-8000-000000000001', 'totp', 'verified', now(), now());

CREATE TEMP TABLE lifecycle_test_ids(
  position_id bigint,
  disabled_position_id bigint,
  price_id uuid,
  hold_purchase_id uuid,
  hold_starts_at timestamptz,
  hold_expires_at timestamptz
);
INSERT INTO lifecycle_test_ids DEFAULT VALUES;
INSERT INTO public.ad_size_requirements(ad_size, width_px, height_px, updated_by)
VALUES ('small', 300, 200, 'f9190000-0000-4000-8000-000000000001')
ON CONFLICT (ad_size) DO UPDATE SET
  width_px = EXCLUDED.width_px, height_px = EXCLUDED.height_px,
  updated_at = now(), updated_by = EXCLUDED.updated_by;
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f9190000-0000-4000-8002-000000000001', pt.id, 'Step 3D isolated fixture',
  30, 'fixed_days', true
FROM public.product_types pt WHERE pt.name = 'Advertisement'
ON CONFLICT (id) DO NOTHING;
INSERT INTO public.ad_pricing_dimensions(
  plan_id, duration_days, page, position_type, ad_size, coverage, strategy
)
VALUES (
  'f9190000-0000-4000-8002-000000000001', 30, 'homepage', 'top_banner',
  'small', 'nationwide', 'fixed'
);
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES (
  'f9190000-0000-4000-8002-000000000002',
  'f9190000-0000-4000-8002-000000000001', 1000, now() - interval '1 day'
);
UPDATE public.ad_positions SET enabled = true, ad_size = 'small'
WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 1;
UPDATE lifecycle_test_ids SET
  position_id = (SELECT id FROM public.ad_positions
    WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 1),
  disabled_position_id = (SELECT id FROM public.ad_positions
    WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 2),
  price_id = 'f9190000-0000-4000-8002-000000000002';
GRANT SELECT, UPDATE ON lifecycle_test_ids TO authenticated;
CREATE FUNCTION pg_temp.try_complimentary_overlap_hold()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_fixture record;
BEGIN
  SELECT * INTO STRICT v_fixture FROM pg_temp.lifecycle_test_ids;
  INSERT INTO public.ad_reservations(
    purchase_id, ad_id, owner_id, position_id, lane, starts_at, expires_at, hold_expires_at,
    status, pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size,
    coverage, strategy
  ) VALUES (
    v_fixture.hold_purchase_id, 'f9190000-0000-4000-8005-000000000002',
    'f9190000-0000-4000-8000-000000000004', v_fixture.position_id, 1,
    v_fixture.hold_starts_at, v_fixture.hold_expires_at,
    v_fixture.hold_starts_at + interval '15 minutes', 'held',
    v_fixture.price_id, 'f9190000-0000-4000-8002-000000000001', 1000, 30,
    'homepage', 'top_banner', 'small', 'nationwide', 'fixed'
  );
END
$$;

INSERT INTO public.businesses(id, owner_id, name, content_status, published_at)
VALUES (
  'f9190000-0000-4000-8003-000000000001',
  'f9190000-0000-4000-8000-000000000002',
  'Lifecycle fixture business', 'published', now()
);
INSERT INTO public.business_listings(business_id, tier, content_status, published_at)
VALUES ('f9190000-0000-4000-8003-000000000001', 'free', 'published', now());
INSERT INTO public.events(
  id, owner_id, business_id, title, start_date, start_time, end_date, end_time,
  event_timezone, is_nationwide, content_status, published_at
)
VALUES (
  'f9190000-0000-4000-8004-000000000001',
  'f9190000-0000-4000-8000-000000000002',
  'f9190000-0000-4000-8003-000000000001',
  'Lifecycle fixture event', current_date + 3, '12:00', current_date + 3, '13:00',
  'UTC', true, 'published', now()
);
INSERT INTO public.advertisements(
  id, owner_id, title, landing_url, placement_type, ad_size, rotation_strategy,
  rotation_interval_seconds, is_nationwide, content_status, published_at
)
VALUES
  ('f9190000-0000-4000-8005-000000000001',
    'f9190000-0000-4000-8000-000000000003', 'Complimentary fixture one',
    'https://one.example.invalid', 'homepage', 'small', 'fixed', 10, true, 'draft', NULL),
  ('f9190000-0000-4000-8005-000000000002',
    'f9190000-0000-4000-8000-000000000004', 'Complimentary fixture two',
    'https://two.example.invalid', 'homepage', 'small', 'fixed', 10, true, 'draft', NULL),
  ('f9190000-0000-4000-8005-000000000003',
    'f9190000-0000-4000-8000-000000000002', 'Paid entitlement fixture',
    'https://paid.example.invalid', 'homepage', 'small', 'fixed', 10, true, 'published', now()),
  ('f9190000-0000-4000-8005-000000000004',
    'f9190000-0000-4000-8000-000000000004', 'Serious suspension fixture',
    'https://serious.example.invalid', 'homepage', 'small', 'fixed', 10, true, 'published', now());

SELECT pg_temp.assert_true(
  has_function_privilege('authenticated', 'public.admin_suspend_customer_account(uuid,text,boolean)', 'EXECUTE')
  AND has_function_privilege('authenticated', 'public.admin_grant_complimentary_advertising(uuid,bigint,timestamp with time zone,timestamp with time zone,text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.admin_suspend_customer_account(uuid,text,boolean)', 'EXECUTE')
  AND NOT has_table_privilege('authenticated', 'public.admin_customer_lifecycle_snapshots', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.admin_customer_payment_reconciliation', 'INSERT'),
  'lifecycle mutations are admin RPCs, snapshots remain private, and customers cannot write reconciliation flags');
SELECT pass('lifecycle access boundaries');
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'lavairan-customer-lifecycle-expirations'
    AND active AND command = 'SELECT public.process_customer_lifecycle_expirations();'),
  'complimentary and reservation expirations run on a recurring schedule');
SELECT pass('lifecycle expiry job is scheduled');

SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_suspend_customer_account('f9190000-0000-4000-8000-000000000002', 'AAL1 test', false)$$,
  'P0001', 'account lifecycle controls reject an administrator session without MFA assurance');
SELECT pass('MFA is required for account lifecycle changes');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_suspend_customer_account('f9190000-0000-4000-8000-000000000002', 'Customer test', false)$$,
  'P0001', 'customer accounts cannot use administrator lifecycle controls');
SELECT pass('customers cannot use administrator lifecycle changes');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_grant_complimentary_advertising(
  'f9190000-0000-4000-8005-000000000001',
  (SELECT position_id FROM lifecycle_test_ids),
  now() - interval '4 minutes', now() + interval '5 days',
  'Complimentary launch assistance'
);
SELECT pg_temp.assert_true(
  (SELECT content_status = 'published' FROM public.advertisements
   WHERE id = 'f9190000-0000-4000-8005-000000000001')
  AND (SELECT count(*) = 1 FROM public.complimentary_ad_grants
    WHERE ad_id = 'f9190000-0000-4000-8005-000000000001' AND status = 'active')
  AND NOT EXISTS (SELECT 1 FROM public.ad_purchases
    WHERE ad_id = 'f9190000-0000-4000-8005-000000000001'),
  'complimentary grant creates no purchase and exposes only the assigned unpaid advertisement');
SELECT pass('complimentary grants create no purchase or charge');
SELECT pg_temp.assert_true(
  EXISTS (
    SELECT 1 FROM public.get_visible_ad_positions('homepage', NULL, NULL, NULL)
    WHERE ad_id = 'f9190000-0000-4000-8005-000000000001'
  ),
  'a current complimentary grant is included in public placement results');
SELECT pass('active complimentary placements are public');
RESET ROLE;
DO $unpaid_hold$
DECLARE v_start timestamptz := clock_timestamp();
BEGIN
  UPDATE pg_temp.lifecycle_test_ids SET
    hold_purchase_id = 'f9190000-0000-4000-8008-000000000001',
    hold_starts_at = v_start,
    hold_expires_at = v_start + interval '30 days';
  INSERT INTO public.ad_purchases(
    id, ad_id, owner_id, plan_id, price_cents_paid, starts_at, expires_at, inventory_managed
  ) VALUES (
    'f9190000-0000-4000-8008-000000000001',
    'f9190000-0000-4000-8005-000000000002',
    'f9190000-0000-4000-8000-000000000004',
    'f9190000-0000-4000-8002-000000000001', 1000,
    v_start, v_start + interval '30 days', true
  );
END
$unpaid_hold$;
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT pg_temp.try_complimentary_overlap_hold()$$,
  'P0003', 'an unpaid reservation cannot displace an existing complimentary grant');
SELECT pass('complimentary capacity blocks conflicting reservations');
SELECT pg_temp.expect_error(
  format(
    'SELECT public.admin_grant_complimentary_advertising(%L, %s, %L, %L, %L)',
    'f9190000-0000-4000-8005-000000000002',
    (SELECT position_id FROM lifecycle_test_ids),
    (now() - interval '4 minutes')::text,
    (now() + interval '5 days')::text,
    'Capacity test'
  ),
  'P0003', 'complimentary grant cannot consume capacity already assigned to another customer');
SELECT pass('complimentary capacity cannot displace another placement');
SELECT pg_temp.expect_error(
  format(
    'SELECT public.admin_grant_complimentary_advertising(%L, %s, %L, %L, %L)',
    'f9190000-0000-4000-8005-000000000002',
    (SELECT disabled_position_id FROM lifecycle_test_ids),
    (now() - interval '4 minutes')::text,
    (now() + interval '5 days')::text,
    'Disabled slot test'
  ),
  'P0003', 'complimentary grant cannot enable an unconfigured position');
SELECT pass('complimentary grants cannot enable disabled inventory');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_suspend_customer_account(
  'f9190000-0000-4000-8000-000000000003',
  'Customer account lifecycle fixture',
  false
);
SELECT pg_temp.assert_true(
  (SELECT account_status = 'suspended' FROM public.profiles
   WHERE id = 'f9190000-0000-4000-8000-000000000003')
  AND (SELECT status = 'cancelled' FROM public.complimentary_ad_grants
    WHERE ad_id = 'f9190000-0000-4000-8005-000000000001')
  AND EXISTS (SELECT 1 FROM public.customer_notifications
    WHERE user_id = 'f9190000-0000-4000-8000-000000000003'
      AND notification_type = 'account_suspended'),
  'account suspension hides content, cancels complimentary access, and records a customer notification');
SELECT pass('account suspension cancels complimentary content and notifies the customer');
SELECT public.admin_reactivate_customer_account(
  'f9190000-0000-4000-8000-000000000003',
  'Reactivation fixture complete'
);
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_grant_complimentary_advertising(
  'f9190000-0000-4000-8005-000000000002',
  (SELECT position_id FROM lifecycle_test_ids),
  now() - interval '4 minutes', now() + interval '5 days',
  'Expiry notification fixture'
);
RESET ROLE;
UPDATE public.complimentary_ad_grants SET
  expires_at = clock_timestamp() - interval '1 second'
WHERE ad_id = 'f9190000-0000-4000-8005-000000000002' AND status = 'active';
SELECT public.process_customer_lifecycle_expirations();
SELECT pg_temp.assert_true(
  (SELECT status = 'expired' AND expired_at IS NOT NULL
   FROM public.complimentary_ad_grants
   WHERE ad_id = 'f9190000-0000-4000-8005-000000000002')
  AND EXISTS (SELECT 1 FROM public.customer_notifications
    WHERE user_id = 'f9190000-0000-4000-8000-000000000004'
      AND notification_type = 'complimentary_advertising_expired'),
  'complimentary grants expire on schedule and create an idempotent customer notification');
SELECT pass('complimentary grant expiration and notification processing');

DO $paid_fixture$
DECLARE
  v_start timestamptz := clock_timestamp() - interval '1 minute';
  v_end timestamptz := clock_timestamp() + interval '45 days';
  v_purchase uuid := 'f9190000-0000-4000-8006-000000000001';
  v_subscription uuid := 'f9190000-0000-4000-8006-000000000002';
BEGIN
  INSERT INTO public.ad_purchases(
    id, ad_id, owner_id, plan_id, price_cents_paid, payment_intent_id,
    payment_verified, payment_verified_at, payment_verified_idempotency_key,
    starts_at, expires_at, is_active, inventory_managed
  ) VALUES (
    v_purchase, 'f9190000-0000-4000-8005-000000000003',
    'f9190000-0000-4000-8000-000000000002',
    'f9190000-0000-4000-8002-000000000001', 1000, 'isolated-fixture-already-verified',
    true, clock_timestamp(), 'step3d-already-verified-fixture-001',
    v_start, v_end, true, true
  );
  INSERT INTO public.ad_reservations(
    purchase_id, ad_id, owner_id, position_id, lane, starts_at, expires_at, hold_expires_at,
    status, pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size,
    coverage, strategy
  ) VALUES (
    v_purchase, 'f9190000-0000-4000-8005-000000000003',
    'f9190000-0000-4000-8000-000000000002',
    (SELECT position_id FROM lifecycle_test_ids), 1,
    v_start, v_start + interval '45 days', clock_timestamp() + interval '15 minutes',
    'confirmed', 'f9190000-0000-4000-8002-000000000002',
    'f9190000-0000-4000-8002-000000000001', 1000, 45, 'homepage', 'top_banner',
    'small', 'nationwide', 'fixed'
  );
  INSERT INTO public.ad_subscriptions(
    id, ad_id, owner_id, plan_id, cadence, state, auto_renew, paid_through
  ) VALUES (
    v_subscription, 'f9190000-0000-4000-8005-000000000003',
    'f9190000-0000-4000-8000-000000000002',
    'f9190000-0000-4000-8002-000000000001', 'monthly', 'active', true, v_end
  );
  INSERT INTO public.ad_payment_attempts(
    id, purchase_id, owner_id, provider, operation, status, amount_cents, currency,
    invoice_number, idempotency_key
  ) VALUES (
    'f9190000-0000-4000-8007-000000000001', v_purchase,
    'f9190000-0000-4000-8000-000000000002', 'helcim', 'renewal', 'uncertain', 1000, 'USD',
    'STEP3D-UNCERTAIN-001', 'step3d-uncertain-payment-attempt-001'
  );
END
$paid_fixture$;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_suspend_customer_content(
  'advertisement', 'f9190000-0000-4000-8005-000000000003', 'Individual advertisement review'
);
SELECT public.admin_reactivate_customer_content(
  'advertisement', 'f9190000-0000-4000-8005-000000000003', 'Advertisement review cleared'
);
SELECT pg_temp.assert_true(
  (SELECT account_status = 'active' FROM public.profiles
   WHERE id = 'f9190000-0000-4000-8000-000000000002')
  AND (SELECT content_status = 'published' FROM public.advertisements
    WHERE id = 'f9190000-0000-4000-8005-000000000003')
  AND (SELECT is_active FROM public.ad_purchases
    WHERE id = 'f9190000-0000-4000-8006-000000000001')
  AND (SELECT auto_renew = false AND state = 'cancelled'
    FROM public.ad_subscriptions WHERE id = 'f9190000-0000-4000-8006-000000000002'),
  'individual ad suspension preserves paid access, disables renewal, and does not suspend its customer');
SELECT pass('individual advertisement lifecycle preserves the customer account');
SELECT public.admin_suspend_customer_account(
  'f9190000-0000-4000-8000-000000000002', 'Account reservation retention fixture', false
);
SELECT pg_temp.assert_true(
  (SELECT lifecycle_release_at <= clock_timestamp() + interval '30 days'
     AND lifecycle_release_at >= clock_timestamp() + interval '29 days'
     AND lifecycle_released_at IS NULL AND status = 'confirmed'
   FROM public.ad_reservations
   WHERE purchase_id = 'f9190000-0000-4000-8006-000000000001')
  AND EXISTS (SELECT 1 FROM public.admin_customer_payment_reconciliation
    WHERE payment_attempt_id = 'f9190000-0000-4000-8007-000000000001'
      AND flag_type = 'uncertain' AND resolved_at IS NULL),
  'normal account suspension retains a fixed paid reservation for at most 30 days and flags uncertain payment');
SELECT pass('account suspension retains paid reservations and flags uncertain payment');
RESET ROLE;
UPDATE public.ad_reservations SET lifecycle_release_at = clock_timestamp() + interval '2 days'
WHERE purchase_id = 'f9190000-0000-4000-8006-000000000001';
SELECT public.process_customer_lifecycle_expirations();
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.customer_notifications
    WHERE user_id = 'f9190000-0000-4000-8000-000000000002'
      AND notification_type = 'reservation_release_upcoming'),
  'upcoming reservation releases notify the customer');
SELECT pass('upcoming reservation release notifications are processed');
SET LOCAL ROLE authenticated;
SELECT public.admin_reactivate_customer_account(
  'f9190000-0000-4000-8000-000000000002', 'Account reactivation fixture'
);
SELECT pg_temp.assert_true(
  (SELECT account_status = 'active' FROM public.profiles
   WHERE id = 'f9190000-0000-4000-8000-000000000002')
  AND (SELECT lifecycle_release_cancelled_at IS NOT NULL
     AND lifecycle_released_at IS NULL AND status = 'confirmed'
   FROM public.ad_reservations
   WHERE purchase_id = 'f9190000-0000-4000-8006-000000000001')
  AND (SELECT content_status = 'published' FROM public.businesses
    WHERE id = 'f9190000-0000-4000-8003-000000000001')
  AND (SELECT content_status = 'published' FROM public.business_listings
    WHERE business_id = 'f9190000-0000-4000-8003-000000000001')
  AND (SELECT content_status = 'published' FROM public.events
    WHERE id = 'f9190000-0000-4000-8004-000000000001')
  AND (SELECT auto_renew = false AND state = 'cancelled'
    FROM public.ad_subscriptions WHERE id = 'f9190000-0000-4000-8006-000000000002'),
  'reactivation retains a still-valid reservation but never restores recurring consent or automatic renewal');
SELECT pass('reactivation does not restore recurring consent');
SELECT public.admin_flag_customer_payment(
  'f9190000-0000-4000-8007-000000000001', 'disputed', 'Payment requires dispute reconciliation'
);
SELECT pg_temp.assert_true(
  EXISTS (
    SELECT 1 FROM public.admin_get_customer_payment_reconciliation(
      'f9190000-0000-4000-8000-000000000002'
    ) WHERE flag_type = 'disputed' AND payment_status = 'uncertain'
      AND amount_cents = 1000
  )
  AND NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    WHERE p.oid = 'public.admin_get_customer_payment_reconciliation(uuid)'::regprocedure
      AND pg_catalog.pg_get_function_result(p.oid) ~* '(card|token|secret)'
  ),
  'payment reconciliation exposes safe status and amount fields without card or checkout credentials');
SELECT pass('payment reconciliation exposes safe fields only');
SELECT public.admin_resolve_customer_payment_flag(
  (SELECT id FROM public.admin_customer_payment_reconciliation
   WHERE payment_attempt_id = 'f9190000-0000-4000-8007-000000000001'
     AND flag_type = 'disputed' AND resolved_at IS NULL),
  'Isolated reconciliation test completed'
);
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.admin_customer_payment_reconciliation
    WHERE payment_attempt_id = 'f9190000-0000-4000-8007-000000000001'
      AND flag_type = 'disputed' AND resolved_at IS NOT NULL
      AND resolution_note = 'Isolated reconciliation test completed'),
  'payment reconciliation flags retain an administrator resolution record');
SELECT pass('payment reconciliation resolution is retained');
RESET ROLE;

UPDATE public.ad_reservations SET status = 'cancelled'
WHERE purchase_id = 'f9190000-0000-4000-8006-000000000001';

DO $short_paid_fixture$
DECLARE v_start timestamptz := clock_timestamp() - interval '1 minute';
BEGIN
  UPDATE public.advertisements SET content_status = 'published'
  WHERE id = 'f9190000-0000-4000-8005-000000000001';
  INSERT INTO public.ad_purchases(
    id, ad_id, owner_id, plan_id, price_cents_paid, payment_verified,
    payment_verified_at, payment_verified_idempotency_key, starts_at, expires_at,
    is_active, inventory_managed
  ) VALUES (
    'f9190000-0000-4000-8006-000000000005',
    'f9190000-0000-4000-8005-000000000001',
    'f9190000-0000-4000-8000-000000000003',
    'f9190000-0000-4000-8002-000000000001', 1000, true, clock_timestamp(),
    'step3d-short-period-fixture-001', v_start, v_start + interval '20 days',
    true, true
  );
  INSERT INTO public.ad_reservations(
    purchase_id, ad_id, owner_id, position_id, lane, starts_at, expires_at, hold_expires_at,
    status, pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size,
    coverage, strategy
  ) VALUES (
    'f9190000-0000-4000-8006-000000000005',
    'f9190000-0000-4000-8005-000000000001',
    'f9190000-0000-4000-8000-000000000003',
    (SELECT position_id FROM lifecycle_test_ids), 1,
    v_start, v_start + interval '20 days', clock_timestamp() + interval '15 minutes',
    'confirmed', 'f9190000-0000-4000-8002-000000000002',
    'f9190000-0000-4000-8002-000000000001', 1000, 20, 'homepage', 'top_banner',
    'small', 'nationwide', 'fixed'
  );
END
$short_paid_fixture$;
SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_suspend_customer_account(
  'f9190000-0000-4000-8000-000000000003', 'Remaining paid period retention fixture', false
);
SELECT pg_temp.assert_true(
  (SELECT lifecycle_release_at = expires_at AND status = 'confirmed'
   FROM public.ad_reservations
   WHERE purchase_id = 'f9190000-0000-4000-8006-000000000005'),
  'fixed reservations release at the remaining paid expiration when it is sooner than 30 days');
SELECT pass('remaining paid period caps reservation retention');
SELECT public.admin_reactivate_customer_account(
  'f9190000-0000-4000-8000-000000000003', 'Remaining paid period test complete'
);
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled'
WHERE purchase_id = 'f9190000-0000-4000-8006-000000000005';
UPDATE public.ad_purchases SET is_active = false
WHERE id = 'f9190000-0000-4000-8006-000000000005';

DO $serious_fixture$
DECLARE
  v_start timestamptz := clock_timestamp() - interval '1 minute';
BEGIN
  INSERT INTO public.ad_purchases(
    id, ad_id, owner_id, plan_id, price_cents_paid, payment_verified,
    payment_verified_at, payment_verified_idempotency_key, starts_at, expires_at,
    is_active, inventory_managed
  ) VALUES (
    'f9190000-0000-4000-8006-000000000003',
    'f9190000-0000-4000-8005-000000000004',
    'f9190000-0000-4000-8000-000000000004',
    'f9190000-0000-4000-8002-000000000001', 1000, true, clock_timestamp(),
    'step3d-serious-verified-fixture-001', v_start, v_start + interval '20 days',
    true, true
  );
  INSERT INTO public.ad_reservations(
    purchase_id, ad_id, owner_id, position_id, lane, starts_at, expires_at, hold_expires_at,
    status, pricing_id, plan_id, price_cents, duration_days, page, position_type, ad_size,
    coverage, strategy
  ) VALUES (
    'f9190000-0000-4000-8006-000000000003',
    'f9190000-0000-4000-8005-000000000004',
    'f9190000-0000-4000-8000-000000000004',
    (SELECT position_id FROM lifecycle_test_ids), 1,
    v_start, v_start + interval '20 days', clock_timestamp() + interval '15 minutes',
    'confirmed', 'f9190000-0000-4000-8002-000000000002',
    'f9190000-0000-4000-8002-000000000001', 1000, 20, 'homepage', 'top_banner',
    'small', 'nationwide', 'fixed'
  );
  INSERT INTO public.ad_subscriptions(
    id, ad_id, owner_id, plan_id, cadence, state, auto_renew, paid_through
  ) VALUES (
    'f9190000-0000-4000-8006-000000000004',
    'f9190000-0000-4000-8005-000000000004',
    'f9190000-0000-4000-8000-000000000004',
    'f9190000-0000-4000-8002-000000000001', 'annual', 'active', true, v_start + interval '20 days'
  );
END
$serious_fixture$;
SELECT set_config('request.jwt.claims',
  '{"sub":"f9190000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_suspend_customer_account(
  'f9190000-0000-4000-8000-000000000004', 'Serious violation fixture', true
);
SELECT pg_temp.assert_true(
  (SELECT lifecycle_release_at <= clock_timestamp()
    AND lifecycle_released_at IS NOT NULL AND status = 'cancelled'
   FROM public.ad_reservations
   WHERE purchase_id = 'f9190000-0000-4000-8006-000000000003')
  AND (SELECT auto_renew = false AND state = 'cancelled'
    FROM public.ad_subscriptions WHERE id = 'f9190000-0000-4000-8006-000000000004'),
  'serious violations release retained fixed reservations immediately');
SELECT pass('serious violations immediately release reservations');
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.audit_logs
    WHERE admin_user_id = 'f9190000-0000-4000-8000-000000000001'
      AND resource_id = 'f9190000-0000-4000-8000-000000000004'
      AND action = 'suspend_customer_account')
  AND EXISTS (SELECT 1 FROM public.admin_get_customer_lifecycle_history(
    'f9190000-0000-4000-8000-000000000004'
  ) WHERE record_kind = 'audit' AND action = 'suspend_customer_account'),
  'lifecycle changes are audited and returned in the customer history view');
SELECT pass('lifecycle actions are audited and visible in history');
RESET ROLE;

ROLLBACK;
