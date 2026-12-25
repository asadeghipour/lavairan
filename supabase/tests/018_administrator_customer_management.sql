\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR current_setting('lavairan.disposable_018', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '018')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f9180000-0000-4000-8000-%') THEN
    RAISE EXCEPTION 'Run only against the isolated disposable database with migration 018 applied';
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

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES
  ('f9180000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
    'admin-step3c@example.invalid', now(), now(), now()),
  ('f9180000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
    'customer-one-step3c@example.invalid', now(), now(), now()),
  ('f9180000-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
    'customer-two-step3c@example.invalid', now(), now(), now()),
  ('f9180000-0000-4000-8000-000000000004', 'authenticated', 'authenticated',
    'suspended-step3c@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES
  ('f9180000-0000-4000-8000-000000000001', 'Synthetic support administrator', 'administrator', 'active'),
  ('f9180000-0000-4000-8000-000000000002', 'Synthetic customer one', 'customer', 'active'),
  ('f9180000-0000-4000-8000-000000000003', 'Synthetic customer two', 'customer', 'active'),
  ('f9180000-0000-4000-8000-000000000004', 'Synthetic suspended customer', 'customer', 'suspended');
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f9180000-0000-4000-8001-000000000001',
  'f9180000-0000-4000-8000-000000000001', 'totp', 'verified', now(), now());
INSERT INTO public.states(id, code, name) VALUES (998, 'Z1', 'Test State 018');
INSERT INTO public.cities(id, state_id, name) VALUES
  ('f9180000-0000-4000-8002-000000000001', 998, 'Test City 018');
INSERT INTO public.categories(id, name, slug)
VALUES ('f9180000-0000-4000-8003-000000000001', 'Test Category 018', 'test-category-018');

SELECT pg_temp.assert_true(
  NOT has_table_privilege('authenticated', 'public.admin_customer_support_sessions', 'SELECT')
  AND has_function_privilege('authenticated', 'public.admin_start_customer_support(uuid,text)', 'EXECUTE')
  AND has_function_privilege('authenticated', 'public.admin_save_customer_business(uuid,uuid,text,text,text,text,text,text,uuid,smallint,text,uuid[],boolean)', 'EXECUTE'),
  'support-session rows are private and mutations are exposed only through guarded RPCs');

SELECT set_config('request.jwt.claims',
  '{"sub":"f9180000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_start_customer_support('f9180000-0000-4000-8000-000000000002', 'AAL1 test')$$,
  'P0001', 'support mode rejects an administrator session without MFA assurance');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9180000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_search_customer_accounts('customer')$$,
  'P0001', 'customer accounts cannot use administrator account search');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9180000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT set_config('test.support_session_id', public.admin_start_customer_support(
  'f9180000-0000-4000-8000-000000000002', 'Customer requested listing and event assistance')::text, true);
SELECT pg_temp.assert_true(
  (SELECT email = 'customer-one-step3c@example.invalid'
    FROM public.admin_search_customer_accounts('customer-one-step3c@example.invalid'))
  AND (SELECT can_manage AND customer_user_id = 'f9180000-0000-4000-8000-000000000002'
    FROM public.admin_get_customer_support(current_setting('test.support_session_id')::uuid)),
  'MFA administrator can search and open a scoped active customer support session');

SELECT set_config('test.business_id', public.admin_save_customer_business(
  current_setting('test.support_session_id')::uuid, NULL,
  'Support-created business', 'Synthetic listing', 'https://example.invalid',
  '202-555-0118', 'owner@example.invalid', '1 Test Street',
  'f9180000-0000-4000-8002-000000000001', 998::smallint, '20001',
  ARRAY['f9180000-0000-4000-8003-000000000001']::uuid[], true
)::text, true);
SELECT pg_temp.assert_true(
  (SELECT owner_id = 'f9180000-0000-4000-8000-000000000002'
      AND content_status = 'published'
    FROM public.businesses WHERE id = current_setting('test.business_id')::uuid)
  AND (SELECT tier = 'free' AND content_status = 'published'
    FROM public.business_listings WHERE business_id = current_setting('test.business_id')::uuid),
  'support creates a published business for the selected customer with a free listing');
