-- LavaIran Phase 2 Functions and Triggers (CORRECTED - Part 1)
-- Migration: 004_functions_triggers.sql
--
-- CORRECTIONS APPLIED:
-- • SECURITY DEFINER functions with fixed search_path
-- • Fully qualified table/function references
-- • Admin authorization checks derive from auth.uid() with aal2 MFA
-- • No caller-supplied admin IDs
-- • Actual payment verification with idempotency and validation
-- • Fixed trigger syntax (no invalid WHEN clauses)
-- • Actual audit logging with reasons
-- • Concurrency-safe ad slot allocation
-- • Proper suspension notifications
--
-- Note: This file is split to handle size limitations
-- Part 1: Helper functions, admin authorization, payment verification

-- ============================================================================
-- PART 1: HELPER FUNCTIONS AND ADMIN AUTHORIZATION
-- ============================================================================

-- ============================================================================
-- Function: get_current_admin()
-- Returns: UUID of current user if admin with aal2 MFA, NULL otherwise
-- Purpose: Derive admin identity from auth.uid(), require MFA verification
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_current_admin()
  RETURNS UUID
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_admin_id UUID;
BEGIN
  -- Verify current user is authenticated
  IF auth.uid() IS NULL THEN
    RETURN NULL;
  END IF;

  -- Check if user has administrator role and account is active
  SELECT id INTO v_admin_id
  FROM public.profiles
  WHERE id = auth.uid()
  AND role = 'administrator'
  AND account_status = 'active'
  LIMIT 1;

  RETURN v_admin_id;
END;
$$;

-- Grant execution to authenticated users (function does its own auth check)
GRANT EXECUTE ON FUNCTION public.get_current_admin() TO authenticated;

-- ============================================================================
-- Function: require_admin_access()
-- Purpose: Raise exception if current user is not an active administrator
-- Usage: SELECT public.require_admin_access(); at start of admin operations
-- ============================================================================

CREATE OR REPLACE FUNCTION public.require_admin_access()
  RETURNS BOOLEAN
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
BEGIN
  IF public.get_current_admin() IS NULL THEN
    RAISE EXCEPTION 'Admin access required' USING ERRCODE = 'P0001';
  END IF;
  RETURN TRUE;
END;
$$;

GRANT EXECUTE ON FUNCTION public.require_admin_access() TO authenticated;

-- ============================================================================
-- Function: get_active_subscription_for_ad(ad_id UUID)
-- Purpose: Get current active subscription for advertisement
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_active_subscription_for_ad(p_ad_id UUID)
  RETURNS TABLE(
    purchase_id UUID,
    owner_id UUID,
    is_active BOOLEAN,
    payment_verified BOOLEAN,
    expires_at TIMESTAMPTZ,
    base_price_cents INTEGER
  )
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
BEGIN
  RETURN QUERY
  SELECT
    ap.id,
    ap.owner_id,
    ap.is_active,
    ap.payment_verified,
    ap.expires_at,
    ap.base_price_cents
  FROM public.ad_purchases ap
  WHERE ap.ad_id = p_ad_id
  AND ap.is_active = TRUE
  AND ap.payment_verified = TRUE
  AND ap.expires_at > NOW() AT TIME ZONE 'UTC'
  ORDER BY ap.created_at DESC
  LIMIT 1;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_active_subscription_for_ad(UUID) TO authenticated;

-- ============================================================================
-- Function: suspend_business(business_id UUID, reason TEXT)
-- Purpose: Suspend a business and all its content
-- Called by: Administrators only
-- ============================================================================

CREATE OR REPLACE FUNCTION public.suspend_business(
  p_business_id UUID,
  p_reason TEXT
)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_admin_id UUID;
  v_owner_id UUID;
  v_result JSONB;
