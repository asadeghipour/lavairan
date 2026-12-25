\set ON_ERROR_STOP on
\pset pager off
BEGIN;

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR current_setting('lavairan.disposable_016', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '016')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f0160000-0000-4000-8000-%') THEN
    RAISE EXCEPTION 'Run only against the isolated disposable database with migration 016 applied';
  END IF;
END
$guard$;

CREATE FUNCTION pg_temp.assert_true(p_ok boolean, p_label text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_ok IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FAIL: %', p_label;
  END IF;
  RAISE NOTICE 'PASS: %', p_label;
END
$$;
CREATE FUNCTION pg_temp.expect_error(p_sql text, p_state text, p_label text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  v_state text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
    IF v_state = p_state THEN
      RAISE NOTICE 'PASS: %', p_label;
      RETURN;
    END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'FAIL: % (expected %)', p_label, p_state;
END
$$;
DO $grant$
DECLARE
  v_schema name;
BEGIN
  SELECT nspname INTO STRICT v_schema
  FROM pg_catalog.pg_namespace WHERE oid = pg_catalog.pg_my_temp_schema();
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO anon, authenticated, service_role', v_schema);
END
$grant$;

SELECT pg_temp.assert_true(
  (SELECT bool_and(relrowsecurity) FROM pg_catalog.pg_class
    WHERE oid IN ('public.ad_payment_attempts'::regclass,
      'public.ad_payment_methods'::regclass, 'public.ad_payment_webhook_events'::regclass))
  AND NOT has_table_privilege('anon', 'public.ad_payment_attempts', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.ad_payment_attempts', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.ad_payment_methods', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.ad_payment_webhook_events', 'SELECT')
  AND has_table_privilege('service_role', 'public.ad_payment_attempts', 'SELECT')
  AND has_table_privilege('service_role', 'public.ad_payment_methods', 'INSERT,UPDATE'),
  'payment data uses RLS and service-role-only table access');

SELECT pg_temp.assert_true(
  has_function_privilege('service_role',
    'public.finalize_ad_payment(uuid,text,text,text,text,integer,text,text,text,text,text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated',
    'public.finalize_ad_payment(uuid,text,text,text,text,integer,text,text,text,text,text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.get_due_ad_renewals()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.get_due_ad_renewals()', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.stop_ad_auto_renewal(uuid)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.stop_ad_auto_renewal(uuid)', 'EXECUTE')
  AND has_function_privilege('authenticated', 'public.get_customer_payment_history()', 'EXECUTE')
  AND NOT has_function_privilege('service_role', 'public.get_customer_payment_history()', 'EXECUTE'),
  'payment finalization and renewal functions have least-privilege grants');

SELECT pg_temp.expect_error(
  'SELECT public.finalize_ad_payment(NULL::uuid, NULL::text, NULL::text, NULL::text,
    NULL::text, NULL::integer, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text)',
  '22023', 'missing provider status cannot be treated as an approved payment');
SELECT pg_temp.expect_error(
  'SELECT public.finalize_ad_payment(NULL::uuid, ''not-a-transaction''::text, ''APPROVED''::text,
    ''purchase''::text, ''invoice''::text, 100::integer, ''CAD''::text,
    NULL::text, NULL::text, NULL::text, NULL::text)',
  '22023', 'malformed transaction identity is rejected');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 0 FROM public.get_due_ad_renewals()),
  'renewal queue evaluates cleanly without creating charges or reservations');

SELECT set_config('request.jwt.claims', '{"role":"authenticated"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  'SELECT * FROM public.ad_payment_attempts',
  '42501', 'customers cannot read server-only payment attempts');
SELECT pg_temp.expect_error(
  'SELECT * FROM public.ad_payment_methods',
  '42501', 'customers cannot read provider card tokens');
SELECT pg_temp.expect_error(
  'SELECT * FROM public.ad_payment_webhook_events',
  '42501', 'customers cannot read webhook records');
SELECT pg_temp.expect_error(
  'SELECT public.get_customer_payment_history()',
  '42501', 'payment history requires an authenticated active customer');
