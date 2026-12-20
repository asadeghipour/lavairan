-- Run only against an isolated local database after migration 006 is approved.
-- Synthetic prices and users are test fixtures and are rolled back.
-- Phase 2 test 42's direct pending-purchase insertion is intentionally superseded
-- by reserve_ad_position. Tests 17, 66, 68 and 69 create managed purchases
-- without reservations; the managed workflow below replaces those fixtures.
\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR (inet_server_addr() IS NOT NULL AND inet_server_addr() NOT IN ('127.0.0.1'::inet, '::1'::inet))
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '006') THEN
    RAISE EXCEPTION 'Run only as postgres on the local database with migration 006 applied';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f8000000-0000-4000-8000-%')
    OR EXISTS (SELECT 1 FROM public.ad_purchases WHERE NOT inventory_managed AND expires_at > now())
    OR EXISTS (SELECT 1 FROM public.ad_slots WHERE current_ad_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Test IDs or unreconciled legacy inventory already exist';
  END IF;
END
$guard$;

CREATE FUNCTION pg_temp.assert_true(ok boolean, label text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF;
  RAISE NOTICE 'PASS: %', label;
END
$$;

CREATE FUNCTION pg_temp.expect_error(statement_text text, expected_state text, label text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE actual_state text;
BEGIN
  BEGIN
    EXECUTE statement_text;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS actual_state = RETURNED_SQLSTATE;
    IF actual_state = expected_state THEN
      RAISE NOTICE 'PASS: %', label;
      RETURN;
    END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'FAIL: % (expected SQLSTATE %)', label, expected_state;
END
$$;

DO $$
DECLARE
  v_temp_schema name;
BEGIN
  SELECT nspname INTO STRICT v_temp_schema
  FROM pg_catalog.pg_namespace
  WHERE oid = pg_catalog.pg_my_temp_schema();
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO anon, authenticated, service_role', v_temp_schema);
END
$$;

SELECT pg_temp.assert_true(
  (SELECT count(*) = 42 FROM public.ad_positions)
  AND (SELECT count(*) = 12 FROM public.ad_positions WHERE page = 'homepage')
  AND (SELECT bool_and(n = 10) FROM (
    SELECT count(*) n FROM public.ad_positions WHERE page IN ('directory','category','events') GROUP BY page
  ) q), 'approved physical position counts');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 2 FROM public.ad_positions WHERE page = 'homepage' AND position_type = 'top_banner' AND strategy = 'fixed')
  AND (SELECT count(*) = 2 FROM public.ad_positions WHERE page = 'homepage' AND position_type = 'top_banner' AND strategy = 'rotating')
  AND NOT EXISTS (
    SELECT 1 FROM public.ad_positions WHERE position_type IN ('left_sidebar','right_sidebar') AND strategy <> 'fixed'
  ), 'fixed and rotating layout');
SELECT pg_temp.assert_true(
  NOT EXISTS (
    SELECT page, position_type FROM public.ad_positions
    WHERE position_type IN ('left_sidebar','right_sidebar')
    GROUP BY page, position_type
    HAVING count(*) FILTER (WHERE coverage = 'nationwide') <> 2
      OR count(*) FILTER (WHERE coverage = 'regional') <> 2
  ), 'sidebar geographic allocation');
SELECT pg_temp.assert_true(
  (SELECT hold_seconds = 900 FROM public.ad_checkout_settings WHERE singleton),
  'default checkout hold is fifteen minutes');
SELECT pg_temp.assert_true(
  NOT has_function_privilege('anon', 'public.reserve_ad_position(uuid,uuid,text)', 'EXECUTE')
  AND NOT has_table_privilege('authenticated', 'public.ad_purchases', 'INSERT')
  AND NOT has_table_privilege('authenticated', 'public.ad_purchases', 'UPDATE')
  AND NOT has_function_privilege('authenticated', 'public.verify_ad_purchase(uuid,text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.verify_ad_purchase(uuid,text)', 'EXECUTE')
  AND NOT has_function_privilege('service_role', 'lavairan_private.verify_ad_purchase(uuid,text)', 'EXECUTE'),
  'reservation and verification grants');

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
SELECT ('f8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'authenticated', 'authenticated', 'phase3-ad-' || n || '@example.invalid', now(), now(), now()
FROM generate_series(1, 6) n;
INSERT INTO public.profiles(id, full_name, role, account_status)
SELECT ('f8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'Ad test ' || n, CASE WHEN n = 6 THEN 'administrator'::public.user_role ELSE 'customer'::public.user_role END,
  'active'
FROM generate_series(1, 6) n
ON CONFLICT(id) DO UPDATE SET role = EXCLUDED.role, account_status = EXCLUDED.account_status;

INSERT INTO public.regional_groups(id, name) VALUES
  ('f8000000-0000-4000-8000-000000000301', 'Phase 3 West subset'),
  ('f8000000-0000-4000-8000-000000000302', 'Phase 3 partial West overlap');
INSERT INTO public.regional_group_states(region_id, state_id) VALUES
  ('f8000000-0000-4000-8000-000000000301', 5),
  ('f8000000-0000-4000-8000-000000000301', 37),
  ('f8000000-0000-4000-8000-000000000302', 5),
  ('f8000000-0000-4000-8000-000000000302', 46);

INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, is_purchasable)
SELECT ('f8000000-0000-4000-8000-' || lpad((100+n)::text, 12, '0'))::uuid,
  pt.id, 'Phase 3 ad fixture ' || n, 30, true
FROM public.product_types pt CROSS JOIN generate_series(1, 6) n
WHERE pt.name = 'Advertisement';
INSERT INTO public.pricing(plan_id, price_cents, valid_from)
SELECT id, 100, now() - interval '1 day' FROM public.pricing_plans
WHERE id::text LIKE 'f8000000-0000-4000-8000-%';
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES
('f8000000-0000-4000-8000-000000000101', 30, 'homepage', 'top_banner', 'small', 'nationwide', 'rotating'),
('f8000000-0000-4000-8000-000000000102', 30, 'homepage', 'left_sidebar', 'small', 'regional', 'fixed'),
('f8000000-0000-4000-8000-000000000103', 30, 'homepage', 'left_sidebar', 'small', 'state', 'fixed'),
('f8000000-0000-4000-8000-000000000104', 30, 'category', 'top_banner', 'small', 'nationwide', 'rotating'),
('f8000000-0000-4000-8000-000000000105', 30, 'events', 'top_banner', 'small', 'nationwide', 'rotating'),
('f8000000-0000-4000-8000-000000000106', 30, 'homepage', 'right_sidebar', 'small', 'state', 'fixed');
SELECT pg_temp.expect_error(
  $$INSERT INTO public.pricing(plan_id, price_cents, valid_from)
    VALUES ('f8000000-0000-4000-8000-000000000101', 200, now())$$,
  '23514', 'overlapping advertisement prices rejected');

UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE (page = 'homepage' AND (
  (position_type = 'top_banner' AND position_number = 3)
  OR (position_type = 'left_sidebar' AND position_number = 3)
  OR (position_type = 'right_sidebar' AND position_number = 3)
)) OR (page IN ('category', 'events') AND position_type = 'top_banner' AND position_number = 1);

INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, rotation_strategy,
  rotation_interval_seconds, is_nationwide, region_id, state_id, landing_url)
SELECT ('f8000000-0000-4000-8000-' || lpad((200+n)::text, 12, '0'))::uuid,
  ('f8000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'Rotating ad ' || n, 'homepage', 'small', 'rotating', 10, true, NULL, NULL, 'https://example.invalid/'
FROM generate_series(1, 4) n;
INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, rotation_strategy,
  is_nationwide, region_id, state_id, landing_url)
VALUES
('f8000000-0000-4000-8000-000000000205', 'f8000000-0000-4000-8000-000000000001',
  'West region ad', 'homepage', 'small', 'fixed', false,
  (SELECT id FROM public.regional_groups WHERE name = 'West'), NULL, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000206', 'f8000000-0000-4000-8000-000000000002',
  'California ad', 'homepage', 'small', 'fixed', false, NULL, 5, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000207', 'f8000000-0000-4000-8000-000000000003',
  'Virginia ad', 'homepage', 'small', 'fixed', false, NULL, 46, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000208', 'f8000000-0000-4000-8000-000000000004',
  'Missing website', 'homepage', 'small', 'rotating', true, NULL, NULL, NULL);
INSERT INTO public.advertisements(id, owner_id, title, placement_type, category_id, ad_size,
  rotation_strategy, rotation_interval_seconds, is_nationwide, landing_url)
VALUES
('f8000000-0000-4000-8000-000000000211', 'f8000000-0000-4000-8000-000000000005',
  'Category ad', 'category', (SELECT id FROM public.categories ORDER BY sort_order, id LIMIT 1),
  'small', 'rotating', 10, true, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000212', 'f8000000-0000-4000-8000-000000000005',
  'Events ad', 'events', NULL, 'small', 'rotating', 10, true, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000213', 'f8000000-0000-4000-8000-000000000005',
  'Second category ad', 'category', (SELECT id FROM public.categories ORDER BY sort_order, id OFFSET 1 LIMIT 1),
  'small', 'rotating', 10, true, 'https://example.invalid/');
INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, rotation_strategy,
  is_nationwide, state_id, landing_url)
