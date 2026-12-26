\set ON_ERROR_STOP on
\pset pager off
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';
SELECT set_config('lavairan.disposable_020', 'yes', true);

DO $guard$
BEGIN
  IF current_database() <> 'postgres' OR current_user <> 'postgres'
    OR current_setting('lavairan.disposable_020', true) IS DISTINCT FROM 'yes'
    OR NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations WHERE version = '020')
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f0200000-0000-4000-8000-%') THEN
    RAISE EXCEPTION 'Run only against the isolated disposable database with migration 020 applied';
  END IF;
END
$guard$;

CREATE FUNCTION pg_temp.assert_true(p_ok boolean, p_label text)
RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  RETURN ok(p_ok, p_label);
END
$$;
CREATE FUNCTION pg_temp.expect_error(p_sql text, p_state text, p_label text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_state text;
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
    IF v_state = p_state THEN RETURN pass(p_label); END IF;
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
  EXECUTE pg_catalog.format('GRANT USAGE ON SCHEMA %I TO authenticated, service_role', v_schema);
END
$grant$;
SELECT plan(24);

SELECT pg_temp.assert_true(
  has_function_privilege('authenticated', 'public.start_complimentary_ad_conversion(uuid,uuid,text)', 'EXECUTE')
  AND has_function_privilege('authenticated', 'public.cancel_calendar_ad_subscription_immediately(uuid)', 'EXECUTE')
  AND has_function_privilege('authenticated', 'public.set_ad_auto_renewal(uuid,boolean,text,integer)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.claim_ad_renewal_charge(uuid)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.claim_ad_renewal_charge(uuid)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated',
    'public.finalize_ad_payment(uuid,text,text,text,text,integer,text,text,text,text,text)', 'EXECUTE'),
  'customer actions are authenticated and provider-only payment functions stay restricted');

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES
  ('f0200000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
    'admin-step3e@example.invalid', now(), now(), now()),
  ('f0200000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
    'customer-step3e@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES
  ('f0200000-0000-4000-8000-000000000001', 'Synthetic Step 3E administrator', 'administrator', 'active'),
  ('f0200000-0000-4000-8000-000000000002', 'Synthetic Step 3E customer', 'customer', 'active');
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f0200000-0000-4000-8001-000000000001',
  'f0200000-0000-4000-8000-000000000001', 'totp', 'verified', now(), now());
INSERT INTO public.ad_size_requirements(ad_size, width_px, height_px, updated_by)
VALUES ('small', 300, 200, 'f0200000-0000-4000-8000-000000000001')
ON CONFLICT (ad_size) DO UPDATE SET
  width_px = EXCLUDED.width_px, height_px = EXCLUDED.height_px,
  updated_at = now(), updated_by = EXCLUDED.updated_by;
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f0200000-0000-4000-8002-000000000001', product.id,
  'Step 3E fixed conversion', 30, 'fixed_days', true
FROM public.product_types product WHERE product.name = 'Advertisement';
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f0200000-0000-4000-8002-000000000002', product.id,
  'Step 3E calendar conversion', NULL, 'calendar_month', true
FROM public.product_types product WHERE product.name = 'Advertisement';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES
  ('f0200000-0000-4000-8002-000000000011',
    'f0200000-0000-4000-8002-000000000001', 2500, now() - interval '1 day'),
  ('f0200000-0000-4000-8002-000000000012',
    'f0200000-0000-4000-8002-000000000002', 3000, now() - interval '1 day');
INSERT INTO public.ad_pricing_dimensions(
  plan_id, duration_days, page, position_type, ad_size, coverage, strategy
)
VALUES
  ('f0200000-0000-4000-8002-000000000001', 30, 'homepage', 'top_banner',
    'small', 'nationwide', 'fixed'),
  ('f0200000-0000-4000-8002-000000000002', NULL, 'homepage', 'right_sidebar',
    'small', 'nationwide', 'fixed');
UPDATE public.ad_positions SET enabled = true, ad_size = 'small'
WHERE (page = 'homepage' AND position_type = 'top_banner' AND position_number = 1)
   OR (page = 'homepage' AND position_type = 'right_sidebar' AND position_number = 1);
INSERT INTO public.ad_recurring_terms(version, terms, active)
VALUES ('step3e-recurring-v1', 'Synthetic test terms; no real charge is made.', true);

CREATE TEMP TABLE step3e_ids(
  label text PRIMARY KEY,
  position_id bigint,
  plan_id uuid,
  ad_id uuid,
  grant_id uuid,
  purchase_one uuid,
  purchase_two uuid,
  subscription_id uuid,
  calendar_purchase uuid,
  renewal_purchase uuid
);
GRANT SELECT, INSERT, UPDATE ON step3e_ids TO authenticated, service_role;
INSERT INTO step3e_ids(label, position_id, plan_id)
SELECT 'fixed',
  (SELECT id FROM public.ad_positions WHERE page = 'homepage'
    AND position_type = 'top_banner' AND position_number = 1),
  'f0200000-0000-4000-8002-000000000001';
INSERT INTO step3e_ids(label, position_id, plan_id)
SELECT 'calendar',
  (SELECT id FROM public.ad_positions WHERE page = 'homepage'
    AND position_type = 'right_sidebar' AND position_number = 1),
  'f0200000-0000-4000-8002-000000000002';

SELECT set_config('request.jwt.claims',
  '{"sub":"f0200000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
UPDATE step3e_ids ids SET ad_id = public.save_customer_ad(
  NULL, 'Step 3E fixed ad', 'Synthetic conversion fixture',
  'https://example.invalid/step3e-fixed', ids.position_id, ids.plan_id,
  'nationwide', NULL, NULL, NULL
) WHERE label = 'fixed';
UPDATE step3e_ids ids SET ad_id = public.save_customer_ad(
  NULL, 'Step 3E calendar ad', 'Synthetic subscription fixture',
  'https://example.invalid/step3e-calendar', ids.position_id, ids.plan_id,
  'nationwide', NULL, NULL, NULL
) WHERE label = 'calendar';
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f0200000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
UPDATE step3e_ids ids SET grant_id = (public.admin_grant_complimentary_advertising(
  ids.ad_id, ids.position_id, now() - interval '1 minute', now() + interval '30 days',
  'Step 3E fixed conversion test'
)->>'grant_id')::uuid WHERE label = 'fixed';
UPDATE step3e_ids ids SET grant_id = (public.admin_grant_complimentary_advertising(
  ids.ad_id, ids.position_id, now() - interval '1 minute', now() + interval '30 days',
  'Step 3E calendar conversion test'
)->>'grant_id')::uuid WHERE label = 'calendar';
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f0200000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.set_customer_ad_status(ad_id, 'draft'::public.content_status)
FROM step3e_ids WHERE label = 'fixed';
SELECT pg_temp.assert_true(
  (SELECT content_status = 'draft' FROM public.advertisements
   WHERE id = (SELECT ad_id FROM step3e_ids WHERE label = 'fixed')),
  'customer can pause an active complimentary advertisement');
SELECT public.set_customer_ad_status(ad_id, 'published'::public.content_status)
FROM step3e_ids WHERE label = 'fixed';
SELECT pg_temp.assert_true(
  (SELECT content_status = 'published' FROM public.advertisements
   WHERE id = (SELECT ad_id FROM step3e_ids WHERE label = 'fixed')),
  'customer can resume an active complimentary advertisement');
UPDATE step3e_ids ids SET purchase_one = public.start_complimentary_ad_conversion(
  ids.grant_id, ids.plan_id, 'fixed'
) WHERE label = 'fixed';
SELECT pg_temp.assert_true(
  (SELECT g.status = 'active' AND NOT p.payment_verified AND NOT p.is_active
      AND r.status = 'held' AND p.source_complimentary_grant_id = g.id
   FROM step3e_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_one
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   WHERE ids.label = 'fixed'),
  'complimentary grant remains active and paid reservation stays unpaid during checkout');
SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 FROM public.ad_reservations
   WHERE purchase_id = (SELECT purchase_one FROM step3e_ids WHERE label = 'fixed')
     AND status = 'held'),
  'conversion creates exactly one held reservation');
