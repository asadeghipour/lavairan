\set ON_ERROR_STOP on
\pset pager off
BEGIN;
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_setting('lavairan.disposable_012', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'Run only in the explicitly marked disposable database';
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

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, raw_user_meta_data)
SELECT ('f9700000-0000-4000-8000-' || lpad(n::text,12,'0'))::uuid,
  'authenticated','authenticated','test-012-' || n || '@example.invalid',now(),now(),'{}'
FROM generate_series(1,6) n;
INSERT INTO public.profiles(id, role, account_status, deletion_state) VALUES
('f9700000-0000-4000-8000-000000000001','customer','active',NULL),
('f9700000-0000-4000-8000-000000000002','customer','active',NULL),
('f9700000-0000-4000-8000-000000000003','customer','suspended',NULL),
('f9700000-0000-4000-8000-000000000004','customer','deleted','completed'),
('f9700000-0000-4000-8000-000000000005','administrator','active',NULL);
INSERT INTO auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at)
VALUES
('f9700000-0000-4000-8001-000000000001','f9700000-0000-4000-8000-000000000001','totp','unverified',now(),now()),
('f9700000-0000-4000-8001-000000000002','f9700000-0000-4000-8000-000000000002','totp','verified',now(),now());
INSERT INTO public.businesses(id,owner_id,name,content_status) VALUES
('f9700000-0000-4000-8002-000000000001','f9700000-0000-4000-8000-000000000001','Synthetic private one','draft'),
('f9700000-0000-4000-8002-000000000002','f9700000-0000-4000-8000-000000000002','Synthetic private two','draft'),
('f9700000-0000-4000-8002-000000000003','f9700000-0000-4000-8000-000000000002','Synthetic public','published');
INSERT INTO public.advertisements(id,owner_id,title,placement_type,ad_size,is_nationwide)
VALUES ('f9700000-0000-4000-8003-000000000002','f9700000-0000-4000-8000-000000000002','Synthetic private ad','homepage','small',true);
INSERT INTO public.events(owner_id,title,start_date,is_nationwide)
VALUES ('f9700000-0000-4000-8000-000000000002','Synthetic private event',CURRENT_DATE + 10,true);
INSERT INTO public.pricing_plans(id,product_type_id,name,billing_period)
SELECT 'f9700000-0000-4000-8004-000000000001',id,'Synthetic 012 plan',30
FROM public.product_types WHERE name='Advertisement';
INSERT INTO public.ad_purchases(owner_id,ad_id,plan_id,price_cents_paid,expires_at)
VALUES ('f9700000-0000-4000-8000-000000000002','f9700000-0000-4000-8003-000000000002',
  'f9700000-0000-4000-8004-000000000001',1000,now()+interval '30 days');

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.customer_session_ready(),'existing active customer with only an unverified factor allowed');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.businesses WHERE id IN
  ('f9700000-0000-4000-8002-000000000001','f9700000-0000-4000-8002-000000000002')),'only own private business visible');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8000-000000000002',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'verified MFA blocks aal1');
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM public.profiles),'aal1 cannot read customer profile');
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM public.businesses WHERE content_status='draft'),'aal1 cannot read private businesses');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.businesses WHERE name='Synthetic public'),'public business remains visible at aal1');
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM public.ad_purchases),'aal1 cannot read purchases');
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM public.advertisements),'aal1 cannot read private advertisements');
SELECT pg_temp.assert_true((SELECT count(*)=0 FROM public.events),'aal1 cannot read private events');
SELECT pg_temp.expect_error($q$SELECT public.request_account_deletion('f9700000-0000-4000-8000-000000000002')$q$,
  'P0001','aal1 cannot call account deletion function');
RESET ROLE;
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.customer_session_ready(),'verified MFA accepts aal2');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.businesses WHERE content_status='draft'),'aal2 sees own private business only');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.ad_purchases),'aal2 sees own purchase');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.advertisements),'aal2 sees own private advertisement');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.events),'aal2 sees own private event');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8000-000000000003',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'suspended customer blocked');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8000-000000000004',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'deleted customer blocked');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8000-000000000006',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000006","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'unactivated identity blocked');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8000-000000000005',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.get_current_admin() IS NULL,'administrator aal1 remains denied');
RESET ROLE;
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.get_current_admin() IS NOT NULL,'administrator aal2 remains allowed');
SELECT pg_temp.assert_true((SELECT count(*)=2 FROM public.businesses WHERE id IN
  ('f9700000-0000-4000-8002-000000000001','f9700000-0000-4000-8002-000000000002')),'administrator aal2 can review private businesses');
RESET ROLE;
SET LOCAL ROLE anon;
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.businesses WHERE name='Synthetic public'),'anonymous public visibility preserved');
RESET ROLE;
ROLLBACK;