VALUES
('f8000000-0000-4000-8000-000000000214', 'f8000000-0000-4000-8000-000000000004',
  'Expired hold', 'homepage', 'small', 'fixed', false, 5, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000215', 'f8000000-0000-4000-8000-000000000005',
  'Replacement hold', 'homepage', 'small', 'fixed', false, 5, 'https://example.invalid/'),
('f8000000-0000-4000-8000-000000000216', 'f8000000-0000-4000-8000-000000000005',
  'Uncontested expired hold', 'homepage', 'small', 'fixed', false, 46, 'https://example.invalid/');

CREATE TEMP TABLE phase3_ad_test_ids(label text PRIMARY KEY, id uuid NOT NULL);
GRANT SELECT, INSERT ON phase3_ad_test_ids TO authenticated;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000001"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$INSERT INTO public.ad_purchases(ad_id, owner_id, plan_id, price_cents_paid, starts_at, expires_at)
    VALUES ('f8000000-0000-4000-8000-000000000201', 'f8000000-0000-4000-8000-000000000001',
      'f8000000-0000-4000-8000-000000000101', 100, now(), now() + interval '30 days')$$,
  '42501', 'direct pending purchase creation rejected');
SELECT pg_temp.expect_error(
  $$INSERT INTO public.ad_purchases(ad_id, owner_id, plan_id, price_cents_paid, starts_at, expires_at, payment_intent_id)
    VALUES ('f8000000-0000-4000-8000-000000000201', 'f8000000-0000-4000-8000-000000000001',
      'f8000000-0000-4000-8000-000000000101', 100, now(), now() + interval '30 days', 'spoofed-processor-id')$$,
  '42501', 'customer cannot insert a processor identifier');
