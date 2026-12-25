\set ON_ERROR_STOP on
\pset pager off
BEGIN;
DO $$
BEGIN
  IF inet_server_addr() IS NOT NULL OR current_setting('lavairan.disposable_014', true) IS DISTINCT FROM 'yes' THEN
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
  ('f9800000-0000-4000-8020-000000000001','authenticated','authenticated','test-014-one@example.invalid',now(),now(),'{}'),
  ('f9800000-0000-4000-8020-000000000002','authenticated','authenticated','test-014-two@example.invalid',now(),now(),'{}'),
  ('f9800000-0000-4000-8020-000000000003','authenticated','authenticated','test-014-three@example.invalid',now(),now(),'{}'),
  ('f9800000-0000-4000-8020-000000000004','authenticated','authenticated','test-014-four@example.invalid',now(),now(),'{}');
INSERT INTO public.profiles(id, role, account_status, deletion_state) VALUES
  ('f9800000-0000-4000-8020-000000000001','customer','active',NULL),
  ('f9800000-0000-4000-8020-000000000002','customer','active',NULL),
  ('f9800000-0000-4000-8020-000000000003','customer','suspended',NULL),
  ('f9800000-0000-4000-8020-000000000004','customer','active','completed');
INSERT INTO auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at)
VALUES ('f9800000-0000-4000-8021-000000000002','f9800000-0000-4000-8020-000000000002','totp','verified',now(),now());

INSERT INTO public.states(id,code,name) VALUES (997,'Y1','Test State 014');
INSERT INTO public.cities(id,state_id,name) VALUES
  ('f9800000-0000-4000-8022-000000000001',997,'Test City 014');
INSERT INTO public.events(id,owner_id,title,start_date,start_time,end_date,end_time,state_id,city_id,event_timezone,content_status)
VALUES
  ('f9800000-0000-4000-8023-000000000001','f9800000-0000-4000-8020-000000000001',
   'Suspended Event',current_date + 2,'10:00',current_date + 2,'11:00',997,
   'f9800000-0000-4000-8022-000000000001','America/New_York','suspended'),
  ('f9800000-0000-4000-8023-000000000002','f9800000-0000-4000-8020-000000000002',
   'Other Customer Event',current_date + 2,'10:00',current_date + 2,'11:00',997,
   'f9800000-0000-4000-8022-000000000001','America/New_York','draft');

SELECT pg_temp.assert_true(
  (SELECT public AND file_size_limit=716800 AND allowed_mime_types=ARRAY['image/png','image/jpeg']::text[]
   FROM storage.buckets WHERE id='event-images'),
  'event image bucket has public reads and strict size/MIME constraints'
);
SELECT pg_temp.assert_true(
  EXISTS (SELECT 1 FROM pg_catalog.pg_policies
    WHERE schemaname='storage' AND tablename='objects' AND policyname='event_images_public_read' AND cmd='SELECT'),
  'event image bucket has a read policy'
);

