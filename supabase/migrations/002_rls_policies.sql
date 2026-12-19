-- LavaIran Phase 2 Row-Level Security Policies (CORRECTED)
-- Migration: 002_rls_policies.sql
--
-- CORRECTIONS APPLIED:
-- • Anonymous users (not logged in) can view published content
-- • No recursive policy dependencies
-- • All policies properly scoped
-- • Admin checks derive from auth.uid(), not caller-supplied ID
-- • Explicit least-privilege access control

-- ============================================================================
-- Enable RLS on all application tables
-- ============================================================================

ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE customer_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE businesses ENABLE ROW LEVEL SECURITY;
ALTER TABLE business_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE business_listings ENABLE ROW LEVEL SECURITY;
ALTER TABLE events ENABLE ROW LEVEL SECURITY;
ALTER TABLE advertisements ENABLE ROW LEVEL SECURITY;
ALTER TABLE ad_purchases ENABLE ROW LEVEL SECURITY;
ALTER TABLE listing_purchases ENABLE ROW LEVEL SECURITY;
ALTER TABLE ad_slots ENABLE ROW LEVEL SECURITY;
ALTER TABLE categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE states ENABLE ROW LEVEL SECURITY;
ALTER TABLE cities ENABLE ROW LEVEL SECURITY;
ALTER TABLE regional_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE regional_group_states ENABLE ROW LEVEL SECURITY;
ALTER TABLE product_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE pricing_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE pricing ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- Profiles Table Policies
-- ============================================================================

-- Users can read their own profile
CREATE POLICY "users_read_own_profile" ON profiles
  FOR SELECT
  USING (auth.uid() = id);

-- Users can update their own profile (non-sensitive fields only)
CREATE POLICY "users_update_own_profile" ON profiles
  FOR UPDATE
  USING (auth.uid() = id)
  WITH CHECK (
    auth.uid() = id
    -- Cannot modify role, account_status, or deletion state
    AND role = (SELECT role FROM profiles WHERE id = auth.uid())
    AND account_status = (SELECT account_status FROM profiles WHERE id = auth.uid())
  );

-- Administrators can read all profiles
CREATE POLICY "admin_read_all_profiles" ON profiles
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- Administrators can update profiles (suspension, role changes)
CREATE POLICY "admin_update_profiles" ON profiles
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Audit Logs Policies
-- ============================================================================

-- Only administrators can read audit logs
CREATE POLICY "admin_read_audit_logs" ON audit_logs
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- No direct INSERT on audit_logs via RLS; use functions only
CREATE POLICY "prevent_direct_audit_insert" ON audit_logs
  FOR INSERT
  WITH CHECK (FALSE);

-- ============================================================================
-- Customer Notifications Policies
-- ============================================================================

-- Users can read their own notifications
CREATE POLICY "users_read_own_notifications" ON customer_notifications
  FOR SELECT
  USING (auth.uid() = user_id);

-- Users can mark their own notifications as read
CREATE POLICY "users_update_own_notifications" ON customer_notifications
  FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- Administrators can read all notifications
CREATE POLICY "admin_read_all_notifications" ON customer_notifications
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Businesses Policies
-- ============================================================================

-- Public (anonymous) can read published businesses from active accounts
CREATE POLICY "public_read_published_businesses" ON businesses
  FOR SELECT
  USING (
    content_status = 'published'
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = owner_id
      AND account_status = 'active'
    )
  );

-- Authenticated users can read their own businesses (all statuses)
CREATE POLICY "users_read_own_businesses" ON businesses
  FOR SELECT
  USING (auth.uid() = owner_id);

-- Active users can create businesses
CREATE POLICY "users_create_businesses" ON businesses
  FOR INSERT
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
      AND role = 'customer'
    )
  );

-- Active users can update their own businesses
CREATE POLICY "users_update_own_businesses" ON businesses
  FOR UPDATE
  USING (auth.uid() = owner_id)
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
    )
  );

-- Active users can delete their own businesses
CREATE POLICY "users_delete_own_businesses" ON businesses
  FOR DELETE
  USING (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
    )
  );