SELECT pg_temp.expect_error(
  'SELECT public.get_due_ad_renewals()',
  '42501', 'customers cannot enumerate recurring renewals');
RESET ROLE;

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES ('f0160000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
  'helcim-fixture@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES ('f0160000-0000-4000-8000-000000000001', 'Synthetic Helcim Customer', 'customer', 'active');
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f0160000-0000-4000-8001-000000000001',
  'f0160000-0000-4000-8000-000000000001', 'totp', 'verified', now(), now());
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f0160000-0000-4000-8000-000000000101', product.id,
  'Synthetic Helcim fixed placement', 30, 'fixed_days', true
FROM public.product_types product WHERE product.name = 'Advertisement';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES ('f0160000-0000-4000-8000-000000000102',
  'f0160000-0000-4000-8000-000000000101', 2500, now() - interval '1 day');
INSERT INTO public.ad_pricing_dimensions(plan_id, duration_days, page, position_type,
  ad_size, coverage, strategy)
VALUES ('f0160000-0000-4000-8000-000000000101', 30, 'directory',
  'right_sidebar', 'small', 'nationwide', 'fixed');
UPDATE public.ad_positions SET ad_size = 'small', enabled = true
WHERE page = 'directory' AND position_type = 'right_sidebar'
  AND position_number IN (1, 2) AND coverage = 'nationwide';
CREATE TEMP TABLE helcim_fixture(
  label text PRIMARY KEY,
  ad_id uuid,
  purchase_id uuid,
  reservation_id uuid,
  owner_id uuid,
  amount_cents integer
);
GRANT SELECT, INSERT, UPDATE ON helcim_fixture TO authenticated, service_role;
CREATE TEMP TABLE helcim_finalize_results(label text PRIMARY KEY, result jsonb);
GRANT SELECT, INSERT ON helcim_finalize_results TO service_role;

SELECT set_config('request.jwt.claims',
  '{"sub":"f0160000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
INSERT INTO helcim_fixture(label, ad_id)
VALUES ('fixed-placement', public.save_customer_ad(
  NULL, 'Synthetic paid advertisement', 'Mock-only payment fixture',
  'https://example.invalid/synthetic-ad',
  (SELECT id FROM public.ad_positions WHERE page = 'directory'
    AND position_type = 'right_sidebar' AND position_number = 1 AND coverage = 'nationwide'),
  'f0160000-0000-4000-8000-000000000101', 'nationwide', NULL, NULL, NULL
));
INSERT INTO helcim_fixture(label, ad_id)
VALUES ('declined', public.save_customer_ad(
  NULL, 'Synthetic declined advertisement', 'Mock-only declined payment fixture',
  'https://example.invalid/synthetic-declined-ad',
  (SELECT id FROM public.ad_positions WHERE page = 'directory'
    AND position_type = 'right_sidebar' AND position_number = 2 AND coverage = 'nationwide'),
  'f0160000-0000-4000-8000-000000000101', 'nationwide', NULL, NULL, NULL
));
UPDATE helcim_fixture SET reservation_id = public.reserve_ad_position(
  ad_id, 'f0160000-0000-4000-8000-000000000101', 'right_sidebar'
) WHERE label IN ('fixed-placement', 'declined');
RESET ROLE;

UPDATE helcim_fixture fixture SET purchase_id = reservation.purchase_id
FROM public.ad_reservations reservation WHERE reservation.id = fixture.reservation_id;
UPDATE helcim_fixture fixture SET owner_id = purchase.owner_id,
  amount_cents = purchase.price_cents_paid
FROM public.ad_purchases purchase WHERE purchase.id = fixture.purchase_id;
SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, owner_id, provider, operation, status, amount_cents,
  currency, invoice_number, idempotency_key, checkout_token, secret_token
)
SELECT 'a0160000-0000-4000-8000-000000000001', purchase_id, owner_id, 'helcim',
  'checkout', 'pending', amount_cents, 'CAD', 'LAV-016-SYNTHETIC-001',
  '016PaymentSyntheticKey0000000001', 'mock-checkout-token', 'mock-secret-token'
