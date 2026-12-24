-- Run only against the network-isolated disposable Step 3 database.
\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR inet_server_addr() IS NOT NULL
    OR current_setting('lavairan.disposable_step3', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '008')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f9000000-0000-4000-8000-%')
    OR EXISTS (SELECT 1 FROM public.ad_purchases WHERE NOT inventory_managed AND expires_at > now())
    OR EXISTS (SELECT 1 FROM public.ad_slots WHERE current_ad_id IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.ad_reservations WHERE status = 'confirmed' AND expires_at > now()) THEN
    RAISE EXCEPTION 'Run only in the explicitly marked isolated disposable database';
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
    IF actual_state = expected_state THEN RAISE NOTICE 'PASS: %', label; RETURN; END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'FAIL: % (expected %)', label, expected_state;
END
$$;
DO $$
DECLARE temp_schema name;
BEGIN
  SELECT nspname INTO STRICT temp_schema FROM pg_catalog.pg_namespace WHERE oid = pg_catalog.pg_my_temp_schema();
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO authenticated, service_role', temp_schema);
END
$$;

SELECT pg_temp.assert_true(
  (SELECT count(*) = 14 FROM public.ad_positions WHERE page = 'homepage')
  AND (SELECT count(*) = 10 FROM public.ad_positions WHERE page = 'directory')
  AND (SELECT count(*) = 10 FROM public.ad_positions WHERE page = 'category')
  AND (SELECT count(*) = 10 FROM public.ad_positions WHERE page = 'events')
  AND EXISTS (SELECT 1 FROM public.ad_positions WHERE page = 'homepage' AND position_type = 'left_sidebar'
    AND position_number = 5 AND coverage = 'flexible' AND strategy = 'fixed' AND NOT enabled)
  AND EXISTS (SELECT 1 FROM public.ad_positions WHERE page = 'homepage' AND position_type = 'right_sidebar'
    AND position_number = 5 AND coverage = 'regional' AND strategy = 'fixed' AND NOT enabled),
  'only the two new homepage positions are added and start disabled');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 7 FROM public.ad_positions WHERE page = 'homepage' AND coverage = 'flexible')
  AND (SELECT count(*) = 7 FROM public.ad_positions WHERE page = 'homepage' AND coverage = 'regional'),
  'homepage contains seven flexible and seven regional-only positions');
SELECT pg_temp.expect_error(
  $$UPDATE public.ad_positions SET coverage = 'regional'
    WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 1$$,
  '23514', 'homepage coverage assignment cannot be changed');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 16 FROM public.categories)
  AND EXISTS (SELECT 1 FROM public.categories WHERE slug = 'medical-billing-services' AND name = 'Medical Billing & RCM'),
  'category rename preserves the existing slug and count');