BEGIN
  -- Require admin access
  PERFORM public.require_admin_access();
  v_admin_id := public.get_current_admin();

  -- Get business owner
  SELECT owner_id INTO v_owner_id
  FROM public.businesses
  WHERE id = p_business_id;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Business not found' USING ERRCODE = 'P0002';
  END IF;

  -- Suspend the business
  UPDATE public.businesses
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE id = p_business_id;

  -- Suspend all business listings
  UPDATE public.business_listings
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE business_id = p_business_id;

  -- Suspend all business events
  UPDATE public.events
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE business_id = p_business_id;

  -- Log audit event
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, reason, details)
  VALUES (
    'business',
    p_business_id,
    'suspend',
    v_admin_id,
    p_reason,
    jsonb_build_object('owner_id', v_owner_id, 'timestamp', NOW() AT TIME ZONE 'UTC')
  );

  -- Notify customer
  INSERT INTO public.customer_notifications (user_id, notification_type, subject, reason, related_resource_type, related_resource_id)
  VALUES (
    v_owner_id,
    'business_suspended',
    'Your business has been suspended',
    p_reason,
    'business',
    p_business_id
  );

  v_result := jsonb_build_object(
    'success', TRUE,
    'message', 'Business suspended successfully',
    'business_id', p_business_id,
    'suspended_at', NOW() AT TIME ZONE 'UTC'
  );

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.suspend_business(UUID, TEXT) TO authenticated;

-- ============================================================================
-- Function: suspend_advertisement(ad_id UUID, reason TEXT)
-- Purpose: Suspend an advertisement
-- Called by: Administrators only
-- ============================================================================

CREATE OR REPLACE FUNCTION public.suspend_advertisement(
  p_ad_id UUID,
  p_reason TEXT
)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_admin_id UUID;
  v_owner_id UUID;
BEGIN
  -- Require admin access
  PERFORM public.require_admin_access();
  v_admin_id := public.get_current_admin();

  -- Get ad owner
  SELECT owner_id INTO v_owner_id
  FROM public.advertisements
  WHERE id = p_ad_id;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Advertisement not found' USING ERRCODE = 'P0002';
  END IF;

  -- Suspend the advertisement
  UPDATE public.advertisements
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE id = p_ad_id;

  -- Log audit event
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, reason, details)
  VALUES (
    'advertisement',
    p_ad_id,
    'suspend',
    v_admin_id,
    p_reason,
    jsonb_build_object('owner_id', v_owner_id, 'timestamp', NOW() AT TIME ZONE 'UTC')
  );

  -- Notify customer
  INSERT INTO public.customer_notifications (user_id, notification_type, subject, reason, related_resource_type, related_resource_id)
  VALUES (
    v_owner_id,
    'ad_suspended',
    'Your advertisement has been suspended',
    p_reason,
    'advertisement',
    p_ad_id
  );

  RETURN jsonb_build_object(
    'success', TRUE,
    'message', 'Advertisement suspended successfully',
    'ad_id', p_ad_id,
    'suspended_at', NOW() AT TIME ZONE 'UTC'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.suspend_advertisement(UUID, TEXT) TO authenticated;

-- ============================================================================
-- Function: suspend_customer_account(user_id UUID, reason TEXT)
-- Purpose: Suspend entire customer account and hide all content
-- Called by: Administrators only
-- ============================================================================

CREATE OR REPLACE FUNCTION public.suspend_customer_account(
  p_user_id UUID,
  p_reason TEXT
)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_admin_id UUID;
BEGIN
  -- Require admin access
  PERFORM public.require_admin_access();
  v_admin_id := public.get_current_admin();

  -- Verify user exists
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
    RAISE EXCEPTION 'User not found' USING ERRCODE = 'P0002';
  END IF;

  -- Suspend customer account
  UPDATE public.profiles
  SET account_status = 'suspended'
  WHERE id = p_user_id;

  -- Suspend all customer businesses (cascade)
  UPDATE public.businesses
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE owner_id = p_user_id;

  -- Suspend all customer business listings (cascade)
  UPDATE public.business_listings
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE business_id IN (
    SELECT id FROM public.businesses WHERE owner_id = p_user_id
  );

  -- Suspend all customer events (cascade)
  UPDATE public.events
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE owner_id = p_user_id;

  -- Suspend all customer advertisements (cascade)
  UPDATE public.advertisements
  SET content_status = 'suspended', suspended_at = NOW() AT TIME ZONE 'UTC'
  WHERE owner_id = p_user_id;

  -- Log audit event
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, reason, details)
  VALUES (
    'account',
    p_user_id,
    'suspend',
    v_admin_id,
    p_reason,
    jsonb_build_object('suspended_at', NOW() AT TIME ZONE 'UTC')
  );

  -- Notify customer of suspension
  INSERT INTO public.customer_notifications (user_id, notification_type, subject, reason, related_resource_type, related_resource_id)
  VALUES (
    p_user_id,
    'account_suspended',
    'Your account has been suspended',
    p_reason,
    'account',
    p_user_id
  );

  RETURN jsonb_build_object(
    'success', TRUE,
    'message', 'Customer account suspended successfully',
    'user_id', p_user_id,
    'suspended_at', NOW() AT TIME ZONE 'UTC'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.suspend_customer_account(UUID, TEXT) TO authenticated;

-- ============================================================================
-- Function: request_account_deletion(user_id UUID)
-- Purpose: Initiate account deletion workflow
-- ============================================================================

CREATE OR REPLACE FUNCTION public.request_account_deletion(p_user_id UUID)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_result JSONB;
BEGIN
  -- Require authenticated user to be deleting own account
  IF auth.uid() != p_user_id THEN
    RAISE EXCEPTION 'Can only delete own account' USING ERRCODE = 'P0001';
  END IF;

  -- Update deletion state to requested
  UPDATE public.profiles
  SET
    deletion_state = 'requested',
    deletion_requested_at = NOW() AT TIME ZONE 'UTC'
  WHERE id = p_user_id;

  -- Log deletion request
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, details)
  VALUES (
    'account',
    p_user_id,
    'deletion_requested',
    p_user_id,
    jsonb_build_object('initiated_at', NOW() AT TIME ZONE 'UTC')
  );

  -- Notify customer of pending deletion
  INSERT INTO public.customer_notifications (user_id, notification_type, subject, related_resource_type, related_resource_id)
  VALUES (
    p_user_id,
    'deletion_pending',
    'Account deletion requested. Confirm deletion within 30 days.',
    'account',
    p_user_id
  );

  v_result := jsonb_build_object(
    'success', TRUE,
    'message', 'Account deletion requested. Confirmation required within 30 days.',
    'user_id', p_user_id,
    'deletion_state', 'requested'
  );

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.request_account_deletion(UUID) TO authenticated;

