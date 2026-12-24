-- Run only against the explicitly marked, network-isolated disposable database.
\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';
DO $$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR inet_server_addr() IS NOT NULL
    OR current_setting('lavairan.disposable_step3', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '008')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id = 'f9300000-0000-4000-8000-000000000001')
    OR EXISTS (SELECT 1 FROM public.ad_purchases WHERE NOT inventory_managed AND expires_at > now())
    OR EXISTS (SELECT 1 FROM public.ad_slots WHERE current_ad_id IS NOT NULL)
    OR EXISTS (SELECT 1 FROM public.ad_reservations WHERE status = 'confirmed' AND expires_at > now()) THEN
    RAISE EXCEPTION 'Run only in the explicitly marked isolated disposable database';
  END IF;
END
$$;
CREATE FUNCTION pg_temp.assert_true(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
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
  (SELECT count(*) = 2 FROM public.regional_groups WHERE name IN ('West', 'Northeast'))
  AND NOT EXISTS (
    SELECT 1 FROM public.regional_group_states a JOIN public.regional_group_states b ON b.state_id = a.state_id
    JOIN public.regional_groups ga ON ga.id = a.region_id JOIN public.regional_groups gb ON gb.id = b.region_id
    WHERE ga.name = 'West' AND gb.name = 'Northeast')
  AND EXISTS (SELECT 1 FROM public.regional_group_states s JOIN public.regional_groups g ON g.id = s.region_id
    WHERE g.name = 'West' AND s.state_id = 5),
  'test regions are disjoint and California belongs to West');

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES ('f9300000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
  'lane-fixture@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES ('f9300000-0000-4000-8000-000000000001', 'Lane fixture', 'customer', 'active')
ON CONFLICT(id) DO UPDATE SET role = EXCLUDED.role, account_status = EXCLUDED.account_status;
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT ('f9300000-0000-4000-8000-' || lpad((100+n)::text, 12, '0'))::uuid,
  pt.id, 'Lane fixture ' || n, CASE WHEN n <= 3 THEN 30 ELSE NULL END,
  CASE WHEN n <= 3 THEN 'fixed_days' ELSE 'calendar_month' END, true
FROM public.product_types pt CROSS JOIN generate_series(1, 5) n WHERE pt.name = 'Advertisement';
INSERT INTO public.pricing(plan_id, price_cents, valid_from)
SELECT id, 1000, now() - interval '1 day' FROM public.pricing_plans WHERE id::text LIKE 'f930%';
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES
('f9300000-0000-4000-8000-000000000101', 30, 'homepage', 'top_banner', 'small', 'nationwide', 'rotating'),
('f9300000-0000-4000-8000-000000000102', 30, 'homepage', 'top_banner', 'small', 'regional', 'rotating'),
('f9300000-0000-4000-8000-000000000103', 30, 'homepage', 'top_banner', 'small', 'state', 'rotating'),
('f9300000-0000-4000-8000-000000000104', NULL, 'homepage', 'top_banner', 'small', 'nationwide', 'rotating'),
('f9300000-0000-4000-8000-000000000105', NULL, 'homepage', 'top_banner', 'small', 'regional', 'rotating');
UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 3;
INSERT INTO public.advertisements(id, owner_id, title, placement_type, ad_size, rotation_strategy,
  rotation_interval_seconds, is_nationwide, region_id, state_id, landing_url)
SELECT ('f9300000-0000-4000-8000-' || lpad((200+n)::text, 12, '0'))::uuid,
  'f9300000-0000-4000-8000-000000000001', 'Lane fixture', 'homepage', 'small', 'rotating', 10,
  n IN (1,2,3,4,14),
  CASE WHEN n IN (5,6,7,8,15) THEN (SELECT id FROM public.regional_groups WHERE name = 'West')
       WHEN n IN (9,10,11,12) THEN (SELECT id FROM public.regional_groups WHERE name = 'Northeast') END,
  CASE WHEN n = 13 THEN 5 END, 'https://example.invalid/'
FROM generate_series(1, 15) n;
CREATE TEMP TABLE lane_ids(label text PRIMARY KEY, id uuid NOT NULL);
GRANT SELECT, INSERT ON lane_ids TO authenticated, service_role;
SELECT set_config('request.jwt.claim.sub', 'f9300000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claims', '{"role":"authenticated","aal":"aal1","sub":"f9300000-0000-4000-8000-000000000001"}', true);

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('national-first', public.reserve_ad_position(
  'f9300000-0000-4000-8000-000000000201', 'f9300000-0000-4000-8000-000000000101', 'top_banner'));
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000205', 'f9300000-0000-4000-8000-000000000102', 'top_banner')$$,
  'P0003', 'nationwide hold blocks regional booking in every lane');
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000213', 'f9300000-0000-4000-8000-000000000103', 'top_banner')$$,
  'P0003', 'nationwide hold blocks state booking in every lane');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'national-first');

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('regional-first', public.reserve_ad_position(
  'f9300000-0000-4000-8000-000000000205', 'f9300000-0000-4000-8000-000000000102', 'top_banner'));
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000201', 'f9300000-0000-4000-8000-000000000101', 'top_banner')$$,
  'P0003', 'regional hold blocks nationwide booking in every lane');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'regional-first');

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('fixed-national-for-calendar', public.reserve_ad_position(
  'f9300000-0000-4000-8000-000000000201', 'f9300000-0000-4000-8000-000000000101', 'top_banner'));
