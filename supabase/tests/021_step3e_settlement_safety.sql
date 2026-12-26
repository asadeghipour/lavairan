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
    OR EXISTS (SELECT 1 FROM auth.users WHERE id::text LIKE 'f0210000-0000-4000-8000-%') THEN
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
SELECT plan(16);

INSERT INTO auth.users(id, aud, role, email, created_at, updated_at, email_confirmed_at)
VALUES
  ('f0210000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
    'admin-step3e-settlement@example.invalid', now(), now(), now()),
  ('f0210000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
    'customer-step3e-settlement@example.invalid', now(), now(), now()),
  ('f0210000-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
    'other-step3e-settlement@example.invalid', now(), now(), now());
INSERT INTO public.profiles(id, full_name, role, account_status)
VALUES
  ('f0210000-0000-4000-8000-000000000001', 'Settlement administrator', 'administrator', 'active'),
  ('f0210000-0000-4000-8000-000000000002', 'Settlement customer', 'customer', 'active'),
  ('f0210000-0000-4000-8000-000000000003', 'Other active customer', 'customer', 'active');
INSERT INTO auth.mfa_factors(id, user_id, factor_type, status, created_at, updated_at)
VALUES ('f0210000-0000-4000-8001-000000000001',
  'f0210000-0000-4000-8000-000000000001', 'totp', 'verified', now(), now());
INSERT INTO public.ad_size_requirements(ad_size, width_px, height_px, updated_by)
VALUES ('small', 300, 200, 'f0210000-0000-4000-8000-000000000001')
ON CONFLICT (ad_size) DO UPDATE SET
  width_px = EXCLUDED.width_px, height_px = EXCLUDED.height_px,
  updated_at = now(), updated_by = EXCLUDED.updated_by;

INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f0210000-0000-4000-8002-000000000001', product.id,
  'Step 3E settlement calendar', NULL, 'calendar_month', true
FROM public.product_types product WHERE product.name = 'Advertisement';
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f0210000-0000-4000-8002-000000000002', product.id,
  'Step 3E settlement fixed', 30, 'fixed_days', true
FROM public.product_types product WHERE product.name = 'Advertisement';
INSERT INTO public.pricing_plans(id, product_type_id, name, billing_period, billing_model, is_purchasable)
SELECT 'f0210000-0000-4000-8002-000000000003', product.id,
  'Step 3E settlement left calendar', NULL, 'calendar_month', true
FROM public.product_types product WHERE product.name = 'Advertisement';
INSERT INTO public.pricing(id, plan_id, price_cents, valid_from)
VALUES
  ('f0210000-0000-4000-8002-000000000011',
    'f0210000-0000-4000-8002-000000000001', 3000, now() - interval '1 day'),
  ('f0210000-0000-4000-8002-000000000012',
    'f0210000-0000-4000-8002-000000000002', 2500, now() - interval '1 day'),
  ('f0210000-0000-4000-8002-000000000013',
    'f0210000-0000-4000-8002-000000000003', 3000, now() - interval '1 day');
INSERT INTO public.ad_pricing_dimensions(
  plan_id, duration_days, page, position_type, ad_size, coverage, strategy
)
VALUES
  ('f0210000-0000-4000-8002-000000000001', NULL, 'homepage', 'right_sidebar',
    'small', 'nationwide', 'fixed'),
  ('f0210000-0000-4000-8002-000000000003', NULL, 'homepage', 'left_sidebar',
    'small', 'nationwide', 'fixed'),
  ('f0210000-0000-4000-8002-000000000002', 30, 'homepage', 'top_banner',
    'small', 'nationwide', 'fixed');
INSERT INTO public.ad_annual_discount(singleton, discount_basis_points)
VALUES (true, 500)
ON CONFLICT (singleton) DO UPDATE SET discount_basis_points = EXCLUDED.discount_basis_points;
UPDATE public.ad_positions SET enabled = false
WHERE page = 'homepage' AND position_type IN ('right_sidebar', 'left_sidebar', 'top_banner');
UPDATE public.ad_positions SET enabled = true, ad_size = 'small'
WHERE page = 'homepage' AND position_number = 1
  AND position_type IN ('right_sidebar', 'left_sidebar', 'top_banner');
