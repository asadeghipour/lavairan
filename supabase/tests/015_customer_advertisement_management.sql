\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR inet_server_addr() IS NOT NULL
    OR current_setting('lavairan.disposable_015', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '015')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f9150000-0000-4000-8000-%')
    OR EXISTS (SELECT 1 FROM public.ad_purchases WHERE payment_verified AND expires_at > now())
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
  NOT EXISTS (SELECT 1 FROM public.ad_positions WHERE enabled OR ad_size IS NOT NULL)
  AND NOT EXISTS (SELECT 1 FROM public.ad_pricing_dimensions)
  AND NOT EXISTS (SELECT 1 FROM public.pricing p JOIN public.pricing_plans pp ON pp.id = p.plan_id
    JOIN public.product_types pt ON pt.id = pp.product_type_id WHERE pt.name = 'Advertisement'
      AND p.valid_from <= now() AND (p.valid_until IS NULL OR p.valid_until > now())),
  'migration does not enable inventory or invent prices');

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
SELECT ('f9150000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'authenticated', 'authenticated', 'step15-' || n || '@example.invalid', now(), now(), now()
FROM generate_series(1, 6) n;
INSERT INTO public.profiles(id, full_name, role, account_status)
SELECT ('f9150000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'Advertisement test fixture', CASE WHEN n = 6 THEN 'administrator' ELSE 'customer' END::public.user_role, 'active'
FROM generate_series(1, 6) n
ON CONFLICT (id) DO UPDATE SET
  role = EXCLUDED.role, account_status = EXCLUDED.account_status, deletion_state = NULL;
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f9150000-0000-4000-8001-000000000005', 'f9150000-0000-4000-8000-000000000005',
  'totp', 'verified', now(), now());

CREATE TEMP TABLE step2d_ids(label text PRIMARY KEY, id uuid);
CREATE TEMP TABLE step2d_positions(label text PRIMARY KEY, id bigint NOT NULL);
GRANT SELECT, INSERT ON step2d_ids TO authenticated;
GRANT SELECT ON step2d_positions TO authenticated;

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$INSERT INTO public.advertisements(owner_id, title, placement_type, ad_size, rotation_strategy,
      is_nationwide, landing_url)
    VALUES ('f9150000-0000-4000-8000-000000000001', 'Unconfigured direct insert',
      'homepage', 'small', 'fixed', true, 'https://example.invalid')$$,
  'P0003', 'direct inserts cannot bypass disabled and unpriced inventory');
SELECT pg_temp.expect_error(
  $$SELECT public.save_customer_ad(NULL, 'Unconfigured', NULL, 'https://example.invalid',
      NULL, NULL, NULL, NULL, NULL, NULL)$$,
  '22023', 'new advertisements require a selected configured placement');
RESET ROLE;

INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT ('f9150000-0000-4000-8000-' || lpad((200 + fixture.number)::text, 12, '0'))::uuid,
  pt.id, fixture.name, fixture.billing_period, fixture.billing_model, true
FROM public.product_types pt
CROSS JOIN (VALUES
  (1, 'Step 15 homepage nationwide monthly', NULL::integer, 'calendar_month'),
  (2, 'Step 15 homepage state monthly', NULL::integer, 'calendar_month'),
  (3, 'Step 15 homepage region monthly', NULL::integer, 'calendar_month'),
  (4, 'Step 15 directory fixed', 30, 'fixed_days'),
  (5, 'Step 15 category fixed', 30, 'fixed_days'),
  (6, 'Step 15 events region monthly', NULL::integer, 'calendar_month')
) AS fixture(number, name, billing_period, billing_model)
WHERE pt.name = 'Advertisement';

INSERT INTO public.pricing(plan_id, price_cents, valid_from)
SELECT id, 10000, now() - interval '1 day'
FROM public.pricing_plans
WHERE id::text LIKE 'f9150000-0000-4000-8000-0000000002%';

INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type, ad_size, coverage, strategy)
VALUES
('f9150000-0000-4000-8000-000000000201', NULL, 'homepage', 'top_banner', 'small', 'nationwide', 'rotating'),
('f9150000-0000-4000-8000-000000000202', NULL, 'homepage', 'top_banner', 'small', 'state', 'rotating'),
('f9150000-0000-4000-8000-000000000203', NULL, 'homepage', 'top_banner', 'small', 'regional', 'rotating'),
('f9150000-0000-4000-8000-000000000204', 30, 'directory', 'right_sidebar', 'small', 'nationwide', 'fixed'),
('f9150000-0000-4000-8000-000000000205', 30, 'category', 'left_sidebar', 'small', 'nationwide', 'fixed'),
('f9150000-0000-4000-8000-000000000206', NULL, 'events', 'top_banner', 'small', 'regional', 'rotating');
INSERT INTO public.ad_annual_discount(singleton, discount_basis_points) VALUES (true, 1000);

UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE (page = 'homepage' AND position_type = 'top_banner' AND position_number = 3)
  OR (page = 'directory' AND position_type = 'right_sidebar' AND position_number = 1)
  OR (page = 'category' AND position_type = 'left_sidebar' AND position_number = 1)
  OR (page = 'events' AND position_type = 'top_banner' AND position_number = 2);
INSERT INTO step2d_positions(label, id)
SELECT 'home-rotating', id FROM public.ad_positions
WHERE page = 'homepage' AND position_type = 'top_banner' AND position_number = 3;
INSERT INTO step2d_positions(label, id)
SELECT 'directory-fixed', id FROM public.ad_positions
WHERE page = 'directory' AND position_type = 'right_sidebar' AND position_number = 1;
INSERT INTO step2d_positions(label, id)
SELECT 'category-fixed', id FROM public.ad_positions
WHERE page = 'category' AND position_type = 'left_sidebar' AND position_number = 1;
INSERT INTO step2d_positions(label, id)
SELECT 'events-rotating', id FROM public.ad_positions
WHERE page = 'events' AND position_type = 'top_banner' AND position_number = 2;

SELECT pg_temp.assert_true(
  public.get_customer_ad_annual_price('f9150000-0000-4000-8000-000000000201') = 108000,
  'annual quote uses the configured monthly price and discount');

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step2d_ids(label, id) VALUES ('customer-1', public.save_customer_ad(
  NULL, 'Homepage rotating one', 'Synthetic ad', 'https://example.invalid/one',
  (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
  'f9150000-0000-4000-8000-000000000201', 'nationwide', NULL, NULL, NULL));
SELECT public.start_calendar_ad_subscription(
  (SELECT id FROM step2d_ids WHERE label = 'customer-1'),
  'f9150000-0000-4000-8000-000000000201', 'top_banner', 'monthly');
SELECT public.set_customer_ad_status((SELECT id FROM step2d_ids WHERE label = 'customer-1'), 'draft');
SELECT pg_temp.assert_true(
  (SELECT a.content_status = 'draft' AND p.payment_verified = false AND p.is_active = false
      AND r.status = 'held'
   FROM step2d_ids i
   JOIN public.advertisements a ON a.id = i.id
   JOIN public.ad_purchases p ON p.ad_id = a.id
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   WHERE i.label = 'customer-1'),
  'unpaid placement hold remains held and unpublished when the customer pauses the draft');
SELECT pg_temp.expect_error(
  $$SELECT public.set_customer_ad_status(
      (SELECT id FROM step2d_ids WHERE label = 'customer-1'), 'published')$$,
  '42501', 'unpaid advertisements cannot be resumed or published');
SELECT pg_temp.expect_error(
  $$UPDATE public.advertisements SET image_url = 'https://example.invalid/image.png'
      WHERE id = (SELECT id FROM step2d_ids WHERE label = 'customer-1')$$,
  '42501', 'customers cannot attach arbitrary image URLs');
SELECT pg_temp.expect_error(
  $$UPDATE public.advertisements SET landing_url = 'javascript:alert(1)'
      WHERE id = (SELECT id FROM step2d_ids WHERE label = 'customer-1')$$,
  '22023', 'database rejects non-HTTP advertisement destinations');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step2d_ids(label, id) VALUES ('customer-2', public.save_customer_ad(
  NULL, 'Homepage rotating two', NULL, 'https://example.invalid/two',
  (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
  'f9150000-0000-4000-8000-000000000201', 'nationwide', NULL, NULL, NULL));
SELECT public.start_calendar_ad_subscription(
  (SELECT id FROM step2d_ids WHERE label = 'customer-2'),
  'f9150000-0000-4000-8000-000000000201', 'top_banner', 'monthly');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step2d_ids(label, id) VALUES ('customer-3', public.save_customer_ad(
  NULL, 'Homepage rotating three', NULL, 'https://example.invalid/three',
  (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
  'f9150000-0000-4000-8000-000000000201', 'nationwide', NULL, NULL, NULL));
SELECT public.start_calendar_ad_subscription(
  (SELECT id FROM step2d_ids WHERE label = 'customer-3'),
  'f9150000-0000-4000-8000-000000000201', 'top_banner', 'monthly');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 3 AND count(DISTINCT r.lane) = 3
   FROM public.ad_reservations r
   JOIN step2d_ids i ON i.id = r.ad_id
   WHERE i.label LIKE 'customer-%' AND r.status = 'held'),
  'rotating positions enforce the existing three-lane capacity');

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000004","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step2d_ids(label, id) VALUES ('customer-4', public.save_customer_ad(
  NULL, 'Homepage rotating four', NULL, 'https://example.invalid/four',
  (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
  'f9150000-0000-4000-8000-000000000201', 'nationwide', NULL, NULL, NULL));
SELECT pg_temp.expect_error(
  $$SELECT public.start_calendar_ad_subscription(
      (SELECT id FROM step2d_ids WHERE label = 'customer-4'),
      'f9150000-0000-4000-8000-000000000201', 'top_banner', 'monthly')$$,
  'P0003', 'a fourth advertiser cannot exceed rotating slot capacity');
SELECT pg_temp.expect_error(
  $$SELECT public.save_customer_ad(
      (SELECT id FROM step2d_ids WHERE label = 'customer-1'), 'Cross-owner edit', NULL,
      'https://example.invalid/four', NULL, NULL, NULL, NULL, NULL, NULL)$$,
  '42501', 'customers cannot edit another owner advertisement');
RESET ROLE;

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.save_customer_ad(NULL, 'MFA test', NULL, 'https://example.invalid/mfa',
      (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
      'f9150000-0000-4000-8000-000000000201', 'nationwide', NULL, NULL, NULL)$$,
  '42501', 'verified customer MFA requires aal2 for advertisement changes');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO step2d_ids(label, id) VALUES ('customer-state', public.save_customer_ad(
  NULL, 'Homepage state option', NULL, 'https://example.invalid/state',
  (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
  'f9150000-0000-4000-8000-000000000202', 'state', NULL,
  (SELECT id FROM public.states ORDER BY id LIMIT 1), NULL));
INSERT INTO step2d_ids(label, id) VALUES ('customer-region', public.save_customer_ad(
  NULL, 'Homepage region option', NULL, 'https://example.invalid/region',
  (SELECT id FROM step2d_positions WHERE label = 'home-rotating'),
  'f9150000-0000-4000-8000-000000000203', 'regional',
  (SELECT region_id FROM public.regional_group_states ORDER BY region_id LIMIT 1), NULL, NULL));
INSERT INTO step2d_ids(label, id) VALUES ('customer-directory', public.save_customer_ad(
  NULL, 'Directory placement', NULL, 'https://example.invalid/directory',
  (SELECT id FROM step2d_positions WHERE label = 'directory-fixed'),
  'f9150000-0000-4000-8000-000000000204', 'nationwide', NULL, NULL, NULL));
INSERT INTO step2d_ids(label, id) VALUES ('customer-category', public.save_customer_ad(
  NULL, 'Category placement', NULL, 'https://example.invalid/category',
  (SELECT id FROM step2d_positions WHERE label = 'category-fixed'),
  'f9150000-0000-4000-8000-000000000205', 'nationwide', NULL, NULL,
  (SELECT id FROM public.categories ORDER BY id LIMIT 1)));
INSERT INTO step2d_ids(label, id) VALUES ('customer-events', public.save_customer_ad(
  NULL, 'Events placement', NULL, 'https://example.invalid/events',
  (SELECT id FROM step2d_positions WHERE label = 'events-rotating'),
  'f9150000-0000-4000-8000-000000000206', 'regional',
  (SELECT region_id FROM public.regional_group_states ORDER BY region_id LIMIT 1), NULL, NULL));
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 5 FROM step2d_ids WHERE label IN
    ('customer-state', 'customer-region', 'customer-directory', 'customer-category', 'customer-events')),
  'configured nationwide, regional, state, directory, category, and Events selections save as drafts');

SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000006","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.suspend_advertisement(
      (SELECT id FROM step2d_ids WHERE label = 'customer-directory'), 'synthetic MFA test')$$,
  'P0001', 'administrator MFA remains required for suspension');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000006","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.suspend_advertisement(
  (SELECT id FROM step2d_ids WHERE label = 'customer-directory'), 'synthetic test suspension');
RESET ROLE;
SELECT set_config('request.jwt.claims', '{"sub":"f9150000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$UPDATE public.advertisements SET content_status = 'draft'
      WHERE id = (SELECT id FROM step2d_ids WHERE label = 'customer-directory')$$,
  '42501', 'customers cannot reverse administrator suspension');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 0 FROM public.get_visible_ad_positions('homepage', NULL, NULL)),
  'unpaid drafts and holds remain absent from public advertising');
RESET ROLE;

ROLLBACK;