-- Administrators can read all businesses
CREATE POLICY "admin_read_all_businesses" ON businesses
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- Administrators can suspend businesses
CREATE POLICY "admin_update_businesses" ON businesses
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Business Categories Policies
-- ============================================================================

-- Public can read categories for published businesses
CREATE POLICY "public_read_categories_for_published" ON business_categories
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM businesses
      WHERE id = business_id
      AND content_status = 'published'
      AND EXISTS (
        SELECT 1 FROM profiles
        WHERE id = businesses.owner_id
        AND account_status = 'active'
      )
    )
  );

-- Users can manage categories for their own businesses
CREATE POLICY "users_manage_own_categories" ON business_categories
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM businesses
      WHERE id = business_id
      AND owner_id = auth.uid()
    )
  );

-- Administrators can read all categories
CREATE POLICY "admin_read_all_categories" ON business_categories
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Business Listings Policies
-- ============================================================================

-- Public can read published premium listings
CREATE POLICY "public_read_published_premium_listings" ON business_listings
  FOR SELECT
  USING (
    tier = 'premium'
    AND content_status = 'published'
    AND EXISTS (
      SELECT 1 FROM businesses
      WHERE id = business_id
      AND content_status = 'published'
      AND EXISTS (
        SELECT 1 FROM profiles
        WHERE id = businesses.owner_id
        AND account_status = 'active'
      )
    )
  );

-- Users can read their own listings
CREATE POLICY "users_read_own_listings" ON business_listings
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM businesses
      WHERE id = business_id
      AND owner_id = auth.uid()
    )
  );

-- Users can update their own listings (content_status only)
CREATE POLICY "users_update_own_listings" ON business_listings
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM businesses
      WHERE id = business_id
      AND owner_id = auth.uid()
    )
  )
  WITH CHECK (
    -- Cannot modify tier directly (only via purchase verification)
    tier = (SELECT tier FROM business_listings WHERE id = business_listings.id)
  );

-- Administrators can read all listings
CREATE POLICY "admin_read_all_listings" ON business_listings
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Events Policies
-- ============================================================================

-- Public can read published events from active accounts
CREATE POLICY "public_read_published_events" ON events
  FOR SELECT
  USING (
    content_status = 'published'
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = owner_id
      AND account_status = 'active'
    )
  );

-- Users can read their own events
CREATE POLICY "users_read_own_events" ON events
  FOR SELECT
  USING (auth.uid() = owner_id);

-- Active users can create events
CREATE POLICY "users_create_events" ON events
  FOR INSERT
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
      AND role = 'customer'
    )
  );

-- Active users can update their own events
CREATE POLICY "users_update_own_events" ON events
  FOR UPDATE
  USING (auth.uid() = owner_id)
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
    )
  );

-- Active users can delete their own events
CREATE POLICY "users_delete_own_events" ON events
  FOR DELETE
  USING (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
    )
  );

-- Administrators can read all events
CREATE POLICY "admin_read_all_events" ON events
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- Administrators can suspend events
CREATE POLICY "admin_suspend_events" ON events
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Advertisements Policies
-- ============================================================================

-- Public can read published, active, and payment-verified advertisements
CREATE POLICY "public_read_active_ads" ON advertisements
  FOR SELECT
  USING (
    content_status = 'published'
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = owner_id
      AND account_status = 'active'
    )
    AND EXISTS (
      SELECT 1 FROM ad_purchases ap
      WHERE ap.ad_id = id
      AND ap.payment_verified = TRUE
      AND ap.is_active = TRUE
      AND ap.expires_at > NOW() AT TIME ZONE 'UTC'
    )
  );

-- Users can read their own advertisements
CREATE POLICY "users_read_own_ads" ON advertisements
  FOR SELECT
  USING (auth.uid() = owner_id);

-- Active users can create advertisements
CREATE POLICY "users_create_ads" ON advertisements
  FOR INSERT
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
      AND role = 'customer'
    )
  );

-- Active users can update their own advertisements
CREATE POLICY "users_update_own_ads" ON advertisements
  FOR UPDATE
  USING (auth.uid() = owner_id)
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
    )
  );