SELECT pg_temp.expect_error(
  $$SELECT public.start_calendar_ad_subscription('f9300000-0000-4000-8000-000000000215', 'f9300000-0000-4000-8000-000000000105', 'top_banner', 'monthly')$$,
  'P0003', 'fixed-day nationwide hold blocks calendar regional booking across lanes');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'fixed-national-for-calendar');

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('fixed-regional-for-calendar', public.reserve_ad_position(
  'f9300000-0000-4000-8000-000000000205', 'f9300000-0000-4000-8000-000000000102', 'top_banner'));
SELECT pg_temp.expect_error(
  $$SELECT public.start_calendar_ad_subscription('f9300000-0000-4000-8000-000000000214', 'f9300000-0000-4000-8000-000000000104', 'top_banner', 'monthly')$$,
  'P0003', 'fixed-day regional hold blocks calendar nationwide booking across lanes');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'fixed-regional-for-calendar');

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids
SELECT 'national-' || n, public.reserve_ad_position(
  ('f9300000-0000-4000-8000-' || lpad((200+n)::text, 12, '0'))::uuid,
  'f9300000-0000-4000-8000-000000000101', 'top_banner')
FROM generate_series(1,3) n;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000204', 'f9300000-0000-4000-8000-000000000101', 'top_banner')$$,
  'P0003', 'fourth nationwide advertiser is rejected');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 3 AND count(DISTINCT lane) = 3 FROM public.ad_reservations
   WHERE id IN (SELECT id FROM lane_ids WHERE label IN ('national-1','national-2','national-3'))),
  'three nationwide advertisers occupy the three lanes');
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id IN
  (SELECT id FROM lane_ids WHERE label IN ('national-1','national-2','national-3'));

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids
SELECT 'regional-' || n, public.reserve_ad_position(
  ('f9300000-0000-4000-8000-' || lpad((200+n)::text, 12, '0'))::uuid,
  'f9300000-0000-4000-8000-000000000102', 'top_banner')
FROM generate_series(5,7) n UNION ALL
SELECT 'regional-' || n, public.reserve_ad_position(
  ('f9300000-0000-4000-8000-' || lpad((200+n)::text, 12, '0'))::uuid,
  'f9300000-0000-4000-8000-000000000102', 'top_banner')
FROM generate_series(9,11) n;
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000208', 'f9300000-0000-4000-8000-000000000102', 'top_banner')$$,
  'P0003', 'fourth advertiser in an overlapping region is rejected');
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000213', 'f9300000-0000-4000-8000-000000000103', 'top_banner')$$,
  'P0003', 'state overlapping a full region is rejected');
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000201', 'f9300000-0000-4000-8000-000000000101', 'top_banner')$$,
  'P0003', 'nationwide booking is rejected against regional lanes');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 6 AND count(DISTINCT lane) = 3
    AND count(DISTINCT region_id) = 2 FROM public.ad_reservations
   WHERE id IN (SELECT id FROM lane_ids WHERE label LIKE 'regional-%' AND label <> 'regional-first')),
  'disjoint regions each retain three advertisers in the same position');
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id IN
  (SELECT id FROM lane_ids WHERE label LIKE 'regional-%' AND label <> 'regional-first');

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('calendar-national', public.start_calendar_ad_subscription(
  'f9300000-0000-4000-8000-000000000214', 'f9300000-0000-4000-8000-000000000104', 'top_banner', 'monthly'));
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000205', 'f9300000-0000-4000-8000-000000000102', 'top_banner')$$,
  'P0003', 'calendar nationwide hold blocks fixed-day regional booking across lanes');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE purchase_id IN (
  SELECT purchase_id FROM public.ad_subscription_periods WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'calendar-national'));

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('calendar-regional', public.start_calendar_ad_subscription(
  'f9300000-0000-4000-8000-000000000215', 'f9300000-0000-4000-8000-000000000105', 'top_banner', 'monthly'));