SELECT pg_temp.expect_error(
  $$SELECT public.admin_attach_customer_business_logo(
    current_setting('test.support_session_id')::uuid,
    current_setting('test.business_id')::uuid,
    'f9180000-0000-4000-8000-000000000003/not-owned/logo')$$,
  '42501', 'business logo attachment rejects a path outside the selected customer');

RESET ROLE;
UPDATE public.business_listings SET tier = 'premium'
WHERE business_id = current_setting('test.business_id')::uuid;
SELECT set_config('request.jwt.claims',
  '{"sub":"f9180000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_save_customer_business(
  current_setting('test.support_session_id')::uuid,
  current_setting('test.business_id')::uuid,
  'Support-updated business', 'Updated listing', 'https://example.invalid',
  '202-555-0118', 'owner@example.invalid', '1 Test Street',
  'f9180000-0000-4000-8002-000000000001', 998::smallint, '20001',
  ARRAY['f9180000-0000-4000-8003-000000000001']::uuid[], false
);
SELECT pg_temp.assert_true(
  (SELECT name = 'Support-updated business' AND content_status = 'draft'
    FROM public.businesses WHERE id = current_setting('test.business_id')::uuid)
  AND (SELECT tier = 'premium' AND content_status = 'draft'
    FROM public.business_listings WHERE business_id = current_setting('test.business_id')::uuid),
  'business changes preserve an existing premium entitlement and support unpublishing');
SELECT pg_temp.expect_error(
  $$SELECT public.admin_save_customer_business(
    current_setting('test.support_session_id')::uuid,
    'f9180000-0000-4000-8000-000000000003',
    'Other owner','',NULL,NULL,NULL,NULL,
    'f9180000-0000-4000-8002-000000000001',998::smallint,NULL,
    ARRAY['f9180000-0000-4000-8003-000000000001']::uuid[],false)$$,
  '42501', 'support cannot change another customer business');
SELECT public.admin_set_ad_size_requirement('small', 300, 250, 'Synthetic support draft dimensions');
SELECT set_config('test.position_id', (
  SELECT id::text FROM public.ad_positions
  WHERE page = 'homepage' AND position_type = 'top_banner'
    AND position_number = 1 AND strategy = 'fixed'
), true);
SELECT public.admin_configure_ad_position(
  current_setting('test.position_id')::bigint, false, 'small',
  'Assign isolated support draft placement dimensions');
SELECT set_config('test.plan_id', public.admin_set_advertising_monthly_price(
  'homepage', 'top_banner', 'small', 'nationwide', 'fixed', 2500,
  'Synthetic support draft placement price')::text, true);
SELECT public.admin_configure_ad_position(
  current_setting('test.position_id')::bigint, true, 'small',
  'Enable isolated support draft placement');
SELECT set_config('test.ad_id', public.admin_save_customer_ad_draft(
  current_setting('test.support_session_id')::uuid, NULL, 'Support-created ad draft',
  'Synthetic draft only', 'https://example.invalid',
  current_setting('test.position_id')::bigint, current_setting('test.plan_id')::uuid,
  'nationwide', NULL, NULL, NULL
)::text, true);
SELECT pg_temp.assert_true(
  (SELECT owner_id = 'f9180000-0000-4000-8000-000000000002'
      AND content_status = 'draft' AND placement_type = 'homepage'
      AND is_nationwide AND landing_url = 'https://example.invalid'
    FROM public.advertisements WHERE id = current_setting('test.ad_id')::uuid)
  AND NOT EXISTS (SELECT 1 FROM public.ad_purchases WHERE ad_id = current_setting('test.ad_id')::uuid)
  AND NOT EXISTS (SELECT 1 FROM public.ad_reservations WHERE ad_id = current_setting('test.ad_id')::uuid),
  'support creates an unpublished advertisement draft without a purchase or reservation');
SELECT public.admin_save_customer_ad_draft(
  current_setting('test.support_session_id')::uuid, current_setting('test.ad_id')::uuid,
  'Support-edited ad draft', 'Creative only', 'https://example.invalid',
  NULL, NULL, NULL, NULL, NULL, NULL
);
SELECT pg_temp.assert_true(
  (SELECT title = 'Support-edited ad draft' AND content_status = 'draft'
    FROM public.advertisements WHERE id = current_setting('test.ad_id')::uuid),
  'an unpaid advertisement draft supports creative-only edits');
