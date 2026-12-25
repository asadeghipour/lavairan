\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR current_setting('lavairan.disposable_017', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '017')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f9170000-0000-4000-8000-%')
    OR EXISTS (SELECT 1 FROM public.ad_reservations WHERE status = 'confirmed' AND expires_at > now()) THEN
    RAISE EXCEPTION 'Run only against the isolated disposable database with migration 017 applied';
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
CREATE FUNCTION pg_temp.expect_error(p_sql text, p_state text, p_label text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
    IF v_state = p_state THEN
      RAISE NOTICE 'PASS: %', p_label;
      RETURN;
    END IF;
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

SELECT pg_temp.assert_true(
  NOT EXISTS (SELECT 1 FROM public.ad_size_requirements)
  AND NOT EXISTS (SELECT 1 FROM public.ad_positions WHERE enabled OR ad_size IS NOT NULL)
  AND NOT EXISTS (SELECT 1 FROM public.ad_pricing_dimensions),
  'migration adds no image values, prices, or enabled positions');
SELECT pg_temp.assert_true(
  NOT has_table_privilege('authenticated', 'public.ad_positions', 'UPDATE')
  AND NOT has_column_privilege('authenticated', 'public.ad_positions', 'ad_size', 'UPDATE')
  AND NOT has_table_privilege('authenticated', 'public.ad_pricing_dimensions', 'INSERT,UPDATE,DELETE')
  AND NOT has_table_privilege('authenticated', 'public.pricing', 'INSERT,UPDATE,DELETE')
  AND NOT has_table_privilege('authenticated', 'public.ad_annual_discount', 'INSERT,UPDATE,DELETE')
  AND has_function_privilege('authenticated',
    'public.admin_set_advertising_monthly_price(text,text,public.ad_size,text,public.ad_rotation_strategy,integer,text)',
    'EXECUTE'),
  'configuration writes are routed through audited administrator functions');

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES
  ('f9170000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
    'admin-step3b@example.invalid', now(), now(), now()),
  ('f9170000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
    'customer-step3b@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES
  ('f9170000-0000-4000-8000-000000000001', 'Synthetic advertising administrator', 'administrator', 'active'),
  ('f9170000-0000-4000-8000-000000000002', 'Synthetic advertising customer', 'customer', 'active');
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f9170000-0000-4000-8001-000000000001',
  'f9170000-0000-4000-8000-000000000001', 'totp', 'verified', now(), now());

CREATE TEMP TABLE step3b_fixture(position_id bigint NOT NULL, plan_id uuid);
GRANT SELECT, INSERT, UPDATE ON step3b_fixture TO authenticated;
INSERT INTO step3b_fixture(position_id)
SELECT id FROM public.ad_positions
WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 1;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9170000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_set_ad_size_requirement('small', 300, 250, 'test')$$,
  'P0001', 'administrator configuration rejects an AAL1 session');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9170000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_set_ad_size_requirement('small', 300, 250, 'test')$$,
  'P0001', 'administrator configuration rejects a customer account');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9170000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_set_ad_size_requirement('small', 5000, 250, 'test dimensions')$$,
  '22023', 'unsupported image pixel dimensions are rejected');
SELECT public.admin_set_ad_size_requirement('small', 300, 250, 'Synthetic isolated test dimensions');
SELECT public.admin_configure_ad_position(
  (SELECT position_id FROM step3b_fixture), false, 'small', 'Assign test size without enabling');
SELECT pg_temp.expect_error(
  $$SELECT public.admin_configure_ad_position(
    (SELECT position_id FROM step3b_fixture), true, 'small', 'Enable without price')$$,
  'P0003', 'a position cannot be enabled before a current price exists');
UPDATE step3b_fixture SET plan_id = public.admin_set_advertising_monthly_price(
  'homepage', 'top_banner', 'small', 'nationwide', 'fixed', 5000,
  'Synthetic isolated test monthly price');
SELECT public.admin_set_advertising_monthly_price(
  'homepage', 'top_banner', 'small', 'nationwide', 'fixed', 7000,
  'Synthetic isolated test price version');
SELECT public.admin_configure_ad_position(
  (SELECT position_id FROM step3b_fixture), true, 'small', 'Enable configured test position');
SELECT public.admin_set_advertising_annual_discount(1500, 'Synthetic isolated test annual discount');
SELECT pg_temp.expect_error(
  $$UPDATE public.ad_positions SET enabled = false WHERE id = (SELECT position_id FROM step3b_fixture)$$,
  '42501', 'administrator cannot bypass the audited position configuration function');
SELECT pg_temp.expect_error(
  $$INSERT INTO public.pricing(plan_id, price_cents) SELECT plan_id, 1 FROM step3b_fixture$$,
  '42501', 'administrator cannot bypass the audited pricing function');
RESET ROLE;

SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 FROM public.ad_size_requirements
    WHERE ad_size = 'small' AND width_px = 300 AND height_px = 250
      AND updated_by = 'f9170000-0000-4000-8000-000000000001')
  AND (SELECT enabled AND ad_size = 'small' FROM public.ad_positions
    WHERE id = (SELECT position_id FROM step3b_fixture))
  AND (SELECT count(*) = 1 FROM public.ad_annual_discount WHERE discount_basis_points = 1500),
  'MFA administrator can configure image requirements, inventory, and annual discount');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 2 FROM public.pricing p
    JOIN public.ad_pricing_dimensions d ON d.plan_id = p.plan_id
    WHERE d.page = 'homepage' AND d.position_type = 'top_banner'
      AND d.ad_size = 'small' AND d.coverage = 'nationwide' AND d.strategy = 'fixed'
      AND d.duration_days IS NULL)
  AND (SELECT count(*) = 1 FROM public.pricing p
    JOIN public.ad_pricing_dimensions d ON d.plan_id = p.plan_id
    WHERE d.page = 'homepage' AND d.position_type = 'top_banner'
      AND d.ad_size = 'small' AND d.coverage = 'nationwide' AND d.strategy = 'fixed'
      AND d.duration_days IS NULL AND p.price_cents = 5000 AND p.valid_until IS NOT NULL)
  AND (SELECT count(*) = 1 FROM public.pricing p
    JOIN public.ad_pricing_dimensions d ON d.plan_id = p.plan_id
    WHERE d.page = 'homepage' AND d.position_type = 'top_banner'
      AND d.ad_size = 'small' AND d.coverage = 'nationwide' AND d.strategy = 'fixed'
      AND d.duration_days IS NULL AND p.price_cents = 7000 AND p.valid_until IS NULL),
  'monthly price changes append a current version and preserve the historical amount');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 6 FROM public.audit_logs
    WHERE admin_user_id = 'f9170000-0000-4000-8000-000000000001'
      AND action IN ('configure_ad_image_dimensions', 'configure_ad_position',
        'configure_advertising_monthly_price', 'configure_advertising_annual_discount')),
  'configuration changes are written to the administrator audit log');

DO $reservation$
DECLARE
  v_ad uuid := 'f9170000-0000-4000-8000-000000000101';
  v_purchase uuid := 'f9170000-0000-4000-8000-000000000102';
  v_plan uuid;
  v_price uuid;
  v_position bigint;
  v_starts timestamptz;
  v_expires timestamptz;
BEGIN
  SELECT position_id, plan_id INTO v_position, v_plan FROM step3b_fixture;
  SELECT id INTO STRICT v_price FROM public.pricing
  WHERE plan_id = v_plan AND valid_until IS NULL;
  v_starts := pg_catalog.date_trunc(
    'month', clock_timestamp() AT TIME ZONE 'America/New_York'
  ) AT TIME ZONE 'America/New_York';
  v_expires := (
    pg_catalog.date_trunc('month', v_starts AT TIME ZONE 'America/New_York') + interval '1 month'
  ) AT TIME ZONE 'America/New_York';
  INSERT INTO public.advertisements(
    id, owner_id, title, landing_url, placement_type, ad_size, rotation_strategy,
    is_nationwide, content_status
  ) VALUES (
    v_ad, 'f9170000-0000-4000-8000-000000000002', 'Synthetic paid advertisement',
    'https://example.invalid', 'homepage', 'small', 'fixed', true, 'published'
  );
  INSERT INTO public.ad_purchases(
    id, ad_id, owner_id, plan_id, price_cents_paid, payment_verified,
    payment_verified_at, payment_verified_idempotency_key, starts_at, expires_at,
    is_active, inventory_managed
  ) VALUES (
    v_purchase, v_ad, 'f9170000-0000-4000-8000-000000000002', v_plan, 7000, true,
    clock_timestamp(), 'step3b-test-payment', v_starts, v_expires, true, true
  );
  INSERT INTO public.ad_reservations(
    purchase_id, ad_id, owner_id, position_id, lane, starts_at, expires_at,
    hold_expires_at, status, pricing_id, plan_id, price_cents, duration_days,
    page, position_type, ad_size, coverage, strategy, period_kind
  ) VALUES (
    v_purchase, v_ad, 'f9170000-0000-4000-8000-000000000002', v_position, 1,
    v_starts, v_expires, clock_timestamp(), 'confirmed', v_price, v_plan, 7000,
    NULL, 'homepage', 'top_banner', 'small', 'nationwide', 'fixed', 'monthly'
  );
END
$reservation$;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9170000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_configure_ad_position(
    (SELECT position_id FROM step3b_fixture), false, 'small', 'Preserve active paid reservation')$$,
  '23514', 'a paid active reservation prevents disabling its position');
SELECT pg_temp.expect_error(
  $$SELECT public.admin_set_ad_size_requirement('small', 320, 250, 'Preserve active paid reservation')$$,
  '23514', 'image dimensions cannot change while the size has an active paid reservation');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT enabled AND ad_size = 'small' FROM public.ad_positions
    WHERE id = (SELECT position_id FROM step3b_fixture))
  AND (SELECT status = 'confirmed' AND price_cents = 7000 FROM public.ad_reservations
    WHERE purchase_id = 'f9170000-0000-4000-8000-000000000102'),
  'blocked inventory changes leave the existing paid reservation and agreed price intact');

ROLLBACK;