SELECT pg_temp.assert_true(
  NOT has_table_privilege('anon', 'public.event_video_preparations', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.event_video_preparations', 'INSERT')
  AND NOT has_function_privilege('authenticated', 'public.verify_ad_purchase(uuid,text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.verify_ad_purchase(uuid,text)', 'EXECUTE'),
  'video metadata and payment verification remain restricted');

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
SELECT ('f9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'authenticated', 'authenticated', 'step3-' || n || '@example.invalid', now(), now(), now()
FROM generate_series(1, 5) n;
INSERT INTO public.profiles(id, full_name, role, account_status)
SELECT ('f9000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'Step 3 fixture', 'customer', 'active'
FROM generate_series(1, 5) n
ON CONFLICT(id) DO UPDATE SET role = EXCLUDED.role, account_status = EXCLUDED.account_status;

INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, is_purchasable)
SELECT ('f9000000-0000-4000-8000-' || lpad((100+n)::text, 12, '0'))::uuid,
  pt.id, 'Step 3 fixed fixture ' || n, 30, true
FROM public.product_types pt CROSS JOIN generate_series(1, 4) n WHERE pt.name = 'Advertisement';
INSERT INTO public.pricing(plan_id, price_cents, valid_from)
SELECT id, 100, now() - interval '1 day' FROM public.pricing_plans
WHERE id::text LIKE 'f9000000-0000-4000-8000-%';
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES
('f9000000-0000-4000-8000-000000000101', 30, 'homepage', 'left_sidebar', 'small', 'nationwide', 'fixed'),
('f9000000-0000-4000-8000-000000000102', 30, 'homepage', 'left_sidebar', 'small', 'state', 'fixed'),
('f9000000-0000-4000-8000-000000000103', 30, 'homepage', 'right_sidebar', 'small', 'state', 'fixed'),
('f9000000-0000-4000-8000-000000000104', 30, 'homepage', 'right_sidebar', 'small', 'nationwide', 'fixed');
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT ('f9000000-0000-4000-8000-' || lpad((110+n)::text, 12, '0'))::uuid,
  pt.id, 'Step 3 calendar fixture ' || n, NULL, 'calendar_month', true
FROM public.product_types pt CROSS JOIN generate_series(1, 2) n WHERE pt.name = 'Advertisement';
INSERT INTO public.pricing(plan_id, price_cents, valid_from)
SELECT id, 1000, now() - interval '1 day' FROM public.pricing_plans
WHERE id IN ('f9000000-0000-4000-8000-000000000111', 'f9000000-0000-4000-8000-000000000112');
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES
('f9000000-0000-4000-8000-000000000111', NULL, 'homepage', 'left_sidebar', 'small', 'state', 'fixed'),
('f9000000-0000-4000-8000-000000000112', NULL, 'homepage', 'left_sidebar', 'small', 'nationwide', 'fixed');

UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE page = 'homepage' AND position_type IN ('left_sidebar', 'right_sidebar') AND position_number = 5;
INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, rotation_strategy,
  is_nationwide, state_id, landing_url)
VALUES
('f9000000-0000-4000-8000-000000000201', 'f9000000-0000-4000-8000-000000000001', 'State A', 'homepage', 'small', 'fixed', false, 5, 'https://example.invalid/a'),
('f9000000-0000-4000-8000-000000000202', 'f9000000-0000-4000-8000-000000000002', 'Nationwide', 'homepage', 'small', 'fixed', true, NULL, 'https://example.invalid/b'),
('f9000000-0000-4000-8000-000000000203', 'f9000000-0000-4000-8000-000000000003', 'State B', 'homepage', 'small', 'fixed', false, 46, 'https://example.invalid/c'),
('f9000000-0000-4000-8000-000000000204', 'f9000000-0000-4000-8000-000000000004', 'Right state', 'homepage', 'small', 'fixed', false, 5, 'https://example.invalid/d'),
('f9000000-0000-4000-8000-000000000205', 'f9000000-0000-4000-8000-000000000005', 'State A conflict', 'homepage', 'small', 'fixed', false, 5, 'https://example.invalid/e'),
('f9000000-0000-4000-8000-000000000206', 'f9000000-0000-4000-8000-000000000002', 'Right nationwide', 'homepage', 'small', 'fixed', true, NULL, 'https://example.invalid/f'),
('f9000000-0000-4000-8000-000000000207', 'f9000000-0000-4000-8000-000000000001', 'Calendar state', 'homepage', 'small', 'fixed', false, 5, 'https://example.invalid/g'),
('f9000000-0000-4000-8000-000000000208', 'f9000000-0000-4000-8000-000000000002', 'Calendar nationwide', 'homepage', 'small', 'fixed', true, NULL, 'https://example.invalid/h');
CREATE TEMP TABLE step3_ids(label text PRIMARY KEY, id uuid NOT NULL);
GRANT SELECT, INSERT ON step3_ids TO authenticated, service_role;

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000001"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step3_ids VALUES ('state-a', public.reserve_ad_position(
  'f9000000-0000-4000-8000-000000000201', 'f9000000-0000-4000-8000-000000000102', 'left_sidebar'));
INSERT INTO public.events(id, owner_id, title, start_date, is_nationwide, content_status, ticket_url, sold_out)
VALUES ('f9000000-0000-4000-8000-000000000301', 'f9000000-0000-4000-8000-000000000001',
  'Event fixture', current_date + 1, true, 'published', 'https://example.invalid/tickets', true);
SELECT pg_temp.expect_error(
  $$INSERT INTO public.event_video_preparations(event_id, object_key)
    VALUES ('f9000000-0000-4000-8000-000000000301', 'unpaid')$$,
  '42501', 'customer cannot publish unverified paid video metadata');