INSERT INTO public.ad_recurring_terms(version, terms, active)
VALUES ('step3e-settlement-v1', 'Synthetic recurring test terms; no live payment is made.', true);

CREATE TEMP TABLE settlement_ids(
  label text PRIMARY KEY,
  position_id bigint,
  plan_id uuid,
  ad_id uuid,
  grant_id uuid,
  purchase_id uuid,
  subscription_id uuid,
  attempt_id uuid
);
GRANT SELECT, INSERT, UPDATE ON settlement_ids TO authenticated, service_role;
INSERT INTO settlement_ids(label, position_id)
SELECT 'annual',
  (SELECT id FROM public.ad_positions WHERE page = 'homepage'
    AND position_type = 'right_sidebar' AND position_number = 1);
UPDATE settlement_ids SET plan_id = 'f0210000-0000-4000-8002-000000000001'
WHERE label = 'annual';
INSERT INTO settlement_ids(label, position_id)
SELECT 'competitor',
  (SELECT id FROM public.ad_positions WHERE page = 'homepage'
    AND position_type = 'right_sidebar' AND position_number = 1);
UPDATE settlement_ids SET plan_id = 'f0210000-0000-4000-8002-000000000001'
WHERE label = 'competitor';
INSERT INTO settlement_ids(label, position_id)
SELECT 'cancel', (SELECT id FROM public.ad_positions WHERE page = 'homepage'
  AND position_type = 'left_sidebar' AND position_number = 1);
UPDATE settlement_ids SET plan_id = 'f0210000-0000-4000-8002-000000000003'
WHERE label = 'cancel';
INSERT INTO settlement_ids(label, position_id)
SELECT 'suspend', (SELECT id FROM public.ad_positions WHERE page = 'homepage'
  AND position_type = 'top_banner' AND position_number = 1);
UPDATE settlement_ids SET plan_id = 'f0210000-0000-4000-8002-000000000002'
WHERE label = 'suspend';

SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
UPDATE settlement_ids ids SET ad_id = public.save_customer_ad(
  NULL, 'Annual conversion', 'Synthetic annual conversion fixture',
  'https://example.invalid/annual-conversion', ids.position_id,
  ids.plan_id, 'nationwide', NULL, NULL, NULL
) WHERE label = 'annual';
UPDATE settlement_ids ids SET ad_id = public.save_customer_ad(
  NULL, 'Cancellation during checkout', 'Synthetic cancellation fixture',
  'https://example.invalid/cancel-in-flight', ids.position_id,
  ids.plan_id, 'nationwide', NULL, NULL, NULL
) WHERE label = 'cancel';
UPDATE settlement_ids ids SET ad_id = public.save_customer_ad(
  NULL, 'Suspension during checkout', 'Synthetic suspension fixture',
  'https://example.invalid/suspend-in-flight', ids.position_id,
  ids.plan_id, 'nationwide', NULL, NULL, NULL
) WHERE label = 'suspend';
RESET ROLE;
SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
UPDATE settlement_ids ids SET ad_id = public.save_customer_ad(
  NULL, 'Competing placement', 'Synthetic capacity competitor fixture',
  'https://example.invalid/competing-placement', ids.position_id,
  ids.plan_id, 'nationwide', NULL, NULL, NULL
) WHERE label = 'competitor';
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
UPDATE settlement_ids ids SET grant_id = (public.admin_grant_complimentary_advertising(
  ids.ad_id, ids.position_id, now() - interval '1 minute', now() + interval '30 days',
  'Step 3E annual conversion test'
)->>'grant_id')::uuid WHERE label = 'annual';
UPDATE settlement_ids ids SET grant_id = (public.admin_grant_complimentary_advertising(
  ids.ad_id, ids.position_id, now() - interval '1 minute', now() + interval '30 days',
  'Step 3E cancellation in-flight test'
)->>'grant_id')::uuid WHERE label = 'cancel';
UPDATE settlement_ids ids SET grant_id = (public.admin_grant_complimentary_advertising(
  ids.ad_id, ids.position_id, now() - interval '1 minute', now() + interval '30 days',
  'Step 3E suspension in-flight test'
)->>'grant_id')::uuid WHERE label = 'suspend';
RESET ROLE;

SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
UPDATE settlement_ids ids SET purchase_id = public.start_complimentary_ad_conversion(
  ids.grant_id, ids.plan_id, 'annual'
) WHERE label = 'annual';
UPDATE settlement_ids ids SET subscription_id = period.subscription_id
FROM public.ad_subscription_periods period
WHERE period.purchase_id = ids.purchase_id AND ids.label = 'annual';
SELECT pg_temp.assert_true(
  (SELECT g.status = 'active' AND NOT p.payment_verified AND r.status = 'held'
      AND s.cadence = 'annual' AND r.period_kind = 'annual'
      AND period.discount_basis_points = 500 AND r.price_cents = p.price_cents_paid
   FROM settlement_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_id
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   JOIN public.ad_subscription_periods period ON period.purchase_id = p.id
   WHERE ids.label = 'annual'),
  'annual conversion snapshots the configured discount and keeps the complimentary grant through checkout');
SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
SELECT pg_temp.expect_error(
  format('SELECT public.start_calendar_ad_subscription(%L::uuid, %L::uuid, ''right_sidebar'', ''monthly'')',
    (SELECT ad_id FROM settlement_ids WHERE label = 'competitor'),
    (SELECT plan_id FROM settlement_ids WHERE label = 'competitor')),
  'P0003', 'an active grant and matching conversion hold block a competing reservation');
SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SELECT pg_temp.assert_true(
  (SELECT count(*) = 1 FROM (
    SELECT g.position_id, g.lane, g.category_id
    FROM settlement_ids ids JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
    WHERE ids.label = 'annual'
    UNION
    SELECT r.position_id, r.lane, r.category_id
    FROM settlement_ids ids JOIN public.ad_reservations r ON r.purchase_id = ids.purchase_id
    WHERE ids.label = 'annual' AND r.status = 'held'
  ) occupancy),
  'complimentary grant and conversion hold occupy one logical inventory lane');

SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
SELECT public.set_ad_auto_renewal(
  subscription_id, true, 'step3e-settlement-v1',
  (public.get_ad_renewal_quote(subscription_id)->>'amount_cents')::integer
)
FROM settlement_ids WHERE label = 'annual';
UPDATE settlement_ids SET attempt_id = 'f0210000-0000-4000-8003-000000000001'
WHERE label = 'annual';
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, subscription_id, owner_id, provider, operation, status,
  amount_cents, currency, invoice_number, idempotency_key, customer_ip, session_expires_at
)
SELECT ids.attempt_id, p.id, ids.subscription_id, p.owner_id, 'helcim', 'checkout',
  'pending', p.price_cents_paid, 'CAD', 'LAV-021-ANNUAL-APPROVAL',
  'Step3EAnnualMockIdempotency0001', '192.0.2.61', now() + interval '1 hour'
FROM settlement_ids ids JOIN public.ad_purchases p ON p.id = ids.purchase_id
WHERE ids.label = 'annual';
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'f0210000-0000-4000-8003-000000000001', '210210001', 'APPROVED', 'purchase',
    'LAV-021-ANNUAL-APPROVAL',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'f0210000-0000-4000-8003-000000000001'),
    'CAD', 'mock-annual-token', 'mock-annual-customer', 'VISA', '2061')->>'success')::boolean,
  'mock verified annual payment finalizes the conversion');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT g.status = 'cancelled' AND p.payment_verified AND p.is_active
      AND r.status = 'confirmed' AND s.state = 'active'
      AND NOT EXISTS (SELECT 1 FROM public.complimentary_ad_grants live
        WHERE live.position_id = g.position_id AND live.lane = g.lane
          AND live.category_id IS NOT DISTINCT FROM g.category_id AND live.status = 'active')
   FROM settlement_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_id
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   WHERE ids.label = 'annual'),
  'verified annual payment leaves one confirmed paid occupant and permanently ends its complimentary grant');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
