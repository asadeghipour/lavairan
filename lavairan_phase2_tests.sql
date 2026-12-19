-- LavaIran Phase 2: local database acceptance tests.
-- Execute ONLY inside the local supabase_db_lavairan container.
-- Every fixture and test operation is rolled back. No remote calls, real accounts,
-- real payment transactions, or persistent schema changes are performed.
-- Test claims simulate JWTs; this does not test actual Auth/token issuance or Kong.
\set ON_ERROR_STOP on
\pset pager off
\pset null '(null)'
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = public, extensions, pg_catalog;
DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR
     (SELECT count(*) FROM supabase_migrations.schema_migrations
       WHERE version IN ('001','002','003','004')) <> 4 THEN
    RAISE EXCEPTION 'Aborting: expected local Phase 2 migration history is missing';
  END IF;
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Run as postgres inside the local Docker container only';
  END IF;
  IF EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f7000000-0000-4000-8000-%') THEN
    RAISE EXCEPTION 'Aborting: reserved test user IDs already exist';
  END IF;
END
$guard$;

CREATE TEMP TABLE phase2_results (
  test_id integer PRIMARY KEY, test_name text NOT NULL, status text NOT NULL,
  detail text NOT NULL
) ON COMMIT DROP;

-- SECURITY INVOKER is deliberate: each test operates as the actual database
-- role, not as an owner who bypasses RLS. A private subtransaction rolls back
-- even successful test writes. Unexpected errors are failures, not denials.
CREATE FUNCTION pg_temp.phase2_test(
  n integer, label text, role_name text, user_id uuid, aal text,
  sql_text text, allowed_states text[] DEFAULT ARRAY[]::text[],
  allowed_message text DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY INVOKER AS $test$
DECLARE
  ok boolean := false;
  detail_text text := '';
  errcode text;
  errmsg text;
BEGIN
  BEGIN
    PERFORM set_config('request.jwt.claim.sub', COALESCE(user_id::text,''), true);
    PERFORM set_config('request.jwt.claim.role', role_name, true);
    PERFORM set_config('request.jwt.claims',
      (jsonb_build_object('role',role_name,'aal',aal) ||
       CASE WHEN user_id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('sub',user_id::text) END)::text,true);
    EXECUTE format('SET LOCAL ROLE %I', role_name);
    EXECUTE sql_text INTO ok;
    detail_text := CASE WHEN ok IS TRUE THEN 'Expected assertion satisfied'
                        ELSE 'Assertion returned false or NULL' END;
    RAISE EXCEPTION USING ERRCODE='PZ001', MESSAGE='Rollback isolated test';
  EXCEPTION
    WHEN SQLSTATE 'PZ001' THEN NULL;
    WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS errcode = RETURNED_SQLSTATE, errmsg = MESSAGE_TEXT;
      ok := errcode = ANY(allowed_states)
        AND (allowed_message IS NULL OR errmsg ~* allowed_message);
      detail_text := CASE WHEN ok THEN 'Expected rejection: ' ELSE 'Unexpected error: ' END
                     || errcode || ' ' || errmsg;
  END;
  INSERT INTO pg_temp.phase2_results VALUES(n,label,
    CASE WHEN ok IS TRUE THEN 'PASS' ELSE 'FAIL' END,detail_text);
END
$test$;
DO $suite$
BEGIN
  PERFORM pg_temp.phase2_test(1, 'All four migrations recorded', 'postgres', NULL::uuid, 'aal1', $sql$SELECT count(*)=4 FROM supabase_migrations.schema_migrations WHERE version IN ('001','002','003','004')$sql$);
  PERFORM pg_temp.phase2_test(2, 'All 19 application tables have RLS enabled', 'postgres', NULL::uuid, 'aal1', $sql$SELECT count(*)=19 AND bool_and(relrowsecurity) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='r' AND c.relname IN ('profiles','audit_logs','customer_notifications','states','cities','regional_groups','regional_group_states','categories','businesses','business_categories','business_listings','events','product_types','pricing_plans','pricing','ad_slots','advertisements','ad_purchases','listing_purchases')$sql$);
  PERFORM pg_temp.phase2_test(3, 'Sixteen categories present', 'postgres', NULL::uuid, 'aal1', $sql$SELECT count(*)=16 FROM categories$sql$);
  PERFORM pg_temp.phase2_test(4, 'Fifty states plus DC present', 'postgres', NULL::uuid, 'aal1', $sql$SELECT count(*)=51 FROM states$sql$);
  PERFORM pg_temp.phase2_test(5, 'Seven groups and every state mapped', 'postgres', NULL::uuid, 'aal1', $sql$SELECT (SELECT count(*) FROM regional_groups)=7 AND (SELECT count(DISTINCT state_id) FROM regional_group_states)=51$sql$);
  PERFORM pg_temp.phase2_test(6, '144 sample cities preserved and linked', 'postgres', NULL::uuid, 'aal1', $sql$SELECT count(*)=144 AND count(s.id)=144 FROM cities c LEFT JOIN states s ON s.id=c.state_id$sql$);
  PERFORM pg_temp.phase2_test(7, 'Eight plans all disabled', 'postgres', NULL::uuid, 'aal1', $sql$SELECT count(*)=8 AND bool_and(NOT is_purchasable) FROM pricing_plans$sql$);
  PERFORM pg_temp.phase2_test(8, 'No seeded prices', 'postgres', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS(SELECT 1 FROM pricing)$sql$);
  PERFORM pg_temp.phase2_test(9, 'Anonymous test identity established', 'anon', NULL::uuid, 'aal1', $sql$SELECT current_user='anon' AND auth.uid() IS NULL$sql$);
  PERFORM pg_temp.phase2_test(10, 'Authenticated test identity established', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT current_user='authenticated' AND auth.uid()='f7000000-0000-4000-8000-000000000001'::uuid$sql$);
END
$suite$;

-- Test fixtures only. No real payment processor or external auth calls.
INSERT INTO auth.users(id,aud,role,email,created_at,updated_at,email_confirmed_at) VALUES
('f7000000-0000-4000-8000-000000000001','authenticated','authenticated','phase2-test-1@example.invalid',now(),now(),now()),
('f7000000-0000-4000-8000-000000000002','authenticated','authenticated','phase2-test-2@example.invalid',now(),now(),now()),
('f7000000-0000-4000-8000-000000000003','authenticated','authenticated','phase2-test-3@example.invalid',now(),now(),now()),
('f7000000-0000-4000-8000-000000000004','authenticated','authenticated','phase2-test-4@example.invalid',now(),now(),now()),
('f7000000-0000-4000-8000-000000000005','authenticated','authenticated','phase2-test-5@example.invalid',now(),now(),now()),
('f7000000-0000-4000-8000-000000000006','authenticated','authenticated','phase2-test-6@example.invalid',now(),now(),now());
INSERT INTO profiles(id,full_name,role,account_status,deletion_state) VALUES
('f7000000-0000-4000-8000-000000000001','Phase 2 test 1','customer','active',NULL),
('f7000000-0000-4000-8000-000000000002','Phase 2 test 2','customer','active',NULL),
('f7000000-0000-4000-8000-000000000003','Phase 2 test 3','customer','suspended',NULL),
('f7000000-0000-4000-8000-000000000004','Phase 2 test 4','administrator','active',NULL),
('f7000000-0000-4000-8000-000000000005','Phase 2 test 5','administrator','suspended',NULL),
('f7000000-0000-4000-8000-000000000006','Phase 2 test 6','customer','deleted','completed')
ON CONFLICT(id) DO UPDATE SET full_name=EXCLUDED.full_name, role=EXCLUDED.role, account_status=EXCLUDED.account_status, deletion_state=EXCLUDED.deletion_state;
INSERT INTO businesses(id,owner_id,name,content_status) VALUES
('f7000000-0000-4000-8000-000000000011','f7000000-0000-4000-8000-000000000001','Phase2 test business 11','draft'),
('f7000000-0000-4000-8000-000000000012','f7000000-0000-4000-8000-000000000002','Phase2 test business 12','published'),
('f7000000-0000-4000-8000-000000000013','f7000000-0000-4000-8000-000000000002','Phase2 test business 13','draft'),
('f7000000-0000-4000-8000-000000000014','f7000000-0000-4000-8000-000000000003','Phase2 test business 14','published'),
('f7000000-0000-4000-8000-000000000015','f7000000-0000-4000-8000-000000000001','Phase2 test business 15','published'),
('f7000000-0000-4000-8000-000000000016','f7000000-0000-4000-8000-000000000006','Phase2 test business 16','published'),
('f7000000-0000-4000-8000-000000000017','f7000000-0000-4000-8000-000000000001','Phase2 test business 17','draft');
INSERT INTO business_listings(id,business_id,tier,content_status) VALUES ('f7000000-0000-4000-8000-000000000021','f7000000-0000-4000-8000-000000000011','free','draft'),('f7000000-0000-4000-8000-000000000022','f7000000-0000-4000-8000-000000000012','premium','published'),('f7000000-0000-4000-8000-000000000023','f7000000-0000-4000-8000-000000000015','free','published');
-- Disable only defective INSERT triggers while preparing baseline fixtures.
-- Restore each immediately; all tests exercise the installed enabled triggers.
ALTER TABLE events DISABLE TRIGGER prevent_active_suspended_event;
INSERT INTO events(id,owner_id,business_id,title,start_date,is_nationwide,content_status) VALUES ('f7000000-0000-4000-8000-000000000031','f7000000-0000-4000-8000-000000000002','f7000000-0000-4000-8000-000000000012','Phase2 public event',current_date+1,TRUE,'published'),('f7000000-0000-4000-8000-000000000032','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000011','Phase2 own event',current_date+1,TRUE,'draft');
ALTER TABLE events ENABLE TRIGGER prevent_active_suspended_event;
ALTER TABLE advertisements DISABLE TRIGGER prevent_active_suspended_ad;
INSERT INTO advertisements(id,owner_id,business_id,title,placement_type,ad_size,is_nationwide,content_status) VALUES
('f7000000-0000-4000-8000-000000000041','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000011','Phase2 test ad 41','homepage','small',TRUE,'draft'),
('f7000000-0000-4000-8000-000000000042','f7000000-0000-4000-8000-000000000002','f7000000-0000-4000-8000-000000000012','Phase2 test ad 42','homepage','small',TRUE,'published'),
('f7000000-0000-4000-8000-000000000043','f7000000-0000-4000-8000-000000000002','f7000000-0000-4000-8000-000000000012','Phase2 test ad 43','homepage','small',TRUE,'published'),
('f7000000-0000-4000-8000-000000000044','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000015','Phase2 test ad 44','homepage','small',TRUE,'published');
ALTER TABLE advertisements ENABLE TRIGGER prevent_active_suspended_ad;
INSERT INTO pricing_plans(id,product_type_id,name,billing_period,is_purchasable)
SELECT 'f7000000-0000-4000-8000-000000000051',id,'__phase2_test_ad',30,TRUE FROM product_types WHERE name='Advertisement';
INSERT INTO pricing_plans(id,product_type_id,name,billing_period,is_purchasable)
SELECT 'f7000000-0000-4000-8000-000000000052',id,'__phase2_test_premium',30,TRUE FROM product_types WHERE name='Directory Listing';
INSERT INTO pricing(plan_id,price_cents,valid_from) VALUES ('f7000000-0000-4000-8000-000000000051',100,now()-interval '1 day'),('f7000000-0000-4000-8000-000000000052',100,now()-interval '1 day');
ALTER TABLE ad_purchases DISABLE TRIGGER prevent_inactive_ad_subscription;
INSERT INTO ad_purchases(id,ad_id,owner_id,plan_id,price_cents_paid,starts_at,expires_at,payment_verified,is_active,payment_verified_idempotency_key) VALUES
('f7000000-0000-4000-8000-000000000061','f7000000-0000-4000-8000-000000000041','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000051',100,now()-interval '1 day',now()+interval '29 days',FALSE,FALSE,NULL),
('f7000000-0000-4000-8000-000000000062','f7000000-0000-4000-8000-000000000042','f7000000-0000-4000-8000-000000000002','f7000000-0000-4000-8000-000000000051',100,now()-interval '1 day',now()+interval '29 days',TRUE,TRUE,'phase2-verified-fixture'),
('f7000000-0000-4000-8000-000000000063','f7000000-0000-4000-8000-000000000044','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000051',100,now()-interval '5 days',now()-interval '1 day',TRUE,FALSE,'phase2-expired-fixture');
ALTER TABLE ad_purchases ENABLE TRIGGER prevent_inactive_ad_subscription;
INSERT INTO listing_purchases(id,business_id,owner_id,plan_id,price_cents_paid,starts_at,expires_at)
VALUES ('f7000000-0000-4000-8000-000000000071','f7000000-0000-4000-8000-000000000011','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000052',100,now()-interval '1 day',now()+interval '29 days');
DO $suite$
BEGIN
  PERFORM pg_temp.phase2_test(11, 'Anonymous sees published active business', 'anon', NULL::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000012')$sql$);
  PERFORM pg_temp.phase2_test(12, 'Anonymous cannot see draft business', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000013')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(13, 'Anonymous cannot see suspended-account business', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000014')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(14, 'Anonymous cannot see deleted-account business', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000016')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(15, 'Anonymous sees published event', 'anon', NULL::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.events WHERE id='f7000000-0000-4000-8000-000000000031')$sql$);
  PERFORM pg_temp.phase2_test(16, 'Anonymous sees published premium listing', 'anon', NULL::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.business_listings WHERE id='f7000000-0000-4000-8000-000000000022')$sql$);
  PERFORM pg_temp.phase2_test(17, 'Anonymous sees paid current advertisement', 'anon', NULL::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.advertisements WHERE id='f7000000-0000-4000-8000-000000000042')$sql$);
  PERFORM pg_temp.phase2_test(18, 'Anonymous cannot see unpaid advertisement', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.advertisements WHERE id='f7000000-0000-4000-8000-000000000043')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(19, 'Anonymous cannot see expired advertisement', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.advertisements WHERE id='f7000000-0000-4000-8000-000000000044')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(20, 'Anonymous cannot read profiles', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.profiles WHERE id='f7000000-0000-4000-8000-000000000001')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(21, 'Anonymous cannot read payment records', 'anon', NULL::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.ad_purchases WHERE id='f7000000-0000-4000-8000-000000000062')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(22, 'Anonymous can view reference categories', 'anon', NULL::uuid, 'aal1', $sql$SELECT count(*)=16 FROM categories$sql$);
  PERFORM pg_temp.phase2_test(23, 'Anonymous cannot create business', 'anon', NULL::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO businesses(id,owner_id,name) VALUES ('f7000000-0000-4000-8000-000000000090','f7000000-0000-4000-8000-000000000001','Test anonymous') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(24, 'Customer reads own profile', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id='f7000000-0000-4000-8000-000000000001')$sql$);
  PERFORM pg_temp.phase2_test(25, 'Customer cannot read other profile', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.profiles WHERE id='f7000000-0000-4000-8000-000000000002')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(26, 'Customer reads own draft business', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000011')$sql$);
  PERFORM pg_temp.phase2_test(27, 'Customer cannot read another draft', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000013')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(28, 'Customer creates own business', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO businesses(id,owner_id,name) VALUES ('f7000000-0000-4000-8000-000000000090','f7000000-0000-4000-8000-000000000001','Test business') RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(29, 'Customer cannot create business for another', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO businesses(id,owner_id,name) VALUES ('f7000000-0000-4000-8000-000000000090','f7000000-0000-4000-8000-000000000002','Test spoof') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(30, 'Customer updates own business', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE businesses SET name='Changed' WHERE id='f7000000-0000-4000-8000-000000000011' RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(31, 'Customer deletes own unreferenced business', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (DELETE FROM businesses WHERE id='f7000000-0000-4000-8000-000000000017' RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(32, 'Customer cannot update another business', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE businesses SET name='Changed' WHERE id='f7000000-0000-4000-8000-000000000012' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(33, 'Customer cannot change own role', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE profiles SET role='administrator' WHERE id='f7000000-0000-4000-8000-000000000001' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(34, 'Customer cannot change own account status', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE profiles SET account_status='deleted' WHERE id='f7000000-0000-4000-8000-000000000001' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(35, 'Customer cannot set deletion state directly', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE profiles SET deletion_state='requested',deletion_requested_at=now() WHERE id='f7000000-0000-4000-8000-000000000001' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(36, 'Suspended customer reads own historic business', 'authenticated', 'f7000000-0000-4000-8000-000000000003'::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.businesses WHERE id='f7000000-0000-4000-8000-000000000014')$sql$);
  PERFORM pg_temp.phase2_test(37, 'Suspended customer cannot create business', 'authenticated', 'f7000000-0000-4000-8000-000000000003'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO businesses(id,owner_id,name) VALUES ('f7000000-0000-4000-8000-000000000090','f7000000-0000-4000-8000-000000000003','Suspended') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(38, 'Suspended customer cannot update business', 'authenticated', 'f7000000-0000-4000-8000-000000000003'::uuid, 'aal1', $sql$WITH changed AS (UPDATE businesses SET name='Changed' WHERE id='f7000000-0000-4000-8000-000000000014' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(39, 'Suspended customer cannot delete business', 'authenticated', 'f7000000-0000-4000-8000-000000000003'::uuid, 'aal1', $sql$WITH changed AS (DELETE FROM businesses WHERE id='f7000000-0000-4000-8000-000000000014' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(40, 'Active customer can create event', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO events(id,owner_id,title,start_date,is_nationwide) VALUES ('f7000000-0000-4000-8000-000000000091','f7000000-0000-4000-8000-000000000001','Test event',current_date+1,TRUE) RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(41, 'Active customer can create advertisement', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO advertisements(id,owner_id,title,placement_type,ad_size,is_nationwide) VALUES ('f7000000-0000-4000-8000-000000000092','f7000000-0000-4000-8000-000000000001','Test ad','homepage','small',TRUE) RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(42, 'Customer can create unverified ad purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_purchases(id,ad_id,owner_id,plan_id,price_cents_paid,starts_at,expires_at) VALUES ('f7000000-0000-4000-8000-000000000093','f7000000-0000-4000-8000-000000000041','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000051',100,now(),now()+interval '30 days') RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(43, 'Customer cannot INSERT preverified ad purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_purchases(id,ad_id,owner_id,plan_id,price_cents_paid,starts_at,expires_at,payment_verified,is_active,payment_verified_idempotency_key) VALUES ('f7000000-0000-4000-8000-000000000093','f7000000-0000-4000-8000-000000000041','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000051',100,now(),now()+interval '30 days',TRUE,TRUE,'phase2-spoof-ad') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(44, 'Customer can create unverified listing purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO listing_purchases(id,business_id,owner_id,plan_id,price_cents_paid,starts_at,expires_at) VALUES ('f7000000-0000-4000-8000-000000000094','f7000000-0000-4000-8000-000000000011','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000052',100,now(),now()+interval '30 days') RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(45, 'Customer cannot INSERT preverified listing purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO listing_purchases(id,business_id,owner_id,plan_id,price_cents_paid,starts_at,expires_at,payment_verified,is_active,payment_verified_idempotency_key) VALUES ('f7000000-0000-4000-8000-000000000094','f7000000-0000-4000-8000-000000000011','f7000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000052',100,now(),now()+interval '30 days',TRUE,TRUE,'phase2-spoof-listing') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(46, 'Customer reads own purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT EXISTS (SELECT 1 FROM public.ad_purchases WHERE id='f7000000-0000-4000-8000-000000000061')$sql$);
  PERFORM pg_temp.phase2_test(47, 'Customer cannot read other purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.ad_purchases WHERE id='f7000000-0000-4000-8000-000000000062')$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(48, 'Customer cannot directly verify purchase', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE ad_purchases SET payment_verified=TRUE,payment_verified_idempotency_key='phase2-spoof-update' WHERE id='f7000000-0000-4000-8000-000000000061' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(49, 'Customer cannot modify listing tier', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$WITH changed AS (UPDATE business_listings SET tier='premium' WHERE id='f7000000-0000-4000-8000-000000000021' RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(50, 'Admin without MFA is denied', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal1', $sql$SELECT public.get_current_admin() IS NULL$sql$);
  PERFORM pg_temp.phase2_test(51, 'Admin with aal2 is accepted', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$SELECT public.get_current_admin()='f7000000-0000-4000-8000-000000000004'::uuid$sql$);
  PERFORM pg_temp.phase2_test(52, 'Customer is not administrator', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT public.get_current_admin() IS NULL$sql$);
  PERFORM pg_temp.phase2_test(53, 'Suspended admin is denied', 'authenticated', 'f7000000-0000-4000-8000-000000000005'::uuid, 'aal2', $sql$SELECT public.get_current_admin() IS NULL$sql$);
  PERFORM pg_temp.phase2_test(54, 'Anonymous is not administrator', 'anon', NULL::uuid, 'aal1', $sql$SELECT public.get_current_admin() IS NULL$sql$);
  PERFORM pg_temp.phase2_test(55, 'Administrator reads other profiles', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id='f7000000-0000-4000-8000-000000000002')$sql$);
  PERFORM pg_temp.phase2_test(56, 'Administrator manages reference data', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$WITH changed AS (INSERT INTO categories(name,slug) VALUES ('Phase2 test only','phase2-test-only') RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(57, 'Customer cannot call suspend RPC', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT (public.suspend_business('f7000000-0000-4000-8000-000000000012','Unauthorized')->>'success')::boolean IS NOT TRUE$sql$, ARRAY['42501','P0001']::text[], 'admin access required|permission denied');
  PERFORM pg_temp.phase2_test(58, 'Administrator suspends business via RPC', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$SELECT (public.suspend_business('f7000000-0000-4000-8000-000000000011','Phase2 test reason')->>'success')::boolean$sql$);
  PERFORM pg_temp.phase2_test(59, 'Administrator suspends ad via RPC', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$SELECT (public.suspend_advertisement('f7000000-0000-4000-8000-000000000041','Phase2 test reason')->>'success')::boolean$sql$);
  PERFORM pg_temp.phase2_test(60, 'Administrator suspends customer via RPC', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$SELECT (public.suspend_customer_account('f7000000-0000-4000-8000-000000000001','Phase2 test reason')->>'success')::boolean$sql$);
  PERFORM pg_temp.phase2_test(61, 'Anonymous cannot request deletion for other user', 'anon', NULL::uuid, 'aal1', $sql$SELECT (public.request_account_deletion('f7000000-0000-4000-8000-000000000002')->>'success')::boolean IS NOT TRUE$sql$, ARRAY['42501','P0001']::text[], 'can only delete own account|permission denied');
  PERFORM pg_temp.phase2_test(62, 'Customer requests own account deletion', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT (public.request_account_deletion('f7000000-0000-4000-8000-000000000001')->>'success')::boolean$sql$);
  PERFORM pg_temp.phase2_test(63, 'Customer cannot confirm unrequested deletion', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT (public.confirm_account_deletion('f7000000-0000-4000-8000-000000000001')->>'success')::boolean IS NOT TRUE$sql$, ARRAY['42501','P0002']::text[], 'account deletion must be requested first|permission denied');
  PERFORM pg_temp.phase2_test(64, 'Payment verification RPCs not executable by customer or anonymous', 'postgres', NULL::uuid, 'aal1', $sql$SELECT NOT has_function_privilege('authenticated','public.verify_ad_purchase(uuid,text)','EXECUTE') AND NOT has_function_privilege('anon','public.verify_ad_purchase(uuid,text)','EXECUTE') AND NOT has_function_privilege('authenticated','public.verify_listing_purchase(uuid,text)','EXECUTE') AND NOT has_function_privilege('anon','public.verify_listing_purchase(uuid,text)','EXECUTE')$sql$);
  PERFORM pg_temp.phase2_test(65, 'Service role can execute both verification RPCs', 'postgres', NULL::uuid, 'aal1', $sql$SELECT has_function_privilege('service_role','public.verify_ad_purchase(uuid,text)','EXECUTE') AND has_function_privilege('service_role','public.verify_listing_purchase(uuid,text)','EXECUTE')$sql$);
  PERFORM pg_temp.phase2_test(66, 'Service role verifies legitimate ad purchase', 'service_role', NULL::uuid, 'aal1', $sql$SELECT (public.verify_ad_purchase('f7000000-0000-4000-8000-000000000061','phase2-test-payment-ad')->>'success')::boolean$sql$);
  PERFORM pg_temp.phase2_test(67, 'Service role verifies legitimate premium listing purchase', 'service_role', NULL::uuid, 'aal1', $sql$SELECT (public.verify_listing_purchase('f7000000-0000-4000-8000-000000000071','phase2-test-payment-listing')->>'success')::boolean$sql$);
  PERFORM pg_temp.phase2_test(68, 'Previously verified ad purchase is idempotent', 'service_role', NULL::uuid, 'aal1', $sql$SELECT (public.verify_ad_purchase('f7000000-0000-4000-8000-000000000062','phase2-verified-fixture')->>'idempotent')::boolean$sql$);
  PERFORM pg_temp.phase2_test(69, 'Different key cannot reverify paid ad', 'service_role', NULL::uuid, 'aal1', $sql$SELECT (public.verify_ad_purchase('f7000000-0000-4000-8000-000000000062','different-key')->>'success')::boolean IS NOT TRUE$sql$, ARRAY['P0003']::text[], 'purchase already verified');
  PERFORM pg_temp.phase2_test(70, 'Expired subscription helper does not expose expired record', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.get_active_subscription_for_ad('f7000000-0000-4000-8000-000000000044'))$sql$);
  PERFORM pg_temp.phase2_test(71, 'Unrelated customer cannot obtain private subscription details', 'authenticated', 'f7000000-0000-4000-8000-000000000001'::uuid, 'aal1', $sql$SELECT NOT EXISTS (SELECT 1 FROM public.get_active_subscription_for_ad('f7000000-0000-4000-8000-000000000042'))$sql$, ARRAY['42501']::text[]);
  PERFORM pg_temp.phase2_test(72, 'Fixed slot rejects slot 2', 'postgres', NULL::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_slots(placement_type,ad_size,slot_number,rotation_strategy,is_nationwide) VALUES ('homepage','large',2,'fixed',TRUE) RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['23514']::text[]);
  PERFORM pg_temp.phase2_test(73, 'Rotating slot rejects slot 4', 'postgres', NULL::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_slots(placement_type,ad_size,slot_number,rotation_strategy,is_nationwide) VALUES ('homepage','large',4,'rotating',TRUE) RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['23514']::text[]);
  PERFORM pg_temp.phase2_test(74, 'Rotating slot rejects slot zero', 'postgres', NULL::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_slots(placement_type,ad_size,slot_number,rotation_strategy,is_nationwide) VALUES ('homepage','large',0,'rotating',TRUE) RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['23514']::text[]);
  PERFORM pg_temp.phase2_test(75, 'Duplicate nationwide slot rejected', 'postgres', NULL::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_slots(placement_type,ad_size,slot_number,rotation_strategy,is_nationwide) VALUES ('homepage','large',1,'fixed',TRUE),('homepage','large',1,'fixed',TRUE) RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['23505']::text[]);
  PERFORM pg_temp.phase2_test(76, 'Valid nationwide slot can be provisioned', 'postgres', NULL::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO ad_slots(placement_type,ad_size,slot_number,rotation_strategy,is_nationwide) VALUES ('homepage','large',1,'fixed',TRUE) RETURNING 1) SELECT EXISTS (SELECT 1 FROM changed)$sql$);
  PERFORM pg_temp.phase2_test(77, 'Deleted user cannot create business', 'authenticated', 'f7000000-0000-4000-8000-000000000006'::uuid, 'aal1', $sql$WITH changed AS (INSERT INTO businesses(id,owner_id,name) VALUES ('f7000000-0000-4000-8000-000000000090','f7000000-0000-4000-8000-000000000006','Deleted') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501','P0001']::text[]);
  PERFORM pg_temp.phase2_test(78, 'Administrator cannot directly insert audit record', 'authenticated', 'f7000000-0000-4000-8000-000000000004'::uuid, 'aal2', $sql$WITH changed AS (INSERT INTO audit_logs(admin_user_id,action,resource_type) VALUES ('f7000000-0000-4000-8000-000000000004','phase2-test','test') RETURNING 1) SELECT NOT EXISTS (SELECT 1 FROM changed)$sql$, ARRAY['42501']::text[]);
END
$suite$;

\echo === LavaIran Phase 2 test results ===
SELECT test_id, status, test_name FROM phase2_results ORDER BY test_id;
\echo === Failure details (SQLSTATE and message) ===
SELECT test_id, test_name, detail FROM phase2_results WHERE status='FAIL' ORDER BY test_id;
\echo === Test summary ===
SELECT count(*) AS total, count(*) FILTER (WHERE status='PASS') AS passed,
       count(*) FILTER (WHERE status='FAIL') AS failed FROM phase2_results;
ROLLBACK;
\echo === Rolled back all test fixtures and changes ===