RESET ROLE;
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.events WHERE id = 'f9000000-0000-4000-8000-000000000301'
    AND content_status = 'published' AND sold_out AND ticket_url = 'https://example.invalid/tickets'
    AND event_timezone = 'America/New_York'),
  'active customer can publish without a second approval and defaults to Eastern time');
UPDATE public.events SET event_timezone = 'America/Los_Angeles'
WHERE id = 'f9000000-0000-4000-8000-000000000301';
SELECT pg_temp.assert_true(
  (SELECT event_timezone = 'America/Los_Angeles' FROM public.events WHERE id = 'f9000000-0000-4000-8000-000000000301'),
  'event accepts a valid IANA time zone');
UPDATE public.events SET start_date = '2026-11-01', end_time = '01:30:00'
WHERE id = 'f9000000-0000-4000-8000-000000000301';
SELECT pg_temp.assert_true(
  (SELECT ends_at = '2026-11-01 09:30:00+00'::timestamptz FROM public.events
    WHERE id = 'f9000000-0000-4000-8000-000000000301'),
  'event expiration resolves repeated local times consistently');
UPDATE public.events SET end_time = NULL WHERE id = 'f9000000-0000-4000-8000-000000000301';
SELECT pg_temp.assert_true(
  (SELECT ends_at = '2026-11-02 08:00:00+00'::timestamptz FROM public.events
    WHERE id = 'f9000000-0000-4000-8000-000000000301'),
  'event without an end time expires at local midnight after its final day');
SELECT pg_temp.expect_error(
  $$UPDATE public.events SET event_timezone = 'Not/A_Timezone' WHERE id = 'f9000000-0000-4000-8000-000000000301'$$,
  '23514', 'event rejects an invalid time zone');
SELECT pg_temp.expect_error(
  $$UPDATE public.events SET ticket_url = 'javascript:alert(1)' WHERE id = 'f9000000-0000-4000-8000-000000000301'$$,
  '23514', 'unsafe ticket URL rejected');
SELECT pg_temp.expect_error(
  $$UPDATE public.ad_positions SET coverage = 'regional'
    WHERE page = 'homepage' AND position_type = 'left_sidebar' AND position_number = 5$$,
  '23514', 'reserved position coverage cannot be changed');

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000002', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000002"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9000000-0000-4000-8000-000000000202',
    'f9000000-0000-4000-8000-000000000101', 'left_sidebar')$$,
  'P0003', 'nationwide cannot overlap an existing state reservation');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000003', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000003"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step3_ids VALUES ('state-b', public.reserve_ad_position(
  'f9000000-0000-4000-8000-000000000203', 'f9000000-0000-4000-8000-000000000102', 'left_sidebar'));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(DISTINCT position_id) = 1 AND count(*) = 2 FROM public.ad_reservations
   WHERE id IN (SELECT id FROM step3_ids WHERE label IN ('state-a', 'state-b'))),
  'disjoint states can share the flexible physical position');

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000005', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000005"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9000000-0000-4000-8000-000000000205',
    'f9000000-0000-4000-8000-000000000102', 'left_sidebar')$$,
  'P0003', 'overlapping state cannot double-book flexible position');
RESET ROLE;

UPDATE public.ad_reservations SET status = 'cancelled'
WHERE id IN (SELECT id FROM step3_ids WHERE label IN ('state-a', 'state-b'));
SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000002', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000002"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step3_ids VALUES ('nationwide', public.reserve_ad_position(
  'f9000000-0000-4000-8000-000000000202', 'f9000000-0000-4000-8000-000000000101', 'left_sidebar'));
RESET ROLE;
UPDATE public.ad_purchases SET payment_intent_id = 'step3-nationwide'
WHERE id = (SELECT purchase_id FROM public.ad_reservations WHERE id = (SELECT id FROM step3_ids WHERE label = 'nationwide'));
INSERT INTO step3_ids
SELECT 'nationwide-purchase', purchase_id FROM public.ad_reservations WHERE id = (SELECT id FROM step3_ids WHERE label = 'nationwide');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM step3_ids WHERE label = 'nationwide-purchase'), 'step3-nationwide-key')->>'success')::boolean,
  'nationwide flexible reservation can be verified');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000005', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000005"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9000000-0000-4000-8000-000000000205',
    'f9000000-0000-4000-8000-000000000102', 'left_sidebar')$$,
  'P0003', 'state cannot overlap an existing nationwide reservation');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000004', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000004"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step3_ids VALUES ('right-state', public.reserve_ad_position(
  'f9000000-0000-4000-8000-000000000204', 'f9000000-0000-4000-8000-000000000103', 'right_sidebar'));