SELECT pg_temp.expect_error(
  format('SELECT public.start_calendar_ad_subscription(%L::uuid, %L::uuid, ''right_sidebar'', ''monthly'')',
    (SELECT ad_id FROM settlement_ids WHERE label = 'competitor'),
    (SELECT plan_id FROM settlement_ids WHERE label = 'competitor')),
  'P0003', 'the paid annual reservation continues to block competing inventory');

SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
UPDATE settlement_ids ids SET purchase_id = public.start_complimentary_ad_conversion(
  ids.grant_id, ids.plan_id, 'monthly'
) WHERE label = 'cancel';
UPDATE settlement_ids ids SET subscription_id = period.subscription_id
FROM public.ad_subscription_periods period
WHERE period.purchase_id = ids.purchase_id AND ids.label = 'cancel';
UPDATE settlement_ids SET attempt_id = 'f0210000-0000-4000-8003-000000000002'
WHERE label = 'cancel';
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, subscription_id, owner_id, provider, operation, status,
  amount_cents, currency, invoice_number, idempotency_key, customer_ip, session_expires_at
)
SELECT ids.attempt_id, p.id, ids.subscription_id, p.owner_id, 'helcim', 'checkout',
  'processing', p.price_cents_paid, 'CAD', 'LAV-021-CANCEL-IN-FLIGHT',
  'Step3ECancelMockIdempotency0001', '192.0.2.62', now() + interval '1 hour'
FROM settlement_ids ids JOIN public.ad_purchases p ON p.id = ids.purchase_id
WHERE ids.label = 'cancel';
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(
  (public.cancel_calendar_ad_subscription_immediately(
    (SELECT subscription_id FROM settlement_ids WHERE label = 'cancel'))->>'success')::boolean,
  'customer can cancel the subscription while its checkout is processing');
SELECT pg_temp.assert_true(
  (SELECT s.state = 'cancelled' AND NOT p.is_active AND NOT p.payment_verified
      AND r.status = 'cancelled'
   FROM settlement_ids ids
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_id
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   WHERE ids.label = 'cancel'),
  'in-flight cancellation ends the subscription, deactivates the unpaid purchase, and releases its hold');
SELECT pg_temp.assert_true(
  (SELECT g.status = 'active' AND a.content_status = 'published'
   FROM settlement_ids ids
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.advertisements a ON a.id = ids.ad_id
   WHERE ids.label = 'cancel'),
  'in-flight cancellation preserves the still-active complimentary placement');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'f0210000-0000-4000-8003-000000000002', '210210002', 'APPROVED', 'purchase',
    'LAV-021-CANCEL-IN-FLIGHT',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'f0210000-0000-4000-8003-000000000002'),
    'CAD', NULL, NULL, NULL, NULL)->>'status') = 'reconciliation_required',
  'late verified payment after customer cancellation is sent to reconciliation');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT s.state = 'cancelled' AND NOT p.payment_verified AND NOT p.is_active
      AND r.status = 'cancelled' AND a.content_status = 'published'
   FROM settlement_ids ids
   JOIN public.ad_subscriptions s ON s.id = ids.subscription_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_id
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   JOIN public.advertisements a ON a.id = ids.ad_id
   WHERE ids.label = 'cancel'),
  'late settlement leaves paid access cancelled while preserving the grant-backed placement');
SELECT pg_temp.assert_true(
  (SELECT g.status = 'active'
   FROM settlement_ids ids JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   WHERE ids.label = 'cancel'),
  'late settlement does not consume the still-valid complimentary grant');