SELECT pg_temp.expect_error(
  $$SELECT public.reserve_ad_position('f9300000-0000-4000-8000-000000000201', 'f9300000-0000-4000-8000-000000000101', 'top_banner')$$,
  'P0003', 'calendar regional hold blocks fixed-day nationwide booking across lanes');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE purchase_id IN (
  SELECT purchase_id FROM public.ad_subscription_periods WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'calendar-regional'));

-- Simulate legacy conflicting records in different lanes to exercise verification.
SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('expired-national', public.reserve_ad_position(
  'f9300000-0000-4000-8000-000000000201', 'f9300000-0000-4000-8000-000000000101', 'top_banner'));
RESET ROLE;
UPDATE public.ad_reservations SET hold_expires_at = clock_timestamp() - interval '1 second'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'expired-national');
SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('replacement-regional', public.reserve_ad_position(
  'f9300000-0000-4000-8000-000000000205', 'f9300000-0000-4000-8000-000000000102', 'top_banner'));
RESET ROLE;
UPDATE public.ad_reservations SET lane = 2 WHERE id = (SELECT id FROM lane_ids WHERE label = 'replacement-regional');
UPDATE public.ad_purchases SET payment_intent_id = 'lane-expired-national'
WHERE id = (SELECT purchase_id FROM public.ad_reservations WHERE id = (SELECT id FROM lane_ids WHERE label = 'expired-national'));
INSERT INTO lane_ids SELECT 'expired-purchase', purchase_id FROM public.ad_reservations
WHERE id = (SELECT id FROM lane_ids WHERE label = 'expired-national');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM lane_ids WHERE label = 'expired-purchase'), 'lane-expired-key')->>'status') = 'reconciliation_required',
  'late fixed-day payment reconciles against a different-lane regional replacement');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'replacement-regional');

UPDATE public.ad_reservations SET status = 'held', lane = 2
WHERE id = (SELECT id FROM lane_ids WHERE label = 'regional-first');
UPDATE public.ad_reservations SET status = 'held'
WHERE purchase_id IN (SELECT purchase_id FROM public.ad_subscription_periods
  WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'calendar-national'));
INSERT INTO lane_ids SELECT 'calendar-national-purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'calendar-national');
UPDATE public.ad_purchases SET payment_intent_id = 'lane-calendar-national'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'calendar-national-purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM lane_ids WHERE label = 'calendar-national-purchase'), 'lane-calendar-national-key')->>'status') = 'reconciliation_required',
  'calendar nationwide payment reconciles against a different-lane regional hold');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'regional-first');

UPDATE public.ad_reservations SET status = 'held', lane = 2
WHERE id = (SELECT id FROM lane_ids WHERE label = 'national-first');
UPDATE public.ad_reservations SET status = 'held'
WHERE purchase_id IN (SELECT purchase_id FROM public.ad_subscription_periods
  WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'calendar-regional'));
INSERT INTO lane_ids SELECT 'calendar-regional-purchase', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'calendar-regional');
UPDATE public.ad_purchases SET payment_intent_id = 'lane-calendar-regional'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'calendar-regional-purchase');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM lane_ids WHERE label = 'calendar-regional-purchase'), 'lane-calendar-regional-key')->>'status') = 'reconciliation_required',
  'calendar regional payment reconciles against a different-lane nationwide hold');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'national-first');

INSERT INTO public.ad_recurring_terms(version, terms, active)
VALUES ('lane-terms', 'Charge the agreed amount at the agreed billing frequency.', true);
SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('renew-national', public.start_calendar_ad_subscription(
  'f9300000-0000-4000-8000-000000000214', 'f9300000-0000-4000-8000-000000000104', 'top_banner', 'monthly'));
