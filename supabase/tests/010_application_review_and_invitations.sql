\set ON_ERROR_STOP on
\pset pager off
BEGIN;
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_setting('lavairan.disposable_010', true) IS DISTINCT FROM 'yes'
    OR EXISTS (SELECT 1 FROM public.customer_applications)
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f9500000-%') THEN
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
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO anon, authenticated, service_role', temp_schema);
END
$$;

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, raw_user_meta_data)
VALUES
('f9500000-0000-4000-8000-000000000001','authenticated','authenticated','admin@example.invalid',now(),now(),'{}'),
('f9500000-0000-4000-8000-000000000002','authenticated','authenticated','customer@example.invalid',now(),now(),'{}'),
('f9500000-0000-4000-8000-000000000003','authenticated','authenticated','existing-admin@example.invalid',now(),now(),'{}');
INSERT INTO public.profiles(id, role, account_status) VALUES
('f9500000-0000-4000-8000-000000000001','administrator','active'),
('f9500000-0000-4000-8000-000000000002','customer','active'),
('f9500000-0000-4000-8000-000000000003','administrator','active');
INSERT INTO public.customer_applications(id,full_name,business_name,business_description,email,phone,state_id,city,category_id)
SELECT ('f9500000-0000-4000-8001-' || lpad(n::text,12,'0'))::uuid, 'Person', 'Business', 'Description',
  CASE n WHEN 3 THEN 'existing-admin@example.invalid' ELSE 'review-' || n || '@example.invalid' END,
  '2025550123', 5, 'City', (SELECT id FROM public.categories ORDER BY sort_order LIMIT 1)
FROM generate_series(1,5) n;

SELECT set_config('request.jwt.claim.sub','f9500000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9500000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000001','approved','reason')$q$,
  '42501','administrator without MFA cannot review');
SELECT pg_temp.expect_error($q$UPDATE public.customer_applications SET status='approved'$q$,
  '42501','direct application modification is denied');
SELECT set_config('request.jwt.claim.sub','f9500000-0000-4000-8000-000000000002',true);
SELECT set_config('request.jwt.claims','{"sub":"f9500000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}',true);
SELECT pg_temp.expect_error($q$SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000001','approved','reason')$q$,
  '42501','customer with MFA cannot review');