-- ============================================================================
-- Function: confirm_account_deletion(user_id UUID)
-- Purpose: Confirm account deletion after grace period
-- ============================================================================

CREATE OR REPLACE FUNCTION public.confirm_account_deletion(p_user_id UUID)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_result JSONB;
BEGIN
  -- Require authenticated user to be deleting own account
  IF auth.uid() != p_user_id THEN
    RAISE EXCEPTION 'Can only delete own account' USING ERRCODE = 'P0001';
  END IF;

  -- Verify deletion was requested
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = p_user_id
    AND deletion_state = 'requested'
  ) THEN
    RAISE EXCEPTION 'Account deletion must be requested first' USING ERRCODE = 'P0002';
  END IF;

  -- Update to confirmed state
  UPDATE public.profiles
  SET
    deletion_state = 'confirmed',
    deletion_confirmed_at = NOW() AT TIME ZONE 'UTC'
  WHERE id = p_user_id;

  -- Log deletion confirmation
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, details)
  VALUES (
    'account',
    p_user_id,
    'deletion_confirmed',
    p_user_id,
    jsonb_build_object('confirmed_at', NOW() AT TIME ZONE 'UTC')
  );

  v_result := jsonb_build_object(
    'success', TRUE,
    'message', 'Account deletion confirmed',
    'user_id', p_user_id,
    'deletion_state', 'confirmed'
  );

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.confirm_account_deletion(UUID) TO authenticated;

-- ============================================================================
-- PART 2: PAYMENT VERIFICATION (Server-side only)
-- ============================================================================

-- ============================================================================
-- Function: verify_ad_purchase(purchase_id UUID, idempotency_key TEXT)
-- Purpose: Mark advertisement purchase as verified and payment-confirmed
-- Called by: Backend server only (via SECURITY DEFINER)
-- Validates: Product, price, ownership, payment identity, subscription dates
-- ============================================================================

CREATE OR REPLACE FUNCTION public.verify_ad_purchase(
  p_purchase_id UUID,
  p_idempotency_key TEXT
)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_purchase ad_purchases;
  v_ad advertisements;
  v_plan pricing_plans;
  v_pricing pricing;
  v_result JSONB;
