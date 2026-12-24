\set ON_ERROR_STOP on
\pset pager off
BEGIN;
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_setting('lavairan.disposable_011', true) IS DISTINCT FROM 'yes' THEN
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

DELETE FROM lavairan_private.current_agreements;
INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, raw_user_meta_data)
VALUES
('f9600000-0000-4000-8000-000000000001','authenticated','authenticated','test-011-admin@example.invalid',now(),now(),'{}'),
('f9600000-0000-4000-8000-000000000002','authenticated','authenticated','test-011-existing@example.invalid',now(),now(),'{}');
INSERT INTO public.profiles(id, role, account_status) VALUES
('f9600000-0000-4000-8000-000000000001','administrator','active'),
('f9600000-0000-4000-8000-000000000002','customer','active');
INSERT INTO public.customer_applications(id,full_name,business_name,business_description,email,phone,state_id,city,category_id)
SELECT 'f9600000-0000-4000-8001-000000000001','Synthetic User','Synthetic Company','Synthetic test.',
  'test-011-invited@example.invalid','2025550123',5,'Test City',id
FROM public.categories ORDER BY sort_order LIMIT 1;

SELECT set_config('request.jwt.claim.sub','f9600000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9600000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.publish_agreement('customer_agreement','test-v1','TEST DOCUMENT')$q$,
  '42501','administrator without MFA cannot publish');
RESET ROLE;
SELECT set_config('request.jwt.claims','{"sub":"f9600000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT public.review_customer_application('f9600000-0000-4000-8001-000000000001','approved','Synthetic approval');
SELECT public.start_customer_invitation('f9600000-0000-4000-8001-000000000001');
RESET ROLE;
INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, raw_user_meta_data)
SELECT 'f9600000-0000-4000-8000-000000000003','authenticated','authenticated',email,now(),now(),
  jsonb_build_object('lavairan_invite_nonce',nonce)
FROM lavairan_private.customer_invitations WHERE application_id='f9600000-0000-4000-8001-000000000001';
UPDATE auth.users SET invited_at=now(), email_confirmed_at=now()
  WHERE id='f9600000-0000-4000-8000-000000000003';
SELECT set_config('request.jwt.claim.sub','f9600000-0000-4000-8000-000000000003',true);
SELECT set_config('request.jwt.claims','{"sub":"f9600000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.invited_customer_eligible(),'verified invitation is eligible');
SELECT pg_temp.expect_error($q$SELECT public.publish_agreement('customer_agreement','test-v1','TEST DOCUMENT')$q$,
  '42501','customer cannot publish');
SELECT pg_temp.expect_error($q$SELECT public.activate_invited_customer(true,gen_random_uuid(),gen_random_uuid(),gen_random_uuid())$q$,
  '42501','password must be set after invitation');
RESET ROLE;
UPDATE auth.users SET encrypted_password='synthetic-test-hash'
  WHERE id='f9600000-0000-4000-8000-000000000003';
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.activate_invited_customer(true,gen_random_uuid(),gen_random_uuid(),gen_random_uuid())$q$,
  'P1011','missing approved documents block activation');
RESET ROLE;
SELECT pg_temp.assert_true(NOT EXISTS (SELECT 1 FROM public.profiles WHERE id='f9600000-0000-4000-8000-000000000003')
  AND NOT EXISTS (SELECT 1 FROM lavairan_private.agreement_acceptances WHERE user_id='f9600000-0000-4000-8000-000000000003'),
  'failed activation creates no profile or acceptance');
SELECT set_config('request.jwt.claim.sub','f9600000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9600000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT public.publish_agreement('customer_agreement','011-test-v1','SYNTHETIC TEST DOCUMENT');
SELECT public.publish_agreement('terms_of_service','011-test-v1','SYNTHETIC TEST DOCUMENT');
SELECT public.publish_agreement('privacy_policy','011-test-v1','SYNTHETIC TEST DOCUMENT');
SELECT pg_temp.expect_error($q$UPDATE public.agreement_documents SET body='changed'$q$,
  '42501','published documents cannot be edited directly');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','f9600000-0000-4000-8000-000000000002',true);
SELECT set_config('request.jwt.claims','{"sub":"f9600000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.activate_invited_customer(true,
  (SELECT id FROM public.current_agreements() WHERE kind='customer_agreement'),
  (SELECT id FROM public.current_agreements() WHERE kind='terms_of_service'),
  (SELECT id FROM public.current_agreements() WHERE kind='privacy_policy'))$q$,
  '42501','existing unrelated customer cannot activate');
SELECT pg_temp.expect_error($q$SELECT * FROM lavairan_private.agreement_acceptances$q$,
  '42501','acceptance records are not directly readable');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','f9600000-0000-4000-8000-000000000003',true);
SELECT set_config('request.jwt.claims','{"sub":"f9600000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.activate_invited_customer(false,
  (SELECT id FROM public.current_agreements() WHERE kind='customer_agreement'),
  (SELECT id FROM public.current_agreements() WHERE kind='terms_of_service'),
  (SELECT id FROM public.current_agreements() WHERE kind='privacy_policy'))$q$,
  '42501','explicit agreement is required');
SELECT pg_temp.expect_error($q$SELECT public.activate_invited_customer(true,gen_random_uuid(),
  (SELECT id FROM public.current_agreements() WHERE kind='terms_of_service'),
  (SELECT id FROM public.current_agreements() WHERE kind='privacy_policy'))$q$,
  'P1011','incorrect document version is rejected');
SELECT public.activate_invited_customer(true,
  (SELECT id FROM public.current_agreements() WHERE kind='customer_agreement'),
  (SELECT id FROM public.current_agreements() WHERE kind='terms_of_service'),
  (SELECT id FROM public.current_agreements() WHERE kind='privacy_policy'));
SELECT pg_temp.assert_true(lavairan_private.active_customer(),'activated customer is active');
SELECT pg_temp.expect_error($q$SELECT public.activate_invited_customer(true,
  (SELECT id FROM public.current_agreements() WHERE kind='customer_agreement'),
  (SELECT id FROM public.current_agreements() WHERE kind='terms_of_service'),
  (SELECT id FROM public.current_agreements() WHERE kind='privacy_policy'))$q$,
  '42501','duplicate activation is rejected');
RESET ROLE;
SELECT pg_temp.assert_true((SELECT count(*)=3 AND count(DISTINCT document_id)=3 AND bool_and(accepted_at IS NOT NULL)
  FROM lavairan_private.agreement_acceptances WHERE user_id='f9600000-0000-4000-8000-000000000003'),
  'three document versions and timestamps recorded');
SELECT pg_temp.assert_true((SELECT role='customer' AND account_status='active'
  FROM public.profiles WHERE id='f9600000-0000-4000-8000-000000000002'),
  'existing active customer remains unchanged');
ROLLBACK;