SELECT pg_temp.assert_true(
  (SELECT attempt.status = 'reconciliation_required'
      AND EXISTS (SELECT 1 FROM public.ad_payment_reconciliation recon
        WHERE recon.purchase_id = p.id)
      AND EXISTS (SELECT 1 FROM public.admin_customer_payment_reconciliation flag
        WHERE flag.payment_attempt_id = attempt.id AND flag.resolved_at IS NULL)
   FROM settlement_ids ids
   JOIN public.ad_purchases p ON p.id = ids.purchase_id
   JOIN public.ad_payment_attempts attempt ON attempt.id = ids.attempt_id
   WHERE ids.label = 'cancel'),
  'late settlement after cancellation creates payment and administrator reconciliation records');

SET LOCAL ROLE authenticated;
UPDATE settlement_ids ids SET purchase_id = public.start_complimentary_ad_conversion(
  ids.grant_id, ids.plan_id, 'fixed'
) WHERE label = 'suspend';
UPDATE settlement_ids SET attempt_id = 'f0210000-0000-4000-8003-000000000003'
WHERE label = 'suspend';
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO public.ad_payment_attempts(
  id, purchase_id, owner_id, provider, operation, status, amount_cents,
  currency, invoice_number, idempotency_key, session_expires_at
)
SELECT ids.attempt_id, p.id, p.owner_id, 'helcim', 'checkout', 'pending',
  p.price_cents_paid, 'CAD', 'LAV-021-ADMIN-SUSPENSION',
  'Step3EAdminMockIdempotency00001', now() + interval '1 hour'
FROM settlement_ids ids JOIN public.ad_purchases p ON p.id = ids.purchase_id
WHERE ids.label = 'suspend';
RESET ROLE;
SELECT set_config('request.jwt.claims',
  '{"sub":"f0210000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.assert_true(
  (public.admin_suspend_customer_content(
    'advertisement', (SELECT ad_id FROM settlement_ids WHERE label = 'suspend'),
    'Step 3E payment-in-flight suspension test')->>'success')::boolean,
  'administrator can suspend the advertisement while checkout is pending');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.assert_true(
  (public.finalize_ad_payment(
    'f0210000-0000-4000-8003-000000000003', '210210003', 'APPROVED', 'purchase',
    'LAV-021-ADMIN-SUSPENSION',
    (SELECT amount_cents FROM public.ad_payment_attempts
      WHERE id = 'f0210000-0000-4000-8003-000000000003'),
    'CAD', NULL, NULL, NULL, NULL)->>'status') = 'reconciliation_required',
  'late verified payment after administrator suspension is sent to reconciliation');
RESET ROLE;
SELECT pg_temp.assert_true(
  (SELECT a.content_status = 'suspended' AND NOT p.payment_verified AND NOT p.is_active
      AND r.status = 'expired' AND g.status = 'cancelled'
      AND attempt.status = 'reconciliation_required'
      AND EXISTS (SELECT 1 FROM public.ad_payment_reconciliation recon
        WHERE recon.purchase_id = p.id)
      AND EXISTS (SELECT 1 FROM public.admin_customer_payment_reconciliation flag
        WHERE flag.payment_attempt_id = attempt.id AND flag.resolved_at IS NULL)
   FROM settlement_ids ids
   JOIN public.advertisements a ON a.id = ids.ad_id
   JOIN public.ad_purchases p ON p.id = ids.purchase_id
   JOIN public.ad_reservations r ON r.purchase_id = p.id
   JOIN public.complimentary_ad_grants g ON g.id = ids.grant_id
   JOIN public.ad_payment_attempts attempt ON attempt.id = ids.attempt_id
   WHERE ids.label = 'suspend'),
  'late settlement cannot reactivate suspended content and remains flagged for administrator reconciliation');

SELECT * FROM finish();
ROLLBACK;