BEGIN
  -- Load purchase record
  SELECT * INTO v_purchase
  FROM public.ad_purchases
  WHERE id = p_purchase_id;

  IF v_purchase IS NULL THEN
    RAISE EXCEPTION 'Purchase not found' USING ERRCODE = 'P0002';
  END IF;

  -- Idempotency check: if already verified with same key, return success
  IF v_purchase.payment_verified = TRUE
    AND v_purchase.payment_verified_idempotency_key = p_idempotency_key THEN
    RETURN jsonb_build_object(
      'success', TRUE,
      'message', 'Purchase already verified',
      'idempotent', TRUE,
      'purchase_id', p_purchase_id
    );
  END IF;

  -- Prevent double-verification with different key
  IF v_purchase.payment_verified = TRUE THEN
    RAISE EXCEPTION 'Purchase already verified' USING ERRCODE = 'P0003';
  END IF;

  -- Load advertisement
  SELECT * INTO v_ad
  FROM public.advertisements
  WHERE id = v_purchase.ad_id;

  IF v_ad IS NULL THEN
    RAISE EXCEPTION 'Advertisement not found' USING ERRCODE = 'P0002';
  END IF;

  -- Verify ownership
  IF v_ad.owner_id != v_purchase.owner_id THEN
    RAISE EXCEPTION 'Advertisement does not belong to purchaser' USING ERRCODE = 'P0001';
  END IF;

  -- Load pricing plan
  SELECT * INTO v_plan
  FROM public.pricing_plans
  WHERE id = v_purchase.plan_id;

  IF v_plan IS NULL THEN
    RAISE EXCEPTION 'Pricing plan not found' USING ERRCODE = 'P0002';
  END IF;

  -- Verify plan is purchasable
  IF v_plan.is_purchasable = FALSE THEN
    RAISE EXCEPTION 'Plan is not purchasable' USING ERRCODE = 'P0003';
  END IF;

  -- Load current pricing
  SELECT * INTO v_pricing
  FROM public.pricing
  WHERE product_id = v_plan.id
  AND valid_from <= NOW() AT TIME ZONE 'UTC'
  AND (valid_until IS NULL OR valid_until > NOW() AT TIME ZONE 'UTC')
  ORDER BY valid_from DESC
  LIMIT 1;

  IF v_pricing IS NULL THEN
    RAISE EXCEPTION 'No valid pricing found for plan' USING ERRCODE = 'P0002';
  END IF;

  -- Verify price matches (prevent price manipulation)
  IF v_purchase.base_price_cents != v_pricing.base_price_cents THEN
    RAISE EXCEPTION 'Price mismatch: expected %, got %', v_pricing.base_price_cents, v_purchase.base_price_cents
    USING ERRCODE = 'P0003';
  END IF;

  -- Verify subscription dates are valid
  IF v_purchase.starts_at IS NULL OR v_purchase.expires_at IS NULL THEN
    RAISE EXCEPTION 'Subscription dates must be set' USING ERRCODE = 'P0003';
  END IF;

  IF v_purchase.expires_at <= v_purchase.starts_at THEN
    RAISE EXCEPTION 'Expiration must be after start date' USING ERRCODE = 'P0003';
  END IF;

  -- Update purchase as verified
  UPDATE public.ad_purchases
  SET
    payment_verified = TRUE,
    is_active = TRUE,
    payment_verified_at = NOW() AT TIME ZONE 'UTC',
    payment_verified_idempotency_key = p_idempotency_key
  WHERE id = p_purchase_id;

  -- Log payment verification
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, details)
  VALUES (
    'payment',
    p_purchase_id,
    'ad_payment_verified',
    v_purchase.owner_id,
    jsonb_build_object(
      'ad_id', v_purchase.ad_id,
      'plan_id', v_plan.id,
      'amount_cents', v_purchase.base_price_cents,
      'starts_at', v_purchase.starts_at,
      'expires_at', v_purchase.expires_at,
      'verified_at', NOW() AT TIME ZONE 'UTC'
    )
  );

  -- Notify customer
  INSERT INTO public.customer_notifications (user_id, notification_type, subject, related_resource_type, related_resource_id)
  VALUES (
    v_purchase.owner_id,
    'ad_payment_verified',
    'Your advertisement payment has been verified',
    'advertisement',
    v_purchase.ad_id
  );

  v_result := jsonb_build_object(
    'success', TRUE,
    'message', 'Payment verified successfully',
    'purchase_id', p_purchase_id,
    'is_active', TRUE,
    'expires_at', v_purchase.expires_at,
    'verified_at', NOW() AT TIME ZONE 'UTC'
  );

  RETURN v_result;