RESET ROLE;

INSERT INTO public.events(
  id, owner_id, title, start_date, start_time, end_date, end_time,
  state_id, city_id, event_timezone, content_status
) VALUES (
  'f9180000-0000-4000-8004-000000000001',
  'f9180000-0000-4000-8000-000000000002', 'Suspended support event',
  current_date + 3, '10:00', current_date + 3, '11:00',
  998, 'f9180000-0000-4000-8002-000000000001', 'America/New_York', 'suspended'
);
SELECT set_config('request.jwt.claims',
  '{"sub":"f9180000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT set_config('test.event_id', public.admin_save_customer_event(
  current_setting('test.support_session_id')::uuid, NULL, 'Support-created event',
  'Synthetic event', 'Community Hall', '1 Test Street', '20001', 998::smallint,
  'f9180000-0000-4000-8002-000000000001', current_date + 4, '10:00',
  current_date + 4, '11:00', 'America/New_York', NULL, false, true
)::text, true);
SELECT pg_temp.assert_true(
  (SELECT owner_id = 'f9180000-0000-4000-8000-000000000002'
      AND content_status = 'published'
    FROM public.events WHERE id = current_setting('test.event_id')::uuid),
  'support can create and publish an event for the selected active customer');
SELECT pg_temp.expect_error(
  $$SELECT public.admin_attach_customer_event_image(
    current_setting('test.support_session_id')::uuid,
    current_setting('test.event_id')::uuid,
    'f9180000-0000-4000-8000-000000000002/f9180000-0000-4000-8004-000000000099/image')$$,
  '42501', 'event image attachment rejects a missing validated storage object');
SELECT pg_temp.expect_error(
  $$SELECT public.admin_save_customer_event(
    current_setting('test.support_session_id')::uuid,
    'f9180000-0000-4000-8004-000000000001',
    'Attempted suspension reversal',NULL,NULL,NULL,NULL,998::smallint,
    'f9180000-0000-4000-8002-000000000001',
    current_date + 5,'10:00',current_date + 5,'11:00',
    'America/New_York',NULL,false,true)$$,
  '42501', 'support cannot edit or reinstate an administrator-suspended event');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f9180000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  $$SELECT public.admin_start_customer_support(
    'f9180000-0000-4000-8000-000000000004', 'Suspended customer test')$$,
  '42501', 'support mode cannot activate or bypass a suspended customer account');

SELECT public.admin_end_customer_support(current_setting('test.support_session_id')::uuid);
SELECT pg_temp.expect_error(
  $$SELECT public.admin_save_customer_event(
    current_setting('test.support_session_id')::uuid,NULL,'After exit',NULL,NULL,NULL,NULL,998::smallint,
    'f9180000-0000-4000-8002-000000000001',
    current_date + 6,'10:00',current_date + 6,'11:00',
    'America/New_York',NULL,false,false)$$,
  '42501', 'ended support sessions cannot continue making changes');
RESET ROLE;

SELECT pg_temp.assert_true(
  (SELECT count(*) >= 5 FROM public.audit_logs
    WHERE admin_user_id = 'f9180000-0000-4000-8000-000000000001'
      AND actor_user_id = 'f9180000-0000-4000-8000-000000000001'
      AND resource_id IN (
        'f9180000-0000-4000-8000-000000000002',
        current_setting('test.business_id')::uuid,
        current_setting('test.event_id')::uuid,
        current_setting('test.ad_id')::uuid
      )
      AND reason = 'Customer requested listing and event assistance')
  AND NOT EXISTS (SELECT 1 FROM public.ad_purchases ap
    WHERE ap.owner_id = 'f9180000-0000-4000-8000-000000000002')
  AND NOT EXISTS (SELECT 1 FROM public.ad_reservations ar
    WHERE ar.owner_id = 'f9180000-0000-4000-8000-000000000002')
  AND NOT EXISTS (SELECT 1 FROM public.ad_payment_attempts pa
    WHERE pa.owner_id = 'f9180000-0000-4000-8000-000000000002')
  AND NOT EXISTS (SELECT 1 FROM public.ad_subscriptions ads
    WHERE ads.owner_id = 'f9180000-0000-4000-8000-000000000002'),
  'support edits are reasoned and audited, without charges, reservations, or recurring billing');

ROLLBACK;