SELECT pg_temp.assert_true(
  (SELECT public.start_complimentary_ad_conversion(grant_id, plan_id, 'fixed') = purchase_one
   FROM step3e_ids WHERE label = 'fixed')
  AND (SELECT count(*) = 1 FROM public.ad_purchases
    WHERE source_complimentary_grant_id = (SELECT grant_id FROM step3e_ids WHERE label = 'fixed')
      AND NOT payment_verified),
  'repeated conversion requests reuse the existing unpaid reservation');
SELECT pg_temp.expect_error(
  format('UPDATE public.advertisements SET ad_size = ''medium'' WHERE id = %L',
    (SELECT ad_id FROM step3e_ids WHERE label = 'fixed')),
  '42501', 'customer cannot change an active complimentary placement configuration');
RESET ROLE;

SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, owner_id, provider, operation, status, amount_cents, currency,
  invoice_number, idempotency_key, session_expires_at
)
SELECT 'a0200000-0000-4000-8000-000000000001', p.id, p.owner_id, 'helcim',
  'checkout', 'pending', p.price_cents_paid, 'CAD', 'LAV-020-DECLINE-001',
  'Step3EFixedDeclineKey0000000001', now() + interval '1 hour'
FROM step3e_ids ids JOIN public.ad_purchases p ON p.id = ids.purchase_one
WHERE ids.label = 'fixed';
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'a0200000-0000-4000-8000-000000000001', '200200001', 'DECLINED', 'purchase',
    'LAV-020-DECLINE-001',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'a0200000-0000-4000-8000-000000000001'),
    'CAD', NULL, NULL, NULL, NULL)->>'success')::boolean IS FALSE,
  'declined payment leaves the complimentary placement unconverted');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT g.status = 'active' AND r.status = 'cancelled'
   FROM step3e_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_reservations r ON r.purchase_id = ids.purchase_one
   WHERE ids.label = 'fixed'),
  'declined payment releases only its paid hold and keeps the grant active');