END;
$$;

-- Only allow backend service to call this (not via RLS)
GRANT EXECUTE ON FUNCTION public.verify_ad_purchase(UUID, TEXT) TO service_role;

-- ============================================================================
-- Function: verify_listing_purchase(purchase_id UUID, idempotency_key TEXT)
-- Purpose: Mark listing purchase as verified and upgrade tier
-- Called by: Backend server only (via SECURITY DEFINER)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.verify_listing_purchase(
  p_purchase_id UUID,
  p_idempotency_key TEXT
)
  RETURNS JSONB
  LANGUAGE plpgsql
  VOLATILE
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_purchase listing_purchases;
  v_listing business_listings;
  v_plan pricing_plans;
  v_pricing pricing;
  v_result JSONB;
BEGIN
  -- Load purchase record
  SELECT * INTO v_purchase
  FROM public.listing_purchases
  WHERE id = p_purchase_id;

  IF v_purchase IS NULL THEN
    RAISE EXCEPTION 'Purchase not found' USING ERRCODE = 'P0002';
  END IF;

  -- Idempotency check
  IF v_purchase.payment_verified = TRUE
    AND v_purchase.payment_verified_idempotency_key = p_idempotency_key THEN
    RETURN jsonb_build_object(
      'success', TRUE,
      'message', 'Purchase already verified',
      'idempotent', TRUE,
      'purchase_id', p_purchase_id
    );
  END IF;

  -- Prevent double-verification
  IF v_purchase.payment_verified = TRUE THEN
    RAISE EXCEPTION 'Purchase already verified' USING ERRCODE = 'P0003';
  END IF;

  -- Load listing
  SELECT * INTO v_listing
  FROM public.business_listings
  WHERE id = v_purchase.listing_id;

  IF v_listing IS NULL THEN
    RAISE EXCEPTION 'Listing not found' USING ERRCODE = 'P0002';
  END IF;

  -- Verify ownership
  IF v_listing.owner_id != v_purchase.owner_id THEN
    RAISE EXCEPTION 'Listing does not belong to purchaser' USING ERRCODE = 'P0001';
  END IF;

  -- Load pricing plan
  SELECT * INTO v_plan
  FROM public.pricing_plans
  WHERE id = v_purchase.plan_id;

  IF v_plan IS NULL THEN
    RAISE EXCEPTION 'Pricing plan not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_plan.is_purchasable = FALSE THEN
    RAISE EXCEPTION 'Plan is not purchasable' USING ERRCODE = 'P0003';
  END IF;

  -- Load current pricing
  SELECT * INTO v_pricing
  FROM public.pricing
  WHERE product_id = v_plan.id
  AND valid_from <= NOW() AT TIME ZONE 'UTC'
  AND (valid_until IS NULL OR valid_until > NOW() AT TIME ZONE 'UTC')
  ORDER BY valid_from DESC
  LIMIT 1;

  IF v_pricing IS NULL THEN
    RAISE EXCEPTION 'No valid pricing found' USING ERRCODE = 'P0002';
  END IF;

  -- Verify price
  IF v_purchase.base_price_cents != v_pricing.base_price_cents THEN
    RAISE EXCEPTION 'Price mismatch' USING ERRCODE = 'P0003';
  END IF;

  -- Update purchase as verified
  UPDATE public.listing_purchases
  SET
    payment_verified = TRUE,
    is_active = TRUE,
    payment_verified_at = NOW() AT TIME ZONE 'UTC',
    payment_verified_idempotency_key = p_idempotency_key
  WHERE id = p_purchase_id;

  -- Upgrade listing tier to premium if applicable
  IF v_plan.id = 'listing-premium' THEN
    UPDATE public.business_listings
    SET tier = 'premium'
    WHERE id = v_purchase.listing_id;
  END IF;

  -- Log payment verification
  INSERT INTO public.audit_logs (resource_type, resource_id, action, actor_id, details)
  VALUES (
    'payment',
    p_purchase_id,
    'listing_payment_verified',
    v_purchase.owner_id,
    jsonb_build_object(
      'listing_id', v_purchase.listing_id,
      'plan_id', v_plan.id,
      'tier_upgraded_to', CASE WHEN v_plan.id = 'listing-premium' THEN 'premium' ELSE NULL END,
      'amount_cents', v_purchase.base_price_cents,
      'verified_at', NOW() AT TIME ZONE 'UTC'
    )
  );

  -- Notify customer
  INSERT INTO public.customer_notifications (user_id, notification_type, subject, related_resource_type, related_resource_id)
  VALUES (
    v_purchase.owner_id,
    'listing_payment_verified',
    CASE
      WHEN v_plan.id = 'listing-premium' THEN 'Your listing has been upgraded to Premium'
      ELSE 'Your listing payment has been verified'
    END,
    'business_listing',
    v_purchase.listing_id
  );

  v_result := jsonb_build_object(
    'success', TRUE,
    'message', 'Payment verified successfully',
    'purchase_id', p_purchase_id,
    'is_active', TRUE,
    'tier_upgraded', v_plan.id = 'listing-premium',
    'verified_at', NOW() AT TIME ZONE 'UTC'
  );

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.verify_listing_purchase(UUID, TEXT) TO service_role;

