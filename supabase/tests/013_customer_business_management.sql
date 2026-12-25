\set ON_ERROR_STOP on
\pset pager off
BEGIN;
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_setting('lavairan.disposable_013', true) IS DISTINCT FROM 'yes' THEN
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
VALUES
  ('f9700000-0000-4000-8010-000000000001','authenticated','authenticated','test-013-one@example.invalid',now(),now(),'{}'),
  ('f9700000-0000-4000-8010-000000000002','authenticated','authenticated','test-013-two@example.invalid',now(),now(),'{}');
INSERT INTO public.profiles(id, role, account_status, deletion_state) VALUES
  ('f9700000-0000-4000-8010-000000000001','customer','active',NULL),
  ('f9700000-0000-4000-8010-000000000002','customer','active',NULL);
INSERT INTO auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at)
VALUES ('f9700000-0000-4000-8011-000000000002','f9700000-0000-4000-8010-000000000002','totp','verified',now(),now());

INSERT INTO public.states(id,code,name) VALUES (999,'Z1','Test State 013'),(998,'Z2','Other Test State 013');
INSERT INTO public.cities(id,state_id,name) VALUES
  ('f9700000-0000-4000-8012-000000000001',999,'Test City 013'),
  ('f9700000-0000-4000-8012-000000000002',998,'Other City 013');
INSERT INTO public.categories(id,name,slug) VALUES
  ('f9700000-0000-4000-8013-000000000001','Test Category 013','test-category-013'),
  ('f9700000-0000-4000-8013-000000000002','Test Category 013 B','test-category-013-b');
INSERT INTO public.businesses(id,owner_id,name,content_status,state_id,city_id) VALUES
  ('f9700000-0000-4000-8014-000000000001','f9700000-0000-4000-8010-000000000002','Premium Test Business','published',999,'f9700000-0000-4000-8012-000000000001'),
  ('f9700000-0000-4000-8014-000000000002','f9700000-0000-4000-8010-000000000001','Suspended Test Business','suspended',999,'f9700000-0000-4000-8012-000000000001'),
  ('f9700000-0000-4000-8014-000000000003','f9700000-0000-4000-8010-000000000001','Suspended Listing Test Business','published',999,'f9700000-0000-4000-8012-000000000001');
INSERT INTO public.business_listings(business_id,tier,content_status) VALUES
  ('f9700000-0000-4000-8014-000000000001','premium','published'),
  ('f9700000-0000-4000-8014-000000000002','free','suspended'),
  ('f9700000-0000-4000-8014-000000000003','free','suspended');
INSERT INTO public.business_categories(business_id,category_id) VALUES
  ('f9700000-0000-4000-8014-000000000001','f9700000-0000-4000-8013-000000000001'),
  ('f9700000-0000-4000-8014-000000000001','f9700000-0000-4000-8013-000000000002'),
  ('f9700000-0000-4000-8014-000000000002','f9700000-0000-4000-8013-000000000001'),
  ('f9700000-0000-4000-8014-000000000003','f9700000-0000-4000-8013-000000000001');

SELECT pg_temp.assert_true(
  (SELECT public AND file_size_limit=716800 AND allowed_mime_types=ARRAY['image/png','image/jpeg']::text[]
   FROM storage.buckets WHERE id='business-logos'),
  'logo bucket has public reads and strict size/MIME constraints'
);
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname='storage' AND tablename='objects' AND policyname='business_logos_public_read' AND cmd='SELECT')
  AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname='storage' AND tablename='objects' AND policyname='business_logos_public_read' AND cmd IN ('INSERT','UPDATE','DELETE')),
  'logo bucket adds read-only public policy'
);

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8010-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8010-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.customer_session_ready(),'active customer can manage businesses without enrolled MFA');
SELECT set_config('test.created_business', public.save_customer_business(
  NULL,'New Basic Business','A test description','https://example.invalid','+12025550123',
  'one@example.invalid','1 Test Street','f9700000-0000-4000-8012-000000000001',999::smallint,
  '20001',ARRAY['f9700000-0000-4000-8013-000000000001']::uuid[],true
)::text,true);
SELECT pg_temp.assert_true(
  (SELECT tier='free' AND content_status='published' FROM public.business_listings
   WHERE business_id=current_setting('test.created_business')::uuid),
  'new customer listing is free and can be published'
);
SELECT pg_temp.assert_true(
  (SELECT content_status='published' AND owner_id=auth.uid() FROM public.businesses
   WHERE id=current_setting('test.created_business')::uuid),
  'new business is owned by current customer and published'
);
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.business_categories
    WHERE business_id=current_setting('test.created_business')::uuid
      AND category_id='f9700000-0000-4000-8013-000000000001'),
  'new business category association is saved'
);
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_business(
    'f9700000-0000-4000-8014-000000000001','Attempted takeover',NULL,NULL,NULL,NULL,NULL,
    'f9700000-0000-4000-8012-000000000001',999::smallint,NULL,ARRAY['f9700000-0000-4000-8013-000000000001']::uuid[],false
  )