SELECT pg_temp.expect_error(
  $$INSERT INTO public.ad_purchases(ad_id, owner_id, plan_id, price_cents_paid, starts_at, expires_at, inventory_managed)
    VALUES ('f8000000-0000-4000-8000-000000000201', 'f8000000-0000-4000-8000-000000000001',
      'f8000000-0000-4000-8000-000000000101', 100, now(), now() + interval '30 days', false)$$,
  '42501', 'customer cannot create an unmanaged legacy purchase');
INSERT INTO phase3_ad_test_ids VALUES ('rotation1', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000201', 'f8000000-0000-4000-8000-000000000101', 'top_banner'));
SELECT pg_temp.assert_true(EXISTS (
  SELECT 1 FROM public.ad_purchases p JOIN public.ad_reservations r ON r.purchase_id = p.id
  WHERE r.id = (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation1')
    AND NOT p.payment_verified AND NOT p.is_active AND p.payment_intent_id IS NULL
), 'reservation creates a pending purchase');
SELECT pg_temp.expect_error(
  $$UPDATE public.ad_purchases SET payment_intent_id = 'spoofed-processor-id'
    WHERE ad_id = 'f8000000-0000-4000-8000-000000000201'$$,
  '42501', 'customer cannot update a processor identifier');
INSERT INTO phase3_ad_test_ids VALUES ('west', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000205', 'f8000000-0000-4000-8000-000000000102', 'left_sidebar'));
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f8000000-0000-4000-8000-000000000201','f8000000-0000-4000-8000-000000000101','top_banner')$$,
  '23505', 'duplicate reservation rejected');
SELECT pg_temp.expect_error(
  $$UPDATE public.advertisements SET is_nationwide = false, state_id = 5 WHERE id = 'f8000000-0000-4000-8000-000000000201'$$,
  '42501', 'reserved geographic dimensions cannot change');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000002"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000002', true);
SET LOCAL ROLE authenticated;
INSERT INTO phase3_ad_test_ids VALUES ('rotation2', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000202', 'f8000000-0000-4000-8000-000000000101', 'top_banner'));
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f8000000-0000-4000-8000-000000000206','f8000000-0000-4000-8000-000000000103','left_sidebar')$$,
  'P0003', 'state overlapping a reserved region is rejected');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000003"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000003', true);
SET LOCAL ROLE authenticated;
INSERT INTO phase3_ad_test_ids VALUES ('rotation3', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000203', 'f8000000-0000-4000-8000-000000000101', 'top_banner'));
INSERT INTO phase3_ad_test_ids VALUES ('virginia', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000207', 'f8000000-0000-4000-8000-000000000103', 'left_sidebar'));
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000004"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000004', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f8000000-0000-4000-8000-000000000204','f8000000-0000-4000-8000-000000000101','top_banner')$$,
  'P0003', 'fourth rotating advertiser rejected');
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f8000000-0000-4000-8000-000000000208','f8000000-0000-4000-8000-000000000101','top_banner')$$,
  '23514', 'direct website URL required');
UPDATE public.advertisements SET rotation_interval_seconds = 11
WHERE id = 'f8000000-0000-4000-8000-000000000204';
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f8000000-0000-4000-8000-000000000204','f8000000-0000-4000-8000-000000000101','top_banner')$$,
  '23514', 'rotation interval must be ten seconds');
RESET ROLE;

SELECT pg_temp.assert_true(
  (SELECT count(DISTINCT lane) = 3 FROM public.ad_reservations
    WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label LIKE 'rotation%')),
  'three rotating reservations occupy distinct lanes');