RESET ROLE;
INSERT INTO lane_ids SELECT 'renew-national-initial', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'renew-national');
UPDATE public.ad_purchases SET payment_intent_id = 'lane-renew-national'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'renew-national-initial');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM lane_ids WHERE label = 'renew-national-initial'), 'lane-renew-national-key')->>'success')::boolean,
  'nationwide calendar subscription activates before renewal test');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM lane_ids WHERE label = 'renew-national'), true, 'lane-terms', 1000);
RESET ROLE;
UPDATE public.ad_reservations SET status = 'held', lane = 2,
  starts_at = (SELECT paid_through FROM public.ad_subscriptions WHERE id = (SELECT id FROM lane_ids WHERE label = 'renew-national')),
  expires_at = (SELECT paid_through + interval '30 days' FROM public.ad_subscriptions WHERE id = (SELECT id FROM lane_ids WHERE label = 'renew-national')),
  hold_expires_at = clock_timestamp() + interval '15 minutes'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'regional-first');
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.reserve_calendar_ad_renewal(%L::uuid)', (SELECT id FROM lane_ids WHERE label = 'renew-national')),
  'P0003', 'nationwide renewal rejects a different-lane regional hold');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'regional-first');
SET LOCAL ROLE service_role;
INSERT INTO lane_ids VALUES ('renew-national-purchase', public.reserve_calendar_ad_renewal((SELECT id FROM lane_ids WHERE label = 'renew-national')));
RESET ROLE;
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.ad_reservations WHERE purchase_id = (SELECT id FROM lane_ids WHERE label = 'renew-national-purchase') AND status = 'held'),
  'nationwide renewal succeeds after the regional conflict is removed');
UPDATE public.ad_reservations SET status = 'cancelled'
WHERE purchase_id IN (SELECT id FROM lane_ids WHERE label IN ('renew-national-initial','renew-national-purchase'));

SET LOCAL ROLE authenticated;
INSERT INTO lane_ids VALUES ('renew-regional', public.start_calendar_ad_subscription(
  'f9300000-0000-4000-8000-000000000215', 'f9300000-0000-4000-8000-000000000105', 'top_banner', 'monthly'));
RESET ROLE;
INSERT INTO lane_ids SELECT 'renew-regional-initial', purchase_id FROM public.ad_subscription_periods
WHERE subscription_id = (SELECT id FROM lane_ids WHERE label = 'renew-regional');
UPDATE public.ad_purchases SET payment_intent_id = 'lane-renew-regional'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'renew-regional-initial');
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.verify_ad_purchase((SELECT id FROM lane_ids WHERE label = 'renew-regional-initial'), 'lane-renew-regional-key')->>'success')::boolean,
  'regional calendar subscription activates before renewal test');
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal((SELECT id FROM lane_ids WHERE label = 'renew-regional'), true, 'lane-terms', 1000);
RESET ROLE;
UPDATE public.ad_reservations SET status = 'held', lane = 2,
  starts_at = (SELECT paid_through FROM public.ad_subscriptions WHERE id = (SELECT id FROM lane_ids WHERE label = 'renew-regional')),
  expires_at = (SELECT paid_through + interval '30 days' FROM public.ad_subscriptions WHERE id = (SELECT id FROM lane_ids WHERE label = 'renew-regional')),
  hold_expires_at = clock_timestamp() + interval '15 minutes'
WHERE id = (SELECT id FROM lane_ids WHERE label = 'national-first');
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(
  format('SELECT public.reserve_calendar_ad_renewal(%L::uuid)', (SELECT id FROM lane_ids WHERE label = 'renew-regional')),
  'P0003', 'regional renewal rejects a different-lane nationwide hold');
RESET ROLE;
UPDATE public.ad_reservations SET status = 'cancelled' WHERE id = (SELECT id FROM lane_ids WHERE label = 'national-first');
SET LOCAL ROLE service_role;
INSERT INTO lane_ids VALUES ('renew-regional-purchase', public.reserve_calendar_ad_renewal((SELECT id FROM lane_ids WHERE label = 'renew-regional')));
RESET ROLE;
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.ad_reservations WHERE purchase_id = (SELECT id FROM lane_ids WHERE label = 'renew-regional-purchase') AND status = 'held'),
  'regional renewal succeeds after the nationwide conflict is removed');
ROLLBACK;