$q$,'42501','customer cannot edit another customer business');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_business(
    NULL,'Invalid city',NULL,NULL,NULL,NULL,NULL,'f9700000-0000-4000-8012-000000000002',999::smallint,
    NULL,ARRAY['f9700000-0000-4000-8013-000000000001']::uuid[],false
  )
$q$,'22023','city must belong to selected state');
SELECT pg_temp.assert_true(
  (SELECT count(*)=0 FROM storage.objects WHERE bucket_id='business-logos'),
  'no synthetic or customer upload bypasses server-side storage validation'
);
SELECT pg_temp.expect_error($q$
  INSERT INTO storage.objects(bucket_id,name)
  VALUES ('business-logos','f9700000-0000-4000-8010-000000000001/test/logo.png')
$q$,'42501','authenticated users cannot directly upload to logo storage');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8010-000000000002',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8010-000000000002","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'verified MFA blocks business changes at aal1');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_business(
    'f9700000-0000-4000-8014-000000000001','Blocked at aal1',NULL,NULL,NULL,NULL,NULL,
    'f9700000-0000-4000-8012-000000000001',999::smallint,NULL,ARRAY['f9700000-0000-4000-8013-000000000001']::uuid[],true
  )
$q$,'42501','verified MFA customer cannot save at aal1');
RESET ROLE;
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8010-000000000002","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.customer_session_ready(),'verified MFA accepts aal2 for business management');
SELECT public.save_customer_business(
  'f9700000-0000-4000-8014-000000000001','Premium Test Business Edited','Updated description',
  NULL,NULL,NULL,NULL,'f9700000-0000-4000-8012-000000000001',999::smallint,NULL,
  ARRAY['f9700000-0000-4000-8013-000000000001','f9700000-0000-4000-8013-000000000002']::uuid[],true
);
SELECT pg_temp.assert_true(
  (SELECT tier='premium' AND content_status='published' FROM public.business_listings
   WHERE business_id='f9700000-0000-4000-8014-000000000001')
  AND (SELECT count(*)=2 FROM public.business_categories
       WHERE business_id='f9700000-0000-4000-8014-000000000001'),
  'editing preserves premium entitlement, publish status, and multiple categories'
);
SELECT pg_temp.expect_error($q$
  UPDATE public.business_listings SET tier='free'
  WHERE business_id='f9700000-0000-4000-8014-000000000001'
$q$,'P0001','customer cannot change premium tier directly');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9700000-0000-4000-8010-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9700000-0000-4000-8010-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT public.save_customer_business(
  'f9700000-0000-4000-8014-000000000002','Suspended Test Business Edited',NULL,NULL,NULL,NULL,NULL,
  'f9700000-0000-4000-8012-000000000001',999::smallint,NULL,
  ARRAY['f9700000-0000-4000-8013-000000000001']::uuid[],true
);
SELECT pg_temp.assert_true(
  (SELECT content_status='suspended' FROM public.businesses WHERE id='f9700000-0000-4000-8014-000000000002')
  AND (SELECT content_status='suspended' FROM public.business_listings
       WHERE business_id='f9700000-0000-4000-8014-000000000002'),
  'customer save does not unsuspend business or listing'
);
SELECT public.save_customer_business(
  'f9700000-0000-4000-8014-000000000003','Suspended Listing Test Business Edited',NULL,NULL,NULL,NULL,NULL,
  'f9700000-0000-4000-8012-000000000001',999::smallint,NULL,
  ARRAY['f9700000-0000-4000-8013-000000000001']::uuid[],true
);
SELECT pg_temp.assert_true(
  (SELECT content_status='published' FROM public.businesses WHERE id='f9700000-0000-4000-8014-000000000003')
  AND (SELECT content_status='suspended' FROM public.business_listings
       WHERE business_id='f9700000-0000-4000-8014-000000000003'),
  'customer save preserves publication state when only the listing is suspended'
);
RESET ROLE;

SET LOCAL ROLE anon;
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM public.business_listings WHERE business_id=current_setting('test.created_business')::uuid
    AND content_status='published'),
  'published basic listing is publicly visible'
);
RESET ROLE;
ROLLBACK;