SELECT set_config('request.jwt.claim.sub','f9800000-0000-4000-8020-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9800000-0000-4000-8020-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.customer_session_ready(),'active customer can manage events without enrolled MFA');
SELECT set_config('test.event_id', public.save_customer_event(
  NULL,'Community Gathering','A synthetic event','Local Hall','1 Test Street','20001',
  997::smallint,'f9800000-0000-4000-8022-000000000001',
  (current_date + 10)::date,'10:00'::time,(current_date + 10)::date,'12:00'::time,
  'America/New_York','https://tickets.example.invalid/event',false,true
)::text,true);
SELECT pg_temp.assert_true(
  (SELECT owner_id=auth.uid() AND content_status='published' AND published_at IS NOT NULL
      AND sold_out=false AND ticket_url='https://tickets.example.invalid/event'
      AND event_timezone='America/New_York'
   FROM public.events WHERE id=current_setting('test.event_id')::uuid),
  'active customer can create and publish an event without a second approval'
);
SELECT pg_temp.assert_true(
  NOT EXISTS (SELECT 1 FROM public.events WHERE id='f9800000-0000-4000-8023-000000000002'),
  'customer cannot read another customer event'
);
UPDATE public.events
SET image_url = 'https://project.example.invalid/storage/v1/object/public/event-images/test/image'
WHERE id = current_setting('test.event_id')::uuid;
SELECT pg_temp.assert_true(
  (SELECT image_url LIKE '%/event-images/test/image'
   FROM public.events WHERE id=current_setting('test.event_id')::uuid),
  'customer can attach an event image to their event'
);
SELECT pg_temp.assert_true(
  public.save_customer_event(
    current_setting('test.event_id')::uuid,'Community Gathering Updated','Updated details','Updated Hall',
    '2 Test Street','20002',997::smallint,'f9800000-0000-4000-8022-000000000001',
    (current_date + 11)::date,'11:00'::time,(current_date + 11)::date,'13:00'::time,
    'America/Los_Angeles','https://tickets.example.invalid/new',true,true
  )=current_setting('test.event_id')::uuid,
  'customer can edit event details, schedule, time zone, and ticket data'
);
SELECT pg_temp.assert_true(
  (SELECT sold_out AND event_timezone='America/Los_Angeles' AND ticket_url='https://tickets.example.invalid/new'
   FROM public.events WHERE id=current_setting('test.event_id')::uuid),
  'sold-out and updated event data are saved'
);
SELECT public.save_customer_event(
  current_setting('test.event_id')::uuid,'Community Gathering Updated','Updated details','Updated Hall',
  '2 Test Street','20002',997::smallint,'f9800000-0000-4000-8022-000000000001',
  (current_date + 11)::date,'11:00'::time,(current_date + 11)::date,'13:00'::time,
  'America/Los_Angeles','https://tickets.example.invalid/new',true,false
);
SELECT pg_temp.assert_true(
  (SELECT content_status='draft' AND published_at IS NULL
   FROM public.events WHERE id=current_setting('test.event_id')::uuid),
  'customer can unpublish own event'
);
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    'f9800000-0000-4000-8023-000000000002','Attempted takeover',NULL,NULL,NULL,NULL,
    997::smallint,'f9800000-0000-4000-8022-000000000001',
    (current_date + 1)::date,'10:00'::time,(current_date + 1)::date,'11:00'::time,
    'America/New_York',NULL,false,true
  )
$q$,'42501','customer cannot edit an event owned by another user');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    NULL,'Invalid location',NULL,NULL,NULL,NULL,997::smallint,
    'f9800000-0000-4000-8022-000000000099',
    (current_date + 1)::date,'10:00'::time,(current_date + 1)::date,'11:00'::time,
    'America/New_York',NULL,false,false
  )
$q$,'22023','customer cannot save a city outside the selected state');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    NULL,'Invalid time range',NULL,NULL,NULL,NULL,997::smallint,
    'f9800000-0000-4000-8022-000000000001',
    (current_date + 1)::date,'12:00'::time,(current_date + 1)::date,'11:00'::time,
    'America/New_York',NULL,false,false
  )
$q$,'22023','end time must follow start time');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    NULL,'Invalid timezone',NULL,NULL,NULL,NULL,997::smallint,
    'f9800000-0000-4000-8022-000000000001',
    (current_date + 1)::date,'10:00'::time,(current_date + 1)::date,'11:00'::time,
    'Not/A_Timezone',NULL,false,false
  )
$q$,'22023','invalid IANA time zone rejected');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    NULL,'Unsafe ticket',NULL,NULL,NULL,NULL,997::smallint,
    'f9800000-0000-4000-8022-000000000001',
    (current_date + 1)::date,'10:00'::time,(current_date + 1)::date,'11:00'::time,
    'America/New_York','javascript:alert(1)',false,false
  )
