BEGIN;

CREATE TABLE public.ad_payment_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  purchase_id uuid NOT NULL UNIQUE REFERENCES public.ad_purchases(id) ON DELETE RESTRICT,
  subscription_id uuid REFERENCES public.ad_subscriptions(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  provider text NOT NULL,
  operation text NOT NULL CHECK (operation IN ('checkout', 'renewal')),
  status text NOT NULL CHECK (status IN (
    'initializing', 'pending', 'processing', 'approved', 'declined',
    'cancelled', 'expired', 'uncertain', 'reconciliation_required', 'failed'
  )),
  amount_cents integer NOT NULL CHECK (amount_cents > 0),
  currency text NOT NULL CHECK (currency IN ('CAD', 'USD')),
  invoice_number text NOT NULL UNIQUE,
  idempotency_key text NOT NULL UNIQUE
    CHECK (idempotency_key ~ '^[A-Za-z0-9_-]{25,36}$'),
  customer_ip inet,
  checkout_token text,
  secret_token text,
  session_expires_at timestamptz,
  provider_transaction_id text UNIQUE,
  provider_status text,
  card_brand text,
  card_last_four text CHECK (card_last_four IS NULL OR card_last_four ~ '^[0-9]{4}$'),
  failure_code text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  completed_at timestamptz,
  CHECK (secret_token IS NULL OR operation = 'checkout')
);

CREATE INDEX ad_payment_attempts_owner_history_idx
  ON public.ad_payment_attempts(owner_id, created_at DESC);
CREATE INDEX ad_payment_attempts_renewal_idx
  ON public.ad_payment_attempts(status, operation, created_at)
  WHERE operation = 'renewal';