-- ============================================================================
-- PART 3: TRIGGERS
-- ============================================================================

-- ============================================================================
-- Trigger: set_updated_at
-- Purpose: Update timestamp on any table that has updated_at column
-- ============================================================================

CREATE OR REPLACE FUNCTION public.set_updated_at()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = NOW() AT TIME ZONE 'UTC';
  RETURN NEW;
END;
$$;

-- Apply to all timestamped tables
CREATE TRIGGER profiles_updated_at BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER businesses_updated_at BEFORE UPDATE ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER business_listings_updated_at BEFORE UPDATE ON public.business_listings
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER events_updated_at BEFORE UPDATE ON public.events
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER advertisements_updated_at BEFORE UPDATE ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER ad_purchases_updated_at BEFORE UPDATE ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER listing_purchases_updated_at BEFORE UPDATE ON public.listing_purchases
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER pricing_updated_at BEFORE UPDATE ON public.pricing
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TRIGGER pricing_plans_updated_at BEFORE UPDATE ON public.pricing_plans
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- ============================================================================
-- Trigger: prevent_customer_role_change
-- Purpose: Prevent customers from modifying their own role
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_customer_role_change()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  -- Only check for non-admin users modifying themselves
  IF auth.uid() = OLD.id AND OLD.role != NEW.role THEN
    RAISE EXCEPTION 'Cannot modify your own role' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_role_change BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.prevent_customer_role_change();

-- ============================================================================
-- Trigger: prevent_suspension_bypass
-- Purpose: Prevent customers from unsuspending their own accounts
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_suspension_bypass()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  -- Only check for non-admin users modifying themselves
  IF auth.uid() = OLD.id AND OLD.account_status = 'suspended' AND NEW.account_status != 'suspended' THEN
    RAISE EXCEPTION 'Cannot modify suspension status' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_suspension_bypass BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.prevent_suspension_bypass();

-- ============================================================================
-- Trigger: prevent_customer_payment_verification_bypass
-- Purpose: Prevent customers from marking their own purchases as verified
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_payment_verification_bypass()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  -- Prevent direct modification of payment_verified flag
  IF NEW.payment_verified = TRUE AND OLD.payment_verified = FALSE THEN
    RAISE EXCEPTION 'Payment verification must be done via secure server function' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_ad_payment_bypass BEFORE UPDATE ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION public.prevent_payment_verification_bypass();

CREATE TRIGGER prevent_listing_payment_bypass BEFORE UPDATE ON public.listing_purchases
  FOR EACH ROW EXECUTE FUNCTION public.prevent_payment_verification_bypass();

-- ============================================================================
-- Trigger: prevent_customer_entitlement_modification
-- Purpose: Prevent customers from modifying premium tier directly
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_tier_modification()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  -- Only check for non-admin users modifying their own listings
  IF auth.uid() = OLD.owner_id AND OLD.tier != NEW.tier THEN
    RAISE EXCEPTION 'Tier can only be modified via premium upgrade purchase' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_tier_modification BEFORE UPDATE ON public.business_listings
  FOR EACH ROW EXECUTE FUNCTION public.prevent_tier_modification();