$q$,'22023','unsafe ticket links rejected');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    NULL,'Ticket credentials',NULL,NULL,NULL,NULL,997::smallint,
    'f9800000-0000-4000-8022-000000000001',
    (current_date + 1)::date,'10:00'::time,(current_date + 1)::date,'11:00'::time,
    'America/New_York','https://user:password@tickets.example.invalid/event',false,false
  )
$q$,'22023','ticket links with embedded credentials rejected');
SELECT pg_temp.expect_error($q$
  INSERT INTO storage.objects(bucket_id,name)
  VALUES ('event-images','f9800000-0000-4000-8020-000000000001/test/image.png')
$q$,'42501','authenticated users cannot directly upload event images');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9800000-0000-4000-8020-000000000001',true);
SELECT set_config('request.jwt.claims','{"sub":"f9800000-0000-4000-8020-000000000001","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT public.save_customer_event(
  'f9800000-0000-4000-8023-000000000001','Suspended Event Updated',NULL,NULL,NULL,NULL,
  997::smallint,'f9800000-0000-4000-8022-000000000001',
  (current_date + 3)::date,'10:00'::time,(current_date + 3)::date,'11:00'::time,
  'America/New_York',NULL,false,true
);
SELECT pg_temp.assert_true(
  (SELECT content_status='suspended' FROM public.events
   WHERE id='f9800000-0000-4000-8023-000000000001'),
  'editing preserves administrator suspension'
);
SELECT pg_temp.expect_error($q$
  UPDATE public.events SET content_status='published'
  WHERE id='f9800000-0000-4000-8023-000000000001'
$q$,'42501','customer cannot unsuspend an event directly');
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9800000-0000-4000-8020-000000000002',true);
SELECT set_config('request.jwt.claims','{"sub":"f9800000-0000-4000-8020-000000000002","role":"authenticated","aal":"aal1"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'verified MFA blocks event management at aal1');
SELECT pg_temp.expect_error($q$
  SELECT public.save_customer_event(
    NULL,'MFA blocked',NULL,NULL,NULL,NULL,997::smallint,
    'f9800000-0000-4000-8022-000000000001',
    (current_date + 3)::date,'10:00'::time,(current_date + 3)::date,'11:00'::time,
    'America/New_York',NULL,false,true
  )
$q$,'42501','verified MFA customer cannot publish at aal1');
RESET ROLE;
SELECT set_config('request.jwt.claims','{"sub":"f9800000-0000-4000-8020-000000000002","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(public.customer_session_ready(),'verified MFA accepts aal2 for event management');
SELECT set_config('test.mfa_event', public.save_customer_event(
  NULL,'MFA verified event',NULL,NULL,NULL,NULL,997::smallint,
  'f9800000-0000-4000-8022-000000000001',
  (current_date + 3)::date,'10:00'::time,(current_date + 3)::date,'11:00'::time,
  'America/New_York',NULL,false,true
)::text,true);
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','f9800000-0000-4000-8020-000000000003',true);
SELECT set_config('request.jwt.claims','{"sub":"f9800000-0000-4000-8020-000000000003","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'suspended customer cannot manage events');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','f9800000-0000-4000-8020-000000000004',true);
SELECT set_config('request.jwt.claims','{"sub":"f9800000-0000-4000-8020-000000000004","role":"authenticated","aal":"aal2"}',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(NOT public.customer_session_ready(),'deleted customer cannot manage events');
RESET ROLE;

SELECT set_config('request.jwt.claims','{"role":"anon","aal":"aal1"}',true);
SET LOCAL ROLE anon;
SELECT pg_temp.assert_true(
  (SELECT count(*)=1 FROM public.events
   WHERE id=current_setting('test.mfa_event')::uuid),
  'published customer event is publicly visible without an approval step'
);
SELECT pg_temp.assert_true(
  (SELECT count(*)=0 FROM public.events
   WHERE id='f9800000-0000-4000-8023-000000000001'),
  'suspended event remains hidden from the public'
);
RESET ROLE;
ROLLBACK;