CREATE TABLE public.ad_payment_methods (
  owner_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  provider text NOT NULL,
  customer_code text,
  card_token text NOT NULL CHECK (NULLIF(btrim(card_token), '') IS NOT NULL),
  card_brand text,
  card_last_four text CHECK (card_last_four IS NULL OR card_last_four ~ '^[0-9]{4}$'),
  customer_ip inet NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE public.ad_payment_webhook_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider text NOT NULL,
  event_id text NOT NULL UNIQUE,
  event_type text NOT NULL,
  transaction_id text,
  outcome text NOT NULL CHECK (outcome IN ('processed', 'ignored', 'retry')),
  received_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

ALTER TABLE public.ad_payment_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_payment_methods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ad_payment_webhook_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ad_payment_attempts, public.ad_payment_methods,
  public.ad_payment_webhook_events FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE ON public.ad_payment_attempts,
  public.ad_payment_methods, public.ad_payment_webhook_events TO service_role;

CREATE FUNCTION public.finalize_ad_payment(
  p_attempt_id uuid,
  p_transaction_id text,
  p_transaction_status text,
  p_transaction_type text,
  p_invoice_number text,
  p_amount_cents integer,
  p_currency text,
  p_card_token text,
  p_customer_code text,
  p_card_brand text,
  p_card_last_four text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  a public.ad_payment_attempts%ROWTYPE;
  s public.ad_subscriptions%ROWTYPE;
  result jsonb;
  v_intent text;
BEGIN
  IF p_attempt_id IS NULL OR p_transaction_id IS NULL
    OR p_transaction_id !~ '^[0-9]{1,30}$'
    OR p_transaction_status IS NULL OR p_transaction_status NOT IN ('APPROVED', 'DECLINED')
    OR p_transaction_type IS NULL OR p_invoice_number IS NULL THEN
    RAISE EXCEPTION 'Invalid verified payment result' USING ERRCODE = '22023';
  END IF;
  IF p_card_token IS NOT NULL AND (char_length(p_card_token) > 256 OR p_card_token ~ '[[:space:]]')
    OR p_card_last_four IS NOT NULL AND p_card_last_four !~ '^[0-9]{4}$' THEN
    RAISE EXCEPTION 'Invalid payment method metadata' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO a FROM public.ad_payment_attempts WHERE id = p_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment attempt unavailable' USING ERRCODE = 'P0002'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.ad_purchases p
      WHERE p.id = a.purchase_id AND p.owner_id = a.owner_id)
    OR a.subscription_id IS DISTINCT FROM (
      SELECT period.subscription_id FROM public.ad_subscription_periods period
      WHERE period.purchase_id = a.purchase_id
    ) THEN
    RAISE EXCEPTION 'Payment attempt does not match its purchase' USING ERRCODE = '23514';
  END IF;
  IF a.provider_transaction_id IS NOT NULL AND a.provider_transaction_id <> p_transaction_id THEN
    RAISE EXCEPTION 'Payment attempt already has a different transaction' USING ERRCODE = '23505';
  END IF;
  IF a.status = 'approved' THEN
    IF a.provider_transaction_id = p_transaction_id THEN
      RETURN jsonb_build_object('success', true, 'status', 'approved', 'idempotent', true);
    END IF;
    RAISE EXCEPTION 'Payment attempt already finalized' USING ERRCODE = '23505';
  END IF;
  IF a.status NOT IN ('initializing', 'pending', 'processing', 'declined',
    'cancelled', 'expired', 'uncertain', 'reconciliation_required') THEN
    RAISE EXCEPTION 'Payment attempt cannot be finalized' USING ERRCODE = 'P0003';
  END IF;
  IF p_transaction_status = 'DECLINED' THEN
    IF a.subscription_id IS NOT NULL THEN
      SELECT * INTO s FROM public.ad_subscriptions WHERE id = a.subscription_id FOR UPDATE;
      UPDATE public.ad_subscriptions SET
        state = CASE WHEN EXISTS (
          SELECT 1 FROM public.ad_subscription_periods period
          WHERE period.purchase_id = a.purchase_id AND period.period_number = 1
        ) THEN 'cancelled' ELSE state END,
        cancelled_at = CASE WHEN EXISTS (
          SELECT 1 FROM public.ad_subscription_periods period
          WHERE period.purchase_id = a.purchase_id AND period.period_number = 1
        ) THEN clock_timestamp() ELSE cancelled_at END,
        auto_renew = false,
        recurring_consent_at = NULL,
        recurring_consent_version = NULL,
        recurring_consent_amount_cents = NULL,
        recurring_consent_event_id = NULL
        WHERE id = s.id;
      IF s.recurring_consent_event_id IS NOT NULL THEN
        INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
          VALUES (s.id, s.owner_id, 'revoked');
      END IF;
    END IF;
    UPDATE public.ad_reservations SET status = 'cancelled'
      WHERE purchase_id = a.purchase_id AND status = 'held';
    UPDATE public.ad_payment_attempts SET status = 'declined',
      provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
      checkout_token = NULL, secret_token = NULL, failure_code = 'provider_declined',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
      WHERE id = a.id;
    RETURN jsonb_build_object('success', false, 'status', 'declined');
  END IF;

  v_intent := a.provider || ':' || p_transaction_id;
  IF p_transaction_type <> 'purchase' OR p_invoice_number IS DISTINCT FROM a.invoice_number
    OR p_amount_cents IS DISTINCT FROM a.amount_cents
    OR p_currency IS DISTINCT FROM a.currency THEN
    UPDATE public.ad_purchases SET payment_intent_id = v_intent WHERE id = a.purchase_id;
    INSERT INTO public.ad_payment_reconciliation(purchase_id, idempotency_key, payment_intent_id)
      VALUES (a.purchase_id, a.idempotency_key, v_intent)
      ON CONFLICT (purchase_id) DO NOTHING;
    UPDATE public.ad_payment_attempts SET status = 'reconciliation_required',
      provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
      checkout_token = NULL, secret_token = NULL, failure_code = 'transaction_mismatch',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
      WHERE id = a.id;
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required');
  END IF;

  UPDATE public.ad_purchases SET payment_intent_id = v_intent WHERE id = a.purchase_id;
  result := public.verify_ad_purchase(a.purchase_id, a.idempotency_key);
  IF COALESCE((result->>'success')::boolean, false) IS NOT TRUE THEN
    UPDATE public.ad_payment_attempts SET status = 'reconciliation_required',
      provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
      checkout_token = NULL, secret_token = NULL, failure_code = 'reservation_reconciliation',
      completed_at = clock_timestamp(), updated_at = clock_timestamp()
      WHERE id = a.id;
    RETURN jsonb_build_object('success', false, 'status', 'reconciliation_required');
  END IF;

  IF a.subscription_id IS NOT NULL AND p_card_token IS NOT NULL THEN
    INSERT INTO public.ad_payment_methods(owner_id, provider, customer_code, card_token,
      card_brand, card_last_four, customer_ip)
      VALUES (a.owner_id, a.provider, NULLIF(p_customer_code, ''), p_card_token,
        NULLIF(p_card_brand, ''), p_card_last_four, a.customer_ip)
      ON CONFLICT (owner_id) DO UPDATE SET provider = EXCLUDED.provider,
        customer_code = COALESCE(EXCLUDED.customer_code, public.ad_payment_methods.customer_code),
        card_token = EXCLUDED.card_token,
        card_brand = COALESCE(EXCLUDED.card_brand, public.ad_payment_methods.card_brand),
        card_last_four = COALESCE(EXCLUDED.card_last_four, public.ad_payment_methods.card_last_four),
        customer_ip = EXCLUDED.customer_ip, updated_at = clock_timestamp();
  ELSIF a.subscription_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.ad_payment_methods WHERE owner_id = a.owner_id
  ) THEN
    SELECT * INTO s FROM public.ad_subscriptions WHERE id = a.subscription_id FOR UPDATE;
    IF s.recurring_consent_event_id IS NOT NULL THEN
      UPDATE public.ad_subscriptions SET auto_renew = false,
        recurring_consent_at = NULL, recurring_consent_version = NULL,
        recurring_consent_amount_cents = NULL, recurring_consent_event_id = NULL
        WHERE id = s.id;
      INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
        VALUES (s.id, s.owner_id, 'revoked');
    END IF;
  END IF;

  UPDATE public.ad_payment_attempts SET status = 'approved',
    provider_transaction_id = p_transaction_id, provider_status = p_transaction_status,
    card_brand = NULLIF(p_card_brand, ''), card_last_four = p_card_last_four,
    checkout_token = NULL, secret_token = NULL, failure_code = NULL,
    completed_at = clock_timestamp(), updated_at = clock_timestamp()
    WHERE id = a.id;
  RETURN jsonb_build_object('success', true, 'status', 'approved',
    'purchase_id', a.purchase_id, 'verification', result);