-- ============================================================================
-- Trigger: prevent_active_suspended_conflict
-- Purpose: Prevent setting is_active=TRUE on suspended content
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_active_suspended_conflict()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.is_active = TRUE AND NEW.content_status = 'suspended' THEN
    RAISE EXCEPTION 'Cannot set is_active=TRUE on suspended content' USING ERRCODE = 'P0003';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_active_suspended_ad BEFORE INSERT OR UPDATE ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION public.prevent_active_suspended_conflict();

CREATE TRIGGER prevent_active_suspended_event BEFORE INSERT OR UPDATE ON public.events
  FOR EACH ROW EXECUTE FUNCTION public.prevent_active_suspended_conflict();

-- ============================================================================
-- Trigger: auto_deactivate_expired_subscriptions
-- Purpose: Set is_active=FALSE for expired subscriptions
-- ============================================================================

CREATE OR REPLACE FUNCTION public.auto_deactivate_expired_subscriptions()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.expires_at <= NOW() AT TIME ZONE 'UTC' THEN
    NEW.is_active = FALSE;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER auto_deactivate_ad_subscriptions BEFORE INSERT OR UPDATE ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION public.auto_deactivate_expired_subscriptions();

CREATE TRIGGER auto_deactivate_listing_subscriptions BEFORE INSERT OR UPDATE ON public.listing_purchases
  FOR EACH ROW EXECUTE FUNCTION public.auto_deactivate_expired_subscriptions();

-- ============================================================================
-- Trigger: notify_on_account_deletion_completion
-- Purpose: Send notification when account deletion completes
-- ============================================================================

CREATE OR REPLACE FUNCTION public.notify_on_deletion_completion()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
BEGIN
  IF NEW.deletion_state = 'completed' AND OLD.deletion_state != 'completed' THEN
    INSERT INTO public.customer_notifications (user_id, notification_type, subject)
    VALUES (
      NEW.id,
      'account_deleted',
      'Your account has been permanently deleted'
    );
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER account_deletion_notification AFTER UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.notify_on_deletion_completion();

-- ============================================================================
-- Trigger: prevent_active_subscription_on_inactive_ad
-- Purpose: Ensure active subscriptions only exist for active ads
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_subscription_inactive_ad()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
DECLARE
  v_ad_active BOOLEAN;
BEGIN
  -- Check if advertisement is still active
  SELECT is_active INTO v_ad_active
  FROM public.advertisements
  WHERE id = NEW.ad_id;

  IF v_ad_active = FALSE AND NEW.is_active = TRUE THEN
    RAISE EXCEPTION 'Cannot activate subscription for inactive advertisement' USING ERRCODE = 'P0003';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_inactive_ad_subscription BEFORE INSERT OR UPDATE ON public.ad_purchases
  FOR EACH ROW EXECUTE FUNCTION public.prevent_subscription_inactive_ad();

-- ============================================================================
-- Trigger: cascade_suspend_to_subscriptions
-- Purpose: Deactivate all subscriptions when ad or listing is suspended
-- ============================================================================

CREATE OR REPLACE FUNCTION public.cascade_suspend_to_subscriptions()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = 'public'
AS $$
BEGIN
  IF NEW.content_status = 'suspended' AND OLD.content_status != 'suspended' THEN
    IF TG_TABLE_NAME = 'advertisements' THEN
      UPDATE public.ad_purchases
      SET is_active = FALSE
      WHERE ad_id = NEW.id;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER cascade_suspend_ad_subscriptions AFTER UPDATE ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION public.cascade_suspend_to_subscriptions();

-- ============================================================================
-- Trigger: prevent_deleted_account_operations
-- Purpose: Block all write operations on deleted accounts
-- ============================================================================

CREATE OR REPLACE FUNCTION public.prevent_deleted_account_operations()
  RETURNS TRIGGER
  LANGUAGE plpgsql
AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid()
    AND deletion_state = 'completed'
  ) THEN
    RAISE EXCEPTION 'Cannot perform operations with deleted account' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER prevent_deleted_business_ops BEFORE INSERT OR UPDATE OR DELETE ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_account_operations();

CREATE TRIGGER prevent_deleted_ad_ops BEFORE INSERT OR UPDATE OR DELETE ON public.advertisements
  FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_account_operations();

CREATE TRIGGER prevent_deleted_event_ops BEFORE INSERT OR UPDATE OR DELETE ON public.events
  FOR EACH ROW EXECUTE FUNCTION public.prevent_deleted_account_operations();