RESET ROLE;
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.ad_reservations r JOIN public.ad_positions p ON p.id = r.position_id
    WHERE r.id = (SELECT id FROM step3_ids WHERE label = 'right-state')
      AND p.position_number = 5 AND p.coverage = 'regional'),
  'regional-only position accepts state coverage');
SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000002', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000002"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9000000-0000-4000-8000-000000000206',
    'f9000000-0000-4000-8000-000000000104', 'right_sidebar')$$,
  'P0003', 'regional-only position rejects nationwide coverage');
RESET ROLE;

UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM step3_ids WHERE label = 'nationwide');
UPDATE public.ad_purchases SET is_active = false WHERE id = (SELECT id FROM step3_ids WHERE label = 'nationwide-purchase');
SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000001"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step3_ids VALUES ('calendar-state', public.start_calendar_ad_subscription(
  'f9000000-0000-4000-8000-000000000207', 'f9000000-0000-4000-8000-000000000111', 'left_sidebar', 'monthly'));
RESET ROLE;
INSERT INTO step3_ids
SELECT 'calendar-purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM step3_ids WHERE label = 'calendar-state');
UPDATE public.ad_purchases SET payment_intent_id = 'step3-calendar'
WHERE id = (SELECT id FROM step3_ids WHERE label = 'calendar-purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM step3_ids WHERE label = 'calendar-purchase'), 'step3-calendar-key')->>'success')::boolean,
  'calendar state reservation on flexible position can be verified');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000002', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000002"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.start_calendar_ad_subscription('f9000000-0000-4000-8000-000000000208',
    'f9000000-0000-4000-8000-000000000112', 'left_sidebar', 'monthly')$$,
  'P0003', 'calendar nationwide cannot overlap existing state coverage');
RESET ROLE;

-- Each category has independent capacity, while Events accepts businesses in any category.
CREATE TEMP TABLE step3_categories AS
SELECT id AS category_id,
  ('f9000000-0000-4000-8000-' || lpad((2000 + row_number() OVER (ORDER BY id))::text, 12, '0'))::uuid AS business_id,
  ('f9000000-0000-4000-8000-' || lpad((3000 + row_number() OVER (ORDER BY id))::text, 12, '0'))::uuid AS category_ad,
  ('f9000000-0000-4000-8000-' || lpad((4000 + row_number() OVER (ORDER BY id))::text, 12, '0'))::uuid AS event_ad,
  NULL::uuid AS category_reservation, NULL::uuid AS event_reservation,
  NULL::uuid AS category_purchase, NULL::uuid AS event_purchase
FROM public.categories;
GRANT SELECT, UPDATE ON step3_categories TO authenticated;
GRANT SELECT ON step3_categories TO service_role;

INSERT INTO public.businesses(id, owner_id, name)
SELECT business_id, 'f9000000-0000-4000-8000-000000000001', 'Category fixture'
FROM step3_categories;
INSERT INTO public.business_categories(business_id, category_id)
SELECT business_id, category_id FROM step3_categories;
INSERT INTO public.advertisements(id, owner_id, business_id, title, placement_type, category_id,
  ad_size, rotation_strategy, is_nationwide, landing_url)
SELECT category_ad, 'f9000000-0000-4000-8000-000000000001'::uuid, business_id, 'Category fixture',
  'category'::public.ad_placement_type, category_id, 'small'::public.ad_size, 'fixed'::public.ad_rotation_strategy, true, 'https://example.invalid/category'
FROM step3_categories
UNION ALL
SELECT event_ad, 'f9000000-0000-4000-8000-000000000001'::uuid, business_id, 'Events fixture',
  'events'::public.ad_placement_type, NULL::uuid, 'small'::public.ad_size, 'fixed'::public.ad_rotation_strategy, true, 'https://example.invalid/events'
FROM step3_categories;
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, is_purchasable)
SELECT ('f9000000-0000-4000-8000-' || lpad((120+n)::text, 12, '0'))::uuid,
  pt.id, 'Category or events fixture ' || n, 30, true