SELECT pg_temp.assert_true(
  (SELECT count(DISTINCT position_id) = 1 FROM public.ad_reservations
    WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('west','virginia'))),
  'non-overlapping regions share one physical position');
SELECT pg_temp.expect_error(
  $$UPDATE public.pricing SET price_cents = 200
    WHERE plan_id = 'f8000000-0000-4000-8000-000000000101'$$,
  '23514', 'referenced price version is immutable');

UPDATE public.ad_purchases SET payment_intent_id = 'phase3-test-processor-id'
WHERE id = (SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation1'));
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation1') \gset phase3_
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_purchase_id'::uuid, 'phase3-test-payment-key')->>'success')::boolean,
  'trusted verified payment confirms reservation');
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_purchase_id'::uuid, 'phase3-test-payment-key')->>'idempotent')::boolean,
  'payment verification is idempotent');
SELECT pg_temp.expect_error(
  format('SELECT public.verify_ad_purchase(%L::uuid, %L)', :'phase3_purchase_id', 'different-key'),
  'P0003', 'verified purchase cannot be reverified with another key');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000001"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id = 'f8000000-0000-4000-8000-000000000201';
SELECT pg_temp.expect_error(
  $$UPDATE public.advertisements SET ad_size = 'large' WHERE id = 'f8000000-0000-4000-8000-000000000201'$$,
  '42501', 'purchased size cannot change');
RESET ROLE;
SET LOCAL ROLE anon;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 FROM public.get_visible_ad_positions('homepage', NULL, 5::smallint)),
  'one eligible ad is returned and vacant positions are hidden');
RESET ROLE;