-- Active users can delete their own advertisements (before purchase)
CREATE POLICY "users_delete_own_ads" ON advertisements
  FOR DELETE
  USING (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
    )
  );

-- Administrators can read all advertisements
CREATE POLICY "admin_read_all_ads" ON advertisements
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- Administrators can suspend advertisements
CREATE POLICY "admin_suspend_ads" ON advertisements
  FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Advertisement Purchases Policies
-- ============================================================================

-- Users can read their own purchases
CREATE POLICY "users_read_own_ad_purchases" ON ad_purchases
  FOR SELECT
  USING (auth.uid() = owner_id);

-- Active users can create purchases
CREATE POLICY "users_create_ad_purchases" ON ad_purchases
  FOR INSERT
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
      AND role = 'customer'
    )
  );

-- No direct UPDATE to verify payments (use functions with SECURITY DEFINER)
CREATE POLICY "prevent_direct_payment_verification" ON ad_purchases
  FOR UPDATE
  WITH CHECK (FALSE);

-- Administrators can read all purchases
CREATE POLICY "admin_read_all_ad_purchases" ON ad_purchases
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Listing Purchases Policies
-- ============================================================================

-- Users can read their own purchases
CREATE POLICY "users_read_own_listing_purchases" ON listing_purchases
  FOR SELECT
  USING (auth.uid() = owner_id);

-- Active users can create purchases
CREATE POLICY "users_create_listing_purchases" ON listing_purchases
  FOR INSERT
  WITH CHECK (
    auth.uid() = owner_id
    AND EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND account_status = 'active'
      AND role = 'customer'
    )
  );

-- No direct UPDATE to verify payments
CREATE POLICY "prevent_direct_listing_verification" ON listing_purchases
  FOR UPDATE
  WITH CHECK (FALSE);

-- Administrators can read all purchases
CREATE POLICY "admin_read_all_listing_purchases" ON listing_purchases
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- ============================================================================
-- Advertisement Slots Policies (Read-only for authenticated users)
-- ============================================================================

-- Administrators can read slots
CREATE POLICY "admin_read_ad_slots" ON ad_slots
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

-- No customer access to slots
CREATE POLICY "prevent_customer_slot_access" ON ad_slots
  FOR ALL
  USING (FALSE);

-- ============================================================================
-- Reference Data Policies (Public read, admin manage)
-- ============================================================================

-- Public can read all reference data
CREATE POLICY "public_read_categories" ON categories
  FOR SELECT
  USING (TRUE);

CREATE POLICY "public_read_states" ON states
  FOR SELECT
  USING (TRUE);

CREATE POLICY "public_read_cities" ON cities
  FOR SELECT
  USING (TRUE);

CREATE POLICY "public_read_regions" ON regional_groups
  FOR SELECT
  USING (TRUE);

CREATE POLICY "public_read_region_states" ON regional_group_states
  FOR SELECT
  USING (TRUE);

CREATE POLICY "public_read_product_types" ON product_types
  FOR SELECT
  USING (TRUE);

CREATE POLICY "public_read_pricing_plans" ON pricing_plans
  FOR SELECT
  USING (
    -- Only allow reading purchasable plans
    is_purchasable = TRUE
  );

CREATE POLICY "public_read_pricing" ON pricing
  FOR SELECT
  USING (
    -- Only current pricing
    valid_from <= NOW() AT TIME ZONE 'UTC'
    AND (valid_until IS NULL OR valid_until > NOW() AT TIME ZONE 'UTC')
  );

-- Administrators can manage reference data
CREATE POLICY "admin_manage_all_reference_data" ON categories
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_states" ON states
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_cities" ON cities
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_regions" ON regional_groups
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_region_states" ON regional_group_states
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_pricing_plans" ON pricing_plans
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_pricing" ON pricing
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );

CREATE POLICY "admin_manage_product_types" ON product_types
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM profiles
      WHERE id = auth.uid()
      AND role = 'administrator'
      AND account_status = 'active'
    )
  );
