\set ON_ERROR_STOP on
\pset pager off
BEGIN;
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_setting('lavairan.disposable_009', true) IS DISTINCT FROM 'yes'
    OR EXISTS (SELECT 1 FROM public.customer_applications) THEN
    RAISE EXCEPTION 'Run only in the explicitly marked empty isolated database';
  END IF;
END
$$;
CREATE FUNCTION pg_temp.assert_true(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF;
  RAISE NOTICE 'PASS: %', label;
END
$$;
CREATE FUNCTION pg_temp.expect_error(stmt text, expected text, label text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE code text;
BEGIN
  BEGIN
    EXECUTE stmt;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS code = RETURNED_SQLSTATE;
    IF code = expected THEN RAISE NOTICE 'PASS: %', label; RETURN; END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'FAIL: % (expected %)', label, expected;
END
$$;
DO $$
DECLARE temp_schema name;
BEGIN
  SELECT nspname INTO STRICT temp_schema FROM pg_catalog.pg_namespace WHERE oid = pg_catalog.pg_my_temp_schema();
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO anon, authenticated', temp_schema);
END
$$;

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at)
VALUES ('f9400000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
  'application-admin@example.invalid', now(), now());
INSERT INTO public.profiles(id, role, account_status)
VALUES ('f9400000-0000-4000-8000-000000000001', 'administrator', 'active');
SELECT set_config('request.jwt.claim.sub', 'f9400000-0000-4000-8000-000000000001', true);
SELECT set_config('request.jwt.claims', '{"sub":"f9400000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);

SET LOCAL ROLE anon;
SELECT public.submit_customer_application(' Person ', ' Business ', ' Description ', ' PERSON@EXAMPLE.INVALID ',
  '+1 (202) 555-0123', '', 5::smallint, ' Small Town ',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1));
SELECT pg_temp.expect_error($q$SELECT * FROM public.customer_applications$q$, '42501', 'anonymous users cannot read applications');
SELECT pg_temp.expect_error($q$INSERT INTO public.customer_applications DEFAULT VALUES$q$, '42501', 'anonymous users cannot write applications directly');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','person@example.invalid','2025550123','',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23505', 'case-insensitive duplicate is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B',repeat('x',501),'other@example.invalid','2025550123','',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23514', 'description over 500 characters is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','123','',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23514', 'invalid phone is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','2025550123','javascript:alert(1)',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23514', 'unsafe website is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','2025550123','https://example.invalid:bad',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23514', 'invalid website port is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','2025550123','https://example.invalid:99999',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23514', 'out-of-range website port is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','2025550123','',999::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23503', 'unknown state is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','2025550123','',5::smallint,'City',
  'f9400000-0000-4000-8000-000000000099'::uuid)$q$, '23503', 'unknown category is rejected');
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','other@example.invalid','2025550123','',5::smallint,' ',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, '23514', 'empty city is rejected');
SELECT public.submit_customer_application('P','B',repeat('x',500),'limit@example.invalid','2025550123',
  'https://example.invalid:443/path:99999/',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1));
RESET ROLE;
SELECT pg_temp.assert_true((SELECT count(*) = 1 AND min(email) = 'person@example.invalid'
  AND min(status) = 'pending' AND min(city) = 'Small Town' AND bool_and(website IS NULL)
  FROM public.customer_applications WHERE email = 'person@example.invalid'), 'application is normalized and pending');
SELECT pg_temp.assert_true((SELECT count(*) = 1 AND min(char_length(business_description)) = 500
  AND min(website) = 'https://example.invalid:443/path:99999/'
  FROM public.customer_applications WHERE email = 'limit@example.invalid'), '500-character description and HTTPS website are accepted');

SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true((SELECT count(*) = 0 FROM public.customer_applications), 'administrator without MFA cannot read');
SELECT pg_temp.expect_error($q$UPDATE public.customer_applications SET status='pending'$q$, '42501', 'authenticated users cannot change applications');
SELECT set_config('request.jwt.claims', '{"sub":"f9400000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SELECT pg_temp.assert_true((SELECT count(*) = 2 FROM public.customer_applications), 'active administrator with MFA can read');
RESET ROLE;

INSERT INTO public.customer_applications(full_name,business_name,business_description,email,phone,state_id,city,category_id,created_at)
SELECT 'P', 'B', 'D', 'quota-' || n || '@example.invalid', '2025550123', 5, 'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1), now()
FROM generate_series(1,28) n;
SET LOCAL ROLE anon;
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','capacity@example.invalid','2025550123','',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, 'P0001', 'shared ten-minute intake limit is enforced');
RESET ROLE;
SELECT pg_temp.assert_true((SELECT count(*) = 30 FROM public.customer_applications), 'rejected submission does not insert');
UPDATE public.customer_applications SET created_at = now() - interval '11 minutes';
INSERT INTO public.customer_applications(full_name,business_name,business_description,email,phone,state_id,city,category_id,created_at)
SELECT 'P', 'B', 'D', 'daily-' || n || '@example.invalid', '2025550123', 5, 'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1), now() - interval '11 minutes'
FROM generate_series(1,70) n;
SET LOCAL ROLE anon;
SELECT pg_temp.expect_error($q$SELECT public.submit_customer_application('P','B','D','daily-limit@example.invalid','2025550123','',5::smallint,'City',
  (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1))$q$, 'P0001', 'shared daily intake limit is enforced');
RESET ROLE;
ROLLBACK;