UPDATE public.ad_purchases SET payment_intent_id = 'phase3-' || id::text
WHERE id IN (SELECT purchase_id FROM public.ad_reservations
  WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('west', 'virginia')));
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'west') \gset phase3_west_
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'virginia') \gset phase3_virginia_
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_west_purchase_id'::uuid, 'phase3-west-key')->>'success')::boolean
  AND (public.verify_ad_purchase(:'phase3_virginia_purchase_id'::uuid, 'phase3-virginia-key')->>'success')::boolean,
  'trusted payments confirm geographically separate reservations');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000001"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000001', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id = 'f8000000-0000-4000-8000-000000000205';
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000003"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000003', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id = 'f8000000-0000-4000-8000-000000000207';
RESET ROLE;
SET LOCAL ROLE anon;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 2 AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000201')
    AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000205')
   FROM public.get_visible_ad_positions('homepage', NULL, 5::smallint))
  AND (SELECT count(*) = 2 AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000201')
    AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000207')
   FROM public.get_visible_ad_positions('homepage', NULL, 46::smallint))
  AND (SELECT count(*) = 1 FROM public.get_visible_ad_positions('homepage', NULL, NULL)),
  'geographic changes retain nationwide ads and select applicable local ads');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 2 AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000201')
    AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000205')
   FROM public.get_visible_ad_positions('homepage', NULL, NULL,
     (SELECT id FROM public.regional_groups WHERE name = 'West')))
  AND (SELECT count(*) = 1 AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000201')
   FROM public.get_visible_ad_positions('homepage', NULL, NULL,
     (SELECT id FROM public.regional_groups WHERE name = 'Mid-Atlantic')))
  AND (SELECT count(*) = 2 AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000205')
   FROM public.get_visible_ad_positions('homepage', NULL, NULL, 'f8000000-0000-4000-8000-000000000301'))
  AND (SELECT count(*) = 1 AND bool_or(ad_id = 'f8000000-0000-4000-8000-000000000201')
   FROM public.get_visible_ad_positions('homepage', NULL, NULL, 'f8000000-0000-4000-8000-000000000302')),
  'region view keeps nationwide and full-region ads but excludes state-only ads');
SELECT pg_temp.expect_error(
  $$SELECT * FROM public.get_visible_ad_positions('homepage', NULL, 5::smallint,
    (SELECT id FROM public.regional_groups WHERE name = 'West'))$$,
  '22023', 'state and region cannot both be selected');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000002"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000002', true);