FROM helcim_fixture WHERE label = 'fixed-placement';
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, owner_id, provider, operation, status, amount_cents,
  currency, invoice_number, idempotency_key, checkout_token, secret_token
)
SELECT 'a0160000-0000-4000-8000-000000000002', purchase_id, owner_id, 'helcim',
  'checkout', 'pending', amount_cents, 'CAD', 'LAV-016-SYNTHETIC-002',
  '016PaymentSyntheticKey0000000002', 'mock-declined-checkout', 'mock-declined-secret'
FROM helcim_fixture WHERE label = 'declined';
INSERT INTO helcim_finalize_results(label, result)
VALUES ('first', public.finalize_ad_payment(
    'a0160000-0000-4000-8000-000000000001', '160016001', 'APPROVED', 'purchase',
    'LAV-016-SYNTHETIC-001',
    (SELECT amount_cents FROM helcim_fixture WHERE label = 'fixed-placement'),
    'CAD', NULL, NULL, 'VISA', '1111'
  ));
INSERT INTO helcim_finalize_results(label, result)
VALUES ('duplicate', public.finalize_ad_payment(
    'a0160000-0000-4000-8000-000000000001', '160016001', 'APPROVED', 'purchase',
    'LAV-016-SYNTHETIC-001',
    (SELECT amount_cents FROM helcim_fixture WHERE label = 'fixed-placement'),
    'CAD', NULL, NULL, 'VISA', '1111'
  ));
INSERT INTO helcim_finalize_results(label, result)
VALUES ('declined', public.finalize_ad_payment(
    'a0160000-0000-4000-8000-000000000002', '160016002', 'DECLINED', 'purchase',
    'LAV-016-SYNTHETIC-002',
    (SELECT amount_cents FROM helcim_fixture WHERE label = 'declined'),
    'CAD', NULL, NULL, NULL, NULL
  ));
SELECT pg_temp.assert_true(
  (SELECT (result->>'success')::boolean FROM helcim_finalize_results WHERE label = 'first'),
  'verified provider transaction activates only the reserved paid placement');
RESET ROLE;

SELECT pg_temp.assert_true(
  (SELECT attempt.status = 'approved' AND attempt.provider_transaction_id = '160016001'
      AND attempt.checkout_token IS NULL AND attempt.secret_token IS NULL
      AND purchase.payment_verified AND purchase.is_active AND reservation.status = 'confirmed'
   FROM public.ad_payment_attempts attempt
   JOIN public.ad_purchases purchase ON purchase.id = attempt.purchase_id
   JOIN public.ad_reservations reservation ON reservation.purchase_id = purchase.id
   WHERE attempt.id = 'a0160000-0000-4000-8000-000000000001'),
  'finalization clears checkout secrets and preserves the verified reservation');
SELECT pg_temp.assert_true(
  (SELECT (result->>'idempotent')::boolean
   FROM helcim_finalize_results WHERE label = 'duplicate'),
  'duplicate provider delivery is idempotent');
SELECT pg_temp.assert_true(
  (SELECT (result->>'success')::boolean IS FALSE FROM helcim_finalize_results WHERE label = 'declined')
  AND (SELECT attempt.status = 'declined' AND attempt.checkout_token IS NULL
      AND attempt.secret_token IS NULL AND NOT purchase.payment_verified AND NOT purchase.is_active
      AND reservation.status = 'cancelled'
   FROM public.ad_payment_attempts attempt
   JOIN public.ad_purchases purchase ON purchase.id = attempt.purchase_id
   JOIN public.ad_reservations reservation ON reservation.purchase_id = purchase.id
   WHERE attempt.id = 'a0160000-0000-4000-8000-000000000002'),
  'declined provider transaction clears secrets and leaves the advertisement inactive');

SELECT pg_temp.assert_true(
  NOT EXISTS (SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name IN ('ad_payment_attempts', 'ad_payment_methods')
      AND column_name IN ('card_number', 'cvv', 'security_code')),
  'schema does not contain payment card numbers or security codes');

ROLLBACK;