END
$$;
REVOKE ALL ON FUNCTION public.finalize_ad_payment(
  uuid, text, text, text, text, integer, text, text, text, text, text
) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.finalize_ad_payment(
  uuid, text, text, text, text, integer, text, text, text, text, text
) TO service_role;

CREATE FUNCTION public.get_customer_payment_history()
RETURNS TABLE(
  attempt_id uuid,
  purchase_id uuid,
  advertisement_title text,
  status text,
  amount_cents integer,
  currency text,
  billing_period text,
  starts_at timestamptz,
  expires_at timestamptz,
  transaction_id text,
  card_brand text,
  card_last_four text,
  failure_code text,
  created_at timestamptz,
  completed_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.customer_session_ready() THEN
    RAISE EXCEPTION 'Secure active customer session required' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
    SELECT pa.id, pa.purchase_id, ad.title,
      CASE WHEN pa.status IN ('pending', 'processing', 'initializing')
        AND pa.session_expires_at <= clock_timestamp() THEN 'expired' ELSE pa.status END,
      pa.amount_cents, pa.currency,
      COALESCE(sp.cadence, r.period_kind), p.starts_at, p.expires_at,
      pa.provider_transaction_id, pa.card_brand, pa.card_last_four, pa.failure_code,
      pa.created_at, pa.completed_at
    FROM public.ad_payment_attempts pa
    JOIN public.ad_purchases p ON p.id = pa.purchase_id
    JOIN public.advertisements ad ON ad.id = p.ad_id
    LEFT JOIN public.ad_subscription_periods period ON period.purchase_id = p.id
    LEFT JOIN public.ad_subscriptions sp ON sp.id = period.subscription_id
    LEFT JOIN public.ad_reservations r ON r.purchase_id = p.id
    WHERE pa.owner_id = auth.uid()
    ORDER BY pa.created_at DESC
    LIMIT 100;
END
$$;
REVOKE ALL ON FUNCTION public.get_customer_payment_history() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_customer_payment_history() TO authenticated;

CREATE FUNCTION public.get_due_ad_renewals()
RETURNS TABLE(subscription_id uuid, purchase_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
  WITH clock AS (
    SELECT clock_timestamp() AS now_at, settings.hold_seconds
    FROM public.ad_checkout_settings settings
    WHERE settings.singleton
  ),
  next_period AS (
    SELECT DISTINCT ON (period.subscription_id)
      period.subscription_id, period.purchase_id, reservation.starts_at, reservation.hold_expires_at
    FROM public.ad_subscription_periods period
    JOIN public.ad_reservations reservation ON reservation.purchase_id = period.purchase_id
    WHERE period.period_number > 1 AND reservation.status = 'held'
    ORDER BY period.subscription_id, period.period_number DESC
  )
  SELECT subscription.id,
    CASE WHEN next_period.purchase_id IS NOT NULL AND (
      next_period.hold_expires_at > clock.now_at OR EXISTS (
        SELECT 1 FROM public.ad_payment_attempts attempt
        WHERE attempt.purchase_id = next_period.purchase_id AND attempt.status = 'processing'
      )
    ) THEN next_period.purchase_id ELSE NULL END
  FROM public.ad_subscriptions subscription
  CROSS JOIN clock
  LEFT JOIN next_period ON next_period.subscription_id = subscription.id
  WHERE subscription.state = 'active' AND subscription.auto_renew
    AND subscription.recurring_consent_at IS NOT NULL
    AND subscription.paid_through IS NOT NULL
    AND lavairan_private.profile_active(subscription.owner_id)
    AND EXISTS (SELECT 1 FROM public.advertisements ad
      WHERE ad.id = subscription.ad_id AND ad.owner_id = subscription.owner_id
        AND ad.content_status <> 'suspended')
    AND (
      (next_period.purchase_id IS NOT NULL
        AND next_period.starts_at <= clock.now_at
        AND (next_period.hold_expires_at > clock.now_at OR EXISTS (
          SELECT 1 FROM public.ad_payment_attempts attempt
          WHERE attempt.purchase_id = next_period.purchase_id AND attempt.status = 'processing'
        ))
        AND NOT EXISTS (SELECT 1 FROM public.ad_payment_attempts attempt
          WHERE attempt.purchase_id = next_period.purchase_id
            AND attempt.status <> 'processing'))
      OR
      ((next_period.purchase_id IS NULL OR next_period.hold_expires_at <= clock.now_at)
        AND subscription.paid_through > clock.now_at
        AND subscription.paid_through <= clock.now_at + make_interval(secs => clock.hold_seconds)
        AND NOT EXISTS (
          SELECT 1 FROM public.ad_subscription_periods period
          JOIN public.ad_reservations reservation ON reservation.purchase_id = period.purchase_id
          JOIN public.ad_payment_attempts attempt ON attempt.purchase_id = period.purchase_id
          WHERE period.subscription_id = subscription.id AND period.period_number > 1
            AND reservation.starts_at = subscription.paid_through
        ))
    )
  ORDER BY subscription.paid_through
  LIMIT 100
$$;
REVOKE ALL ON FUNCTION public.get_due_ad_renewals() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_due_ad_renewals() TO service_role;

CREATE FUNCTION public.stop_ad_auto_renewal(p_subscription_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET row_security = off AS $$
DECLARE
  s public.ad_subscriptions%ROWTYPE;
BEGIN
  SELECT * INTO s FROM public.ad_subscriptions WHERE id = p_subscription_id FOR UPDATE;
  IF NOT FOUND OR s.auto_renew IS NOT TRUE THEN RETURN; END IF;
  UPDATE public.ad_subscriptions SET auto_renew = false,
    recurring_consent_at = NULL, recurring_consent_version = NULL,
    recurring_consent_amount_cents = NULL, recurring_consent_event_id = NULL
    WHERE id = s.id;
  IF s.recurring_consent_event_id IS NOT NULL THEN
    INSERT INTO public.ad_recurring_consent_events(subscription_id, owner_id, action)
      VALUES (s.id, s.owner_id, 'revoked');
  END IF;
END
$$;
REVOKE ALL ON FUNCTION public.stop_ad_auto_renewal(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.stop_ad_auto_renewal(uuid) TO service_role;

COMMIT;