SELECT pg_temp.assert_true(lavairan_private.active_customer(),'existing active customer remains active');
SELECT set_config('request.jwt.claim.sub','f9500000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9500000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
SELECT pg_temp.expect_error($q$SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000001','approved',' ')$q$,
  '22023','review reason is required');
SELECT pg_temp.expect_error($q$SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000003','approved','reason')$q$,
  'P1004','existing privileged account cannot be linked');
SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000002','rejected','Not eligible');
SELECT pg_temp.expect_error($q$SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000002','approved','reason')$q$,
  'P0003','rejected application cannot be approved again');
SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000001','approved','Approved');
SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000004','approved','Approved');
SELECT public.review_customer_application('f9500000-0000-4000-8001-000000000005','approved','Approved');
SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000001');
SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000004');
SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000005');
SELECT pg_temp.expect_error($q$SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000001')$q$,
  'P0005','simultaneous or uncertain invitation is blocked');
SELECT pg_temp.expect_error($q$SELECT public.record_customer_invitation_failure('f9500000-0000-4000-8001-000000000001',gen_random_uuid(),'x')$q$,
  '42501','administrator cannot forge delivery failure');
RESET ROLE;

SELECT pg_temp.expect_error($q$INSERT INTO auth.users(id,aud,role,email,raw_user_meta_data)
  VALUES('f9500000-0000-4000-8000-000000000011','authenticated','authenticated','review-1@example.invalid','{}')$q$,
  '42501','reserved email cannot be claimed without invitation nonce');
INSERT INTO auth.users(id,aud,role,email,raw_user_meta_data)
SELECT 'f9500000-0000-4000-8000-000000000011','authenticated','authenticated','review-1@example.invalid',
  jsonb_build_object('lavairan_invite_nonce',nonce)
FROM lavairan_private.customer_invitations WHERE application_id='f9500000-0000-4000-8001-000000000001';
SELECT pg_temp.assert_true((SELECT user_id='f9500000-0000-4000-8000-000000000011'
  FROM lavairan_private.customer_invitations WHERE application_id='f9500000-0000-4000-8001-000000000001'),
  'invited Auth user is bound to the approved application');
SELECT pg_temp.assert_true((SELECT NOT (raw_user_meta_data ? 'lavairan_invite_nonce') FROM auth.users
  WHERE id='f9500000-0000-4000-8000-000000000011'),'invitation nonce is removed from user metadata');
SELECT pg_temp.assert_true(NOT EXISTS(SELECT 1 FROM public.profiles
  WHERE id='f9500000-0000-4000-8000-000000000011'),'invited user receives no active profile');
SELECT set_config('request.jwt.claim.sub','f9500000-0000-4000-8000-000000000011',true);
SELECT set_config('request.jwt.claims','{"sub":"f9500000-0000-4000-8000-000000000011","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT lavairan_private.active_customer(),'invited user remains restricted');
SELECT pg_temp.expect_error($q$INSERT INTO public.businesses(owner_id,name)
  VALUES('f9500000-0000-4000-8000-000000000011','Unauthorized')$q$, '42501','invited user cannot create a business');
RESET ROLE;
UPDATE auth.users SET invited_at=now() WHERE id='f9500000-0000-4000-8000-000000000011';
SELECT pg_temp.assert_true((SELECT invitation_state='sent' FROM public.customer_applications
  WHERE id='f9500000-0000-4000-8001-000000000001'),'Auth invitation marks delivery sent');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.audit_logs WHERE action='invitation_sent'
  AND resource_id='f9500000-0000-4000-8001-000000000001'),'invitation delivery is audited');
SELECT pg_temp.assert_true((SELECT count(*)=1 FROM public.audit_logs WHERE action='application_rejected'
  AND reason='Not eligible' AND resource_id='f9500000-0000-4000-8001-000000000002'),'rejection reason is audited');
SELECT set_config('request.jwt.claim.sub','f9500000-0000-4000-8000-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9500000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000001')$q$,
  'P0003','sent invitation cannot be sent again');
RESET ROLE;

SELECT public.record_customer_invitation_failure('f9500000-0000-4000-8001-000000000004',
  (SELECT nonce FROM lavairan_private.customer_invitations WHERE application_id='f9500000-0000-4000-8001-000000000004'),
  'auth_delivery_unknown');
SELECT pg_temp.assert_true((SELECT invitation_state='uncertain' FROM public.customer_applications
  WHERE id='f9500000-0000-4000-8001-000000000004'),'ambiguous delivery is marked uncertain');
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000004')$q$,
  'P0005','uncertain delivery cannot be immediately retried');
RESET ROLE;
UPDATE lavairan_private.customer_invitations SET attempted_at=now()-interval '6 minutes'
  WHERE application_id='f9500000-0000-4000-8001-000000000004';
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error($q$SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000004')$q$,
  'P0005','uncertain delivery remains blocked after waiting');
RESET ROLE;
SELECT public.record_customer_invitation_failure('f9500000-0000-4000-8001-000000000005',
  (SELECT nonce FROM lavairan_private.customer_invitations WHERE application_id='f9500000-0000-4000-8001-000000000005'),
  'over_email_send_rate_limit');
SELECT pg_temp.assert_true((SELECT invitation_state='retryable' FROM public.customer_applications
  WHERE id='f9500000-0000-4000-8001-000000000005'),'known pre-delivery rate limit is retryable');
SET LOCAL ROLE authenticated;
SELECT public.start_customer_invitation('f9500000-0000-4000-8001-000000000005');
RESET ROLE;
ROLLBACK;