SET LOCAL ROLE authenticated;
UPDATE step3e_ids ids SET purchase_two = public.start_complimentary_ad_conversion(
  ids.grant_id, ids.plan_id, 'fixed'
) WHERE label = 'fixed';
SELECT pg_temp.assert_true(
  (SELECT purchase_two IS DISTINCT FROM purchase_one
      AND (SELECT count(*) = 1 FROM public.ad_reservations
        WHERE purchase_id = purchase_two AND status = 'held')
   FROM step3e_ids WHERE label = 'fixed'),
  'a confirmed decline permits a fresh single conversion reservation');
RESET ROLE;

SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, owner_id, provider, operation, status, amount_cents, currency,
  invoice_number, idempotency_key, session_expires_at
)
SELECT 'a0200000-0000-4000-8000-000000000002', p.id, p.owner_id, 'helcim',
  'checkout', 'pending', p.price_cents_paid, 'CAD', 'LAV-020-APPROVE-001',
  'Step3EFixedApproveKey000000001', now() + interval '1 hour'
FROM step3e_ids ids JOIN public.ad_purchases p ON p.id = ids.purchase_two
WHERE ids.label = 'fixed';
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'a0200000-0000-4000-8000-000000000002', '200200002', 'APPROVED', 'purchase',
    'LAV-020-APPROVE-001',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'a0200000-0000-4000-8000-000000000002'),
    'CAD', NULL, NULL, NULL, NULL)->>'success')::boolean,
  'verified provider approval atomically activates the paid conversion');
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'a0200000-0000-4000-8000-000000000002', '200200002', 'APPROVED', 'purchase',
    'LAV-020-APPROVE-001',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'a0200000-0000-4000-8000-000000000002'),
    'CAD', NULL, NULL, NULL, NULL)->>'idempotent')::boolean,
  'duplicate payment finalization is idempotent');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT g.status = 'cancelled'
      AND g.cancellation_reason = 'Converted by verified payment ' || p.id::text
      AND p.payment_verified AND p.is_active AND r.status = 'confirmed'
   FROM step3e_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_two
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   WHERE ids.label = 'fixed')
  AND (SELECT count(*) = 1 FROM public.ad_purchases
    WHERE source_complimentary_grant_id = (SELECT grant_id FROM step3e_ids WHERE label = 'fixed')
      AND payment_verified),
  'successful conversion permanently ends one grant and retains exactly one verified paid reservation');

SET LOCAL ROLE authenticated;
UPDATE step3e_ids ids SET calendar_purchase = public.start_complimentary_ad_conversion(
  ids.grant_id, ids.plan_id, 'monthly'
) WHERE label = 'calendar';
UPDATE step3e_ids ids SET subscription_id = period.subscription_id
FROM public.ad_subscription_periods period
WHERE period.purchase_id = ids.calendar_purchase AND ids.label = 'calendar';
SELECT pg_temp.assert_true(
  (SELECT g.status = 'active' AND p.payment_verified = false
      AND r.status = 'held' AND s.state = 'pending'
   FROM step3e_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_purchases p ON p.id = ids.calendar_purchase
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   WHERE ids.label = 'calendar'),
  'monthly conversion also preserves its complimentary grant before verified payment');
SELECT public.set_ad_auto_renewal(
  subscription_id, true, 'step3e-recurring-v1',
  (public.get_ad_renewal_quote(subscription_id)->>'amount_cents')::integer
)
FROM step3e_ids WHERE label = 'calendar';
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, subscription_id, owner_id, provider, operation, status,
  amount_cents, currency, invoice_number, idempotency_key, customer_ip, session_expires_at
)
SELECT 'a0200000-0000-4000-8000-000000000003', p.id, ids.subscription_id, p.owner_id,
  'helcim', 'checkout', 'pending', p.price_cents_paid, 'CAD', 'LAV-020-CALENDAR-001',
  'Step3ECalendarApproveKey000001', '192.0.2.42', now() + interval '1 hour'