SET LOCAL ROLE authenticated;
SELECT public.cancel_ad_reservation((SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation2'));
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000004"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000004', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET rotation_interval_seconds = 10
WHERE id = 'f8000000-0000-4000-8000-000000000204';
INSERT INTO phase3_ad_test_ids VALUES ('rotation4', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000204', 'f8000000-0000-4000-8000-000000000101', 'top_banner'));
RESET ROLE;
UPDATE public.ad_purchases SET payment_intent_id = 'phase3-cancelled-payment'
WHERE id = (SELECT purchase_id FROM public.ad_reservations
  WHERE id = (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation2'));
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation2') \gset phase3_cancelled_
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_cancelled_purchase_id'::uuid, 'phase3-cancelled-key')->>'status') = 'reconciliation_required',
  'late payment for a cancelled hold requires reconciliation');
RESET ROLE;

UPDATE public.ad_purchases SET payment_intent_id = 'phase3-' || id::text
WHERE id IN (SELECT purchase_id FROM public.ad_reservations
  WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('rotation3', 'rotation4')));
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation3') \gset phase3_r3_
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'rotation4') \gset phase3_r4_
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_r3_purchase_id'::uuid, 'phase3-r3-key')->>'success')::boolean
  AND (public.verify_ad_purchase(:'phase3_r4_purchase_id'::uuid, 'phase3-r4-key')->>'success')::boolean,
  'three rotating reservations are paid');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000003"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000003', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id = 'f8000000-0000-4000-8000-000000000203';
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000004"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000004', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id = 'f8000000-0000-4000-8000-000000000204';
RESET ROLE;
CREATE TEMP TABLE phase3_rotation_observations(ad_id uuid NOT NULL);
SELECT pg_sleep((10 - mod(extract(epoch FROM clock_timestamp()), 10) + 0.25)::double precision);
INSERT INTO phase3_rotation_observations
  SELECT ad_id FROM public.get_visible_ad_positions('homepage', NULL, NULL) WHERE position_type = 'top_banner';
SELECT pg_sleep((10 - mod(extract(epoch FROM clock_timestamp()), 10) + 0.25)::double precision);
INSERT INTO phase3_rotation_observations
  SELECT ad_id FROM public.get_visible_ad_positions('homepage', NULL, NULL) WHERE position_type = 'top_banner';
SELECT pg_sleep((10 - mod(extract(epoch FROM clock_timestamp()), 10) + 0.25)::double precision);
INSERT INTO phase3_rotation_observations
  SELECT ad_id FROM public.get_visible_ad_positions('homepage', NULL, NULL) WHERE position_type = 'top_banner';
SELECT pg_temp.assert_true(
  (SELECT count(*) = 3 FROM public.ad_reservations r
    JOIN public.ad_purchases p ON p.id = r.purchase_id
    JOIN public.advertisements a ON a.id = r.ad_id
    WHERE r.id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('rotation1', 'rotation3', 'rotation4'))
      AND r.status = 'confirmed' AND p.payment_verified AND a.content_status = 'published')
  AND (SELECT count(*) = 3 AND count(DISTINCT ad_id) = 3
    AND bool_and(ad_id IN ('f8000000-0000-4000-8000-000000000201',
      'f8000000-0000-4000-8000-000000000203', 'f8000000-0000-4000-8000-000000000204'))
    FROM phase3_rotation_observations),
  'three paid published ads rotate one per ten-second interval');

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000005"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000005', true);
SET LOCAL ROLE authenticated;
INSERT INTO phase3_ad_test_ids VALUES ('category', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000211', 'f8000000-0000-4000-8000-000000000104', 'top_banner'));
INSERT INTO phase3_ad_test_ids VALUES ('events', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000212', 'f8000000-0000-4000-8000-000000000105', 'top_banner'));
INSERT INTO phase3_ad_test_ids VALUES ('category2', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000213', 'f8000000-0000-4000-8000-000000000104', 'top_banner'));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT page = 'category' AND category_id IS NOT NULL FROM public.ad_reservations
    WHERE id = (SELECT id FROM phase3_ad_test_ids WHERE label = 'category'))
  AND (SELECT page = 'events' AND category_id IS NULL FROM public.ad_reservations
    WHERE id = (SELECT id FROM phase3_ad_test_ids WHERE label = 'events'))
  AND (SELECT count(DISTINCT category_id) = 2 AND count(DISTINCT position_id) = 1
      AND count(DISTINCT lane) = 1 FROM public.ad_reservations
    WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('category', 'category2'))),
  'category and events placements remain separate');

UPDATE public.ad_purchases SET payment_intent_id = 'phase3-' || id::text
WHERE id IN (SELECT purchase_id FROM public.ad_reservations
  WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('category', 'category2')));
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'category') \gset phase3_cat1_
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'category2') \gset phase3_cat2_
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_cat1_purchase_id'::uuid, 'phase3-cat1-key')->>'success')::boolean
  AND (public.verify_ad_purchase(:'phase3_cat2_purchase_id'::uuid, 'phase3-cat2-key')->>'success')::boolean,
  'category reservations are paid independently');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000005"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000005', true);
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id IN ('f8000000-0000-4000-8000-000000000211', 'f8000000-0000-4000-8000-000000000213');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 AND bool_and(ad_id = 'f8000000-0000-4000-8000-000000000211')
    FROM public.get_visible_ad_positions('category',
      (SELECT category_id FROM public.advertisements WHERE id = 'f8000000-0000-4000-8000-000000000211'), NULL))
  AND (SELECT count(*) = 1 AND bool_and(ad_id = 'f8000000-0000-4000-8000-000000000213')
    FROM public.get_visible_ad_positions('category',
      (SELECT category_id FROM public.advertisements WHERE id = 'f8000000-0000-4000-8000-000000000213'), NULL)),
  'category delivery does not expose another category ad');

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000004"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000004', true);
SET LOCAL ROLE authenticated;
INSERT INTO phase3_ad_test_ids VALUES ('expired', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000214', 'f8000000-0000-4000-8000-000000000106', 'right_sidebar'));
RESET ROLE;
UPDATE public.ad_reservations SET hold_expires_at = clock_timestamp() - interval '1 second'
WHERE id = (SELECT id FROM phase3_ad_test_ids WHERE label = 'expired');
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000005"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000005', true);
SET LOCAL ROLE authenticated;
INSERT INTO phase3_ad_test_ids VALUES ('replacement', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000215', 'f8000000-0000-4000-8000-000000000106', 'right_sidebar'));
INSERT INTO phase3_ad_test_ids VALUES ('uncontested', public.reserve_ad_position(
  'f8000000-0000-4000-8000-000000000216', 'f8000000-0000-4000-8000-000000000106', 'right_sidebar'));
RESET ROLE;
UPDATE public.ad_reservations SET hold_expires_at = clock_timestamp() - interval '1 second'
WHERE id = (SELECT id FROM phase3_ad_test_ids WHERE label = 'uncontested');
UPDATE public.ad_purchases SET payment_intent_id = 'phase3-' || id::text
WHERE id IN (SELECT purchase_id FROM public.ad_reservations
  WHERE id IN (SELECT id FROM phase3_ad_test_ids WHERE label IN ('expired', 'replacement', 'uncontested')));
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'expired') \gset phase3_expired_
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'replacement') \gset phase3_replacement_
SELECT purchase_id FROM public.ad_reservations WHERE id =
  (SELECT id FROM phase3_ad_test_ids WHERE label = 'uncontested') \gset phase3_uncontested_
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase(:'phase3_expired_purchase_id'::uuid, 'phase3-expired-key')->>'status') = 'reconciliation_required'
  AND (public.verify_ad_purchase(:'phase3_replacement_purchase_id'::uuid, 'phase3-replacement-key')->>'success')::boolean
  AND (public.verify_ad_purchase(:'phase3_uncontested_purchase_id'::uuid, 'phase3-uncontested-key')->>'success')::boolean,
  'late contested payment reconciles; uncontested late payment confirms');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f8000000-0000-4000-8000-000000000006"}', true);