FROM public.product_types pt CROSS JOIN generate_series(1, 2) n WHERE pt.name = 'Advertisement';
INSERT INTO public.pricing(plan_id, price_cents, valid_from)
SELECT id, 100, now() - interval '1 day' FROM public.pricing_plans
WHERE id IN ('f9000000-0000-4000-8000-000000000121', 'f9000000-0000-4000-8000-000000000122');
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES
('f9000000-0000-4000-8000-000000000121', 30, 'category', 'left_sidebar', 'small', 'nationwide', 'fixed'),
('f9000000-0000-4000-8000-000000000122', 30, 'events', 'left_sidebar', 'small', 'nationwide', 'fixed');
UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE page IN ('category', 'events') AND position_type = 'left_sidebar' AND position_number = 1;

SELECT set_config('request.jwt.claim.sub', 'f9000000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9000000-0000-4000-8000-000000000001"}', true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE item record; category_hold uuid; event_hold uuid;
BEGIN
  FOR item IN SELECT * FROM step3_categories ORDER BY category_id LOOP
    category_hold := public.reserve_ad_position(item.category_ad, 'f9000000-0000-4000-8000-000000000121', 'left_sidebar');
    event_hold := public.reserve_ad_position(item.event_ad, 'f9000000-0000-4000-8000-000000000122', 'left_sidebar');
    UPDATE step3_categories SET category_reservation = category_hold, event_reservation = event_hold
      WHERE category_id = item.category_id;
    PERFORM public.cancel_ad_reservation(event_hold);
  END LOOP;
END
$$;
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 16 AND count(DISTINCT r.category_id) = 16
    AND count(DISTINCT r.position_id) = 1 AND count(DISTINCT r.lane) = 1
   FROM step3_categories c JOIN public.ad_reservations r ON r.id = c.category_reservation),
  'all 16 categories have independent capacity at the same physical position');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 16 AND bool_and(r.page = 'events' AND r.category_id IS NULL AND r.status = 'cancelled')
   FROM step3_categories c JOIN public.ad_reservations r ON r.id = c.event_reservation),
  'Events inventory accepts businesses from every category');
SET LOCAL ROLE authenticated;
UPDATE step3_categories SET event_reservation = public.reserve_ad_position(
  event_ad, 'f9000000-0000-4000-8000-000000000122', 'left_sidebar')
WHERE category_id = (SELECT category_id FROM step3_categories ORDER BY category_id LIMIT 1);
RESET ROLE;
UPDATE step3_categories c SET category_purchase = r.purchase_id
FROM public.ad_reservations r WHERE r.id = c.category_reservation;
UPDATE step3_categories c SET event_purchase = r.purchase_id
FROM public.ad_reservations r WHERE r.id = c.event_reservation AND r.status = 'held';
UPDATE public.ad_purchases SET payment_intent_id = 'step3-category-' || id::text
WHERE id IN (SELECT category_purchase FROM step3_categories);
UPDATE public.ad_purchases SET payment_intent_id = 'step3-event-' || id::text
WHERE id IN (SELECT event_purchase FROM step3_categories WHERE event_purchase IS NOT NULL);
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (SELECT bool_and((public.verify_ad_purchase(category_purchase, 'step3-category-' || category_purchase::text)->>'success')::boolean)
   FROM step3_categories),
  'all 16 category reservations can be verified independently');
SELECT pg_temp.assert_true(
  (SELECT (public.verify_ad_purchase(event_purchase, 'step3-event-' || event_purchase::text)->>'success')::boolean
   FROM step3_categories WHERE event_purchase IS NOT NULL),
  'an Events reservation can be verified');
RESET ROLE;
SET LOCAL ROLE authenticated;
UPDATE public.advertisements SET content_status = 'published'
WHERE id IN (SELECT category_ad FROM step3_categories)
   OR id IN (SELECT event_ad FROM step3_categories WHERE event_purchase IS NOT NULL);
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT bool_and((SELECT count(*) = 1 AND bool_and(ad_id = c.category_ad)
    FROM public.get_visible_ad_positions('category', c.category_id, NULL)))
   FROM step3_categories c),
  'each category delivers only its own advertisement');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 AND bool_and(ad_id = (SELECT event_ad FROM step3_categories WHERE event_purchase IS NOT NULL))
   FROM public.get_visible_ad_positions('events', NULL, NULL)),
  'verified Events advertisement is delivered independently of business category');
ROLLBACK;