FROM step3e_ids ids JOIN public.ad_purchases p ON p.id = ids.calendar_purchase
WHERE ids.label = 'calendar';
UPDATE public.ad_payment_attempts SET status = 'uncertain',
  failure_code = 'provider_result_uncertain', updated_at = clock_timestamp()
WHERE id = 'a0200000-0000-4000-8000-000000000003';
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 FROM public.admin_customer_payment_reconciliation
   WHERE payment_attempt_id = 'a0200000-0000-4000-8000-000000000003'
     AND flag_type = 'uncertain'),
  'an uncertain provider result creates one administrator reconciliation flag');
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(
  public.start_complimentary_ad_conversion(
    (SELECT grant_id FROM step3e_ids WHERE label = 'calendar'),
    (SELECT plan_id FROM step3e_ids WHERE label = 'calendar'), 'monthly')
    = (SELECT calendar_purchase FROM step3e_ids WHERE label = 'calendar')
  AND (SELECT count(*) = 1 FROM public.ad_purchases
    WHERE source_complimentary_grant_id =
      (SELECT grant_id FROM step3e_ids WHERE label = 'calendar')),
  'uncertain payment blocks a new checkout and reuses its single held reservation');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'a0200000-0000-4000-8000-000000000003', '200200003', 'APPROVED', 'purchase',
    'LAV-020-CALENDAR-001',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'a0200000-0000-4000-8000-000000000003'),
    'CAD', 'mock-token-020', 'mock-customer-020', 'VISA', '4321')->>'success')::boolean,
  'verified monthly conversion activates without a live provider request');
UPDATE step3e_ids ids SET renewal_purchase = public.reserve_calendar_ad_renewal(ids.subscription_id)
WHERE ids.label = 'calendar';
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT public.set_ad_auto_renewal(subscription_id, false, NULL, NULL)
FROM step3e_ids WHERE label = 'calendar';
SELECT pg_temp.assert_true(
  (SELECT s.state = 'active' AND NOT s.auto_renew AND s.paid_through = p.expires_at
      AND p.payment_verified AND p.is_active AND current_reservation.status = 'confirmed'
      AND NOT next_purchase.payment_verified AND NOT next_purchase.is_active
      AND next_reservation.status = 'cancelled'
   FROM step3e_ids ids
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   JOIN public.ad_purchases p ON p.id = ids.calendar_purchase
   JOIN public.ad_reservations current_reservation ON current_reservation.purchase_id = p.id
   JOIN public.ad_purchases next_purchase ON next_purchase.id = ids.renewal_purchase
   JOIN public.ad_reservations next_reservation ON next_reservation.purchase_id = next_purchase.id
   WHERE ids.label = 'calendar'),
  'stopping automatic renewal retains the paid period and releases its unpaid renewal hold');
SELECT pg_temp.assert_true(
  (public.cancel_calendar_ad_subscription_immediately(
    (SELECT subscription_id FROM step3e_ids WHERE label = 'calendar'))->>'refund_issued')::boolean IS FALSE,
  'immediate cancellation does not issue a refund');
SELECT pg_temp.assert_true(
  (SELECT s.state = 'cancelled' AND p.payment_verified AND NOT p.is_active
   FROM step3e_ids ids
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   JOIN public.ad_purchases p ON p.id = ids.calendar_purchase
   WHERE ids.label = 'calendar'),
  'immediate cancellation ends the subscription and display while retaining verified payment history');
SELECT pg_temp.assert_true(
  (SELECT r.status = 'cancelled'
   FROM step3e_ids ids
   JOIN public.ad_reservations r ON r.purchase_id = ids.calendar_purchase
   WHERE ids.label = 'calendar'),
  'immediate cancellation releases the current reservation');
SELECT pg_temp.assert_true(
  (SELECT a.content_status = 'draft'
   FROM step3e_ids ids JOIN public.advertisements a ON a.id = ids.ad_id
   WHERE ids.label = 'calendar'),
  'immediate cancellation unpublishes the customer advertisement');
SELECT pg_temp.assert_true(
  (public.cancel_calendar_ad_subscription_immediately(
    (SELECT subscription_id FROM step3e_ids WHERE label = 'calendar'))->>'already_cancelled')::boolean,
  'repeated immediate cancellation is idempotent');
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f0200000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT public.admin_suspend_customer_content(
  'advertisement', (SELECT ad_id FROM step3e_ids WHERE label = 'calendar'),
  'Step 3E administrator suspension test'
);
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT pg_temp.expect_error(
  format('SELECT public.set_customer_ad_status(%L::uuid, ''published''::public.content_status)',
    (SELECT ad_id FROM step3e_ids WHERE label = 'calendar')),
  '42501', 'customer cannot resume an administrator-suspended advertisement');
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