SELECT set_config('request.jwt.claim.sub', 'f8000000-0000-4000-8000-000000000006', true);
SET LOCAL ROLE authenticated;
WITH changed AS (UPDATE public.ad_positions SET enabled = true
  WHERE page = 'events' AND position_type = 'top_banner' AND position_number = 1 RETURNING 1)
SELECT pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM changed),
  'administrator without aal2 cannot manage positions');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal2","sub":"f8000000-0000-4000-8000-000000000006"}', true);
SET LOCAL ROLE authenticated;
WITH changed AS (UPDATE public.ad_positions SET enabled = true
  WHERE page = 'events' AND position_type = 'top_banner' AND position_number = 1 RETURNING 1)
SELECT pg_temp.assert_true(EXISTS (SELECT 1 FROM changed),
  'administrator with aal2 can manage positions');
RESET ROLE;

INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, is_nationwide)
VALUES ('f8000000-0000-4000-8000-000000000209', 'f8000000-0000-4000-8000-000000000005',
  'Legacy purchase fixture', 'homepage', 'small', true);
INSERT INTO public.ad_purchases(id, ad_id, owner_id, plan_id, price_cents_paid, starts_at, expires_at, inventory_managed)
VALUES ('f8000000-0000-4000-8000-000000000210', 'f8000000-0000-4000-8000-000000000209',
  'f8000000-0000-4000-8000-000000000005', 'f8000000-0000-4000-8000-000000000101',
  100, now(), now() + interval '30 days', false);
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase('f8000000-0000-4000-8000-000000000210', 'phase3-legacy-key')->>'success')::boolean,
  'legacy purchase retains its verification path');
RESET ROLE;

-- The rollback-only transaction above cannot exercise concurrent sessions.
-- After approval, use committed isolated fixtures and READ COMMITTED sessions:
-- 1. Race two holds for the last lane. The loser must block and then fail after
--    the winner commits; if the winner rolls back, the other hold must succeed.
-- 2. Expire a hold, then race its late payment against a replacement hold.
--    Whichever locks the position first may succeed; both must never confirm.
--    When replacement wins, the late payment must require reconciliation.
-- 3. Race cancellation against verification and confirm the locked position
--    prevents a confirmed purchase from sharing capacity with a replacement.
-- Repeat the final-lane race for overlapping state/region scopes and non-overlapping
-- scopes, and verify REPEATABLE READ requests fail with SQLSTATE 25001.
ROLLBACK;
